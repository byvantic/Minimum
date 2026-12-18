#include "engine.h"

#include "llama.h"
#include "whisper.h"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

std::mutex          g_llm_mutex;      // guards model/context lifetime
llama_model *       g_model = nullptr;
llama_context *     g_ctx   = nullptr;
std::atomic<bool>   g_stop{false};
std::atomic<bool>   g_closing{false};     // set once on quit: no new work starts, running work aborts
std::atomic<bool>   g_loaded{false};      // mirrors g_model so status reads never wait on a reply
std::atomic<int32_t> g_n_ctx{0};
std::atomic<bool>   g_thinks{true};       // whether the loaded model's chat template uses <think> blocks

std::mutex          g_special_mutex;  // guards g_special; separate from g_llm_mutex, which a whole reply holds
// The texts the tokenizer turns into special tokens, grouped by first byte, longest first.
std::vector<std::string> g_special[256];

std::mutex          g_stt_mutex;
whisper_context *   g_whisper = nullptr;
std::atomic<bool>   g_stt_abort{false};

using clock_type = std::chrono::steady_clock;
double ms_since(clock_type::time_point t0) {
    return std::chrono::duration<double, std::milli>(clock_type::now() - t0).count();
}

int thread_count() {
    unsigned n = std::thread::hardware_concurrency();
    return n > 2 ? (int)std::min(8u, n - 2) : 2;
}

// Length of the longest prefix of s that ends on a complete UTF-8 sequence.
size_t complete_utf8_prefix(const std::string & s) {
    size_t n = s.size();
    if (n == 0) return 0;
    size_t i = n;
    int back = 0;
    while (i > 0 && back < 4) {
        unsigned char c = (unsigned char)s[i - 1];
        if ((c & 0xC0) != 0x80) {             // lead byte or ASCII
            int need = (c < 0x80) ? 1 : ((c >> 5) == 0x6) ? 2 : ((c >> 4) == 0xE) ? 3 : ((c >> 3) == 0x1E) ? 4 : 1;
            return (back + 1 >= need) ? n : i - 1;
        }
        --i; ++back;
    }
    return n;
}

void quiet_log(enum ggml_log_level level, const char * text, void *) {
    if (level >= GGML_LOG_LEVEL_ERROR) fputs(text, stderr);
}

bool starts_with_letter(const std::string & s, size_t from, size_t to) {
    for (size_t i = from; i < to; ++i) {
        unsigned char c = (unsigned char)s[i];
        if (c == ' ' || c == '\t' || c == '\n') continue;
        return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
    }
    return false;
}

// Whisper labels silence and noise instead of leaving it empty: "[BLANK_AUDIO]", "(silence)",
// "*music*", music notes. Removes those spans, collapses whitespace and trims, so the composer
// only ever receives words that were actually spoken.
std::string clean_transcript(const std::string & in) {
    std::string out;
    out.reserve(in.size());
    for (size_t i = 0; i < in.size();) {
        const char c = in[i];
        if (c == '[' || c == '(' || c == '*') {
            const char close = c == '[' ? ']' : c == '(' ? ')' : '*';
            const size_t end = in.find(close, i + 1);
            if (end != std::string::npos && (c == '[' || starts_with_letter(in, i + 1, end))) { i = end + 1; continue; }
        }
        // music notes: U+2669..U+266C (E2 99 A9..AC)
        if ((unsigned char)c == 0xE2 && i + 2 < in.size() && (unsigned char)in[i + 1] == 0x99 &&
            (unsigned char)in[i + 2] >= 0xA9 && (unsigned char)in[i + 2] <= 0xAC) { i += 3; continue; }
        out += c;
        ++i;
    }
    std::string text;
    text.reserve(out.size());
    bool space = false;
    for (char ch : out) {
        if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') { space = !text.empty(); continue; }
        if (space) { text += ' '; space = false; }
        text += ch;
    }
    return text;
}

// Gemma 4 (Minimum 1.0 L) has a chat format llama_chat_apply_template doesn't know yet: every turn is
// "<|turn>role\n...<turn|>\n", the assistant's role is "model", and with thinking off the reply opens with an
// empty thought channel, as the model's own template writes it.
static bool is_gemma4(const char * tmpl) {
    return tmpl && strstr(tmpl, "<|turn>") != nullptr && strstr(tmpl, "<turn|>") != nullptr;
}

// Renders a conversation with the model's chat format, ending where the assistant's reply begins.
// Returns false when the format is one Minimum can't write.
static bool render_chat(const char * tmpl, const llama_chat_message * msgs, size_t n, std::string & out) {
    if (!tmpl) return false;
    if (is_gemma4(tmpl)) {
        out.clear();
        for (size_t i = 0; i < n; ++i) {
            std::string role = msgs[i].role;
            if (role == "assistant") role = "model";
            else if (role != "system" && role != "user") role = "user";
            out += "<|turn>" + role + "\n" + msgs[i].content + "<turn|>\n";
        }
        out += "<|turn>model\n<|channel>thought\n<channel|>";
        return true;
    }
    size_t chars = 0;
    for (size_t i = 0; i < n; ++i) chars += strlen(msgs[i].content) + 64;
    std::vector<char> buf(chars * 2 + 1024);
    int len = llama_chat_apply_template(tmpl, msgs, n, true, buf.data(), (int32_t)buf.size());
    if (len > (int)buf.size()) {
        buf.resize((size_t)len + 1);
        len = llama_chat_apply_template(tmpl, msgs, n, true, buf.data(), (int32_t)buf.size());
    }
    if (len < 0) return false;
    out.assign(buf.data(), (size_t)len);
    return true;
}

// llama_chat_apply_template only knows a fixed list of chat formats (Minimum adds Gemma 4's). A model whose
// template is missing or not on that list cannot be talked to, so it is refused at load instead of failing
// on the first question.
bool template_renders(const llama_model * model) {
    const char * tmpl = llama_model_chat_template(model, nullptr);
    const llama_chat_message probe[2] = { { "system", "a" }, { "user", "b" } };
    std::string out;
    return render_chat(tmpl, probe, 2, out);
}

bool template_thinks(const llama_model * model) {
    const char * tmpl = llama_model_chat_template(model, nullptr);
    return tmpl && strstr(tmpl, "<think>") != nullptr;
}

// Remembers which texts mm_generate's tokenizer reads as special tokens (the same set llama.cpp matches
// with parse_special: control, user-defined and unknown tokens). Words and single characters can't be
// told apart from ordinary text, so only multi-character markup is kept.
void remember_special(const llama_vocab * vocab) {
    std::vector<std::string> found[256];
    const llama_token n = (llama_token)llama_vocab_n_tokens(vocab);
    for (llama_token id = 0; id < n; ++id) {
        const int attr = (int)llama_vocab_get_attr(vocab, id);
        if (!(attr & (LLAMA_TOKEN_ATTR_CONTROL | LLAMA_TOKEN_ATTR_USER_DEFINED | LLAMA_TOKEN_ATTR_UNKNOWN))) continue;
        const char * text = llama_vocab_get_text(vocab, id);
        if (!text || strlen(text) < 2) continue;
        bool markup = false;
        for (const char * c = text; *c; ++c) {
            if (*c == '\n') { markup = false; break; }
            if (!isalnum((unsigned char)*c) && (unsigned char)*c < 0x80) markup = true;
        }
        if (markup) found[(unsigned char)text[0]].push_back(text);
    }
    std::lock_guard<std::mutex> lock(g_special_mutex);
    for (int b = 0; b < 256; ++b) {
        std::sort(found[b].begin(), found[b].end(), [](const std::string & a, const std::string & c) { return a.size() > c.size(); });
        g_special[b] = std::move(found[b]);
    }
}

void forget_special() {
    std::lock_guard<std::mutex> lock(g_special_mutex);
    for (auto & group : g_special) group.clear();
}

} // namespace

extern "C" {

void mm_backend_init(void) {
    static std::once_flag once;
    std::call_once(once, [] {
        llama_log_set(quiet_log, nullptr);
        whisper_log_set(quiet_log, nullptr);
        llama_backend_init();
    });
}

int32_t mm_load(const char * gguf_path, int32_t n_ctx) {
    if (g_closing) return -9;
    mm_backend_init();
    std::lock_guard<std::mutex> lock(g_llm_mutex);
    if (g_closing) return -9;
    if (g_model) return 0;

    llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = 999;                    // everything on the GPU (Metal)
    // Lets a quit abort a load that is still reading the 2.6 GB file.
    mp.progress_callback = [](float, void *) -> bool { return !g_closing.load(); };
    mp.progress_callback_user_data = nullptr;
    llama_model * model = llama_model_load_from_file(gguf_path, mp);
    if (!model) return g_closing ? -9 : -1;
    if (!template_renders(model)) { llama_model_free(model); return -3; }

    llama_context_params cp = llama_context_default_params();
    cp.n_ctx           = n_ctx > 0 ? n_ctx : 16384;
    // A model trained on a shorter context is not asked for more than it can read.
    const int32_t trained = llama_model_n_ctx_train(model);
    if (trained > 0 && cp.n_ctx > (uint32_t)trained) cp.n_ctx = (uint32_t)trained;
    cp.n_batch         = 1024;
    cp.n_threads       = thread_count();
    cp.n_threads_batch = thread_count();
    llama_context * ctx = llama_init_from_model(model, cp);
    if (!ctx) { llama_model_free(model); return g_closing ? -9 : -2; }

    g_model = model;
    g_ctx   = ctx;
    g_n_ctx = (int32_t)llama_n_ctx(ctx);
    g_thinks = template_thinks(model);
    remember_special(llama_model_get_vocab(model));
    g_loaded = true;
    return 0;
}

int32_t mm_inspect(const char * gguf_path, mm_model_info * out) {
    mm_backend_init();
    llama_model_params mp = llama_model_default_params();
    mp.vocab_only = true;                     // the header and vocabulary only: no weights, no memory to speak of
    llama_model * model = llama_model_load_from_file(gguf_path, mp);
    if (!model) return -1;
    int32_t rc = template_renders(model) ? 0 : -3;
    if (out) { out->thinks = template_thinks(model); out->context_train = llama_model_n_ctx_train(model); }
    llama_model_free(model);
    return rc;
}

bool mm_supports_thinking(void) { return g_thinks.load(); }

char * mm_defang(const char * text) {
    const std::string in = text ? text : "";
    std::string out;
    out.reserve(in.size() + 16);
    std::lock_guard<std::mutex> lock(g_special_mutex);
    for (size_t i = 0; i < in.size();) {
        const std::string * hit = nullptr;
        for (const std::string & t : g_special[(unsigned char)in[i]]) {
            if (in.compare(i, t.size(), t) == 0) { hit = &t; break; }
        }
        if (!hit) { out += in[i++]; continue; }
        // A zero-width space after the first character: it reads the same, but it is no longer the token.
        out += in[i];
        out += "\xE2\x80\x8B";
        out.append(*hit, 1, std::string::npos);
        i += hit->size();
    }
    return strdup(out.c_str());
}

void mm_unload(void) {
    g_stop = true;                            // break out of any running generation first
    std::lock_guard<std::mutex> lock(g_llm_mutex);
    g_loaded = false;
    g_n_ctx = 0;
    forget_special();
    if (g_ctx)   { llama_free(g_ctx); g_ctx = nullptr; }
    if (g_model) { llama_model_free(g_model); g_model = nullptr; }
    g_stop = false;
}

// Lock-free on purpose: g_llm_mutex is held for a whole reply, and these are read from the UI thread.
bool mm_is_loaded(void) { return g_loaded.load(); }

int32_t mm_context_size(void) { return g_n_ctx.load(); }

void mm_request_stop(void) { g_stop = true; }

void mm_shutdown(void) {
    g_closing = true;
    g_stop = true;
    g_stt_abort = true;
}

static std::string g_think_prefix;
void mm_set_think_prefix(const char * prefix) {
    std::lock_guard<std::mutex> lock(g_llm_mutex);
    g_think_prefix = prefix ? prefix : "";
}

int32_t mm_generate(const char * const * roles, const char * const * contents, int32_t n_messages,
                    float temperature, int32_t max_tokens, int32_t think_budget,
                    mm_piece_cb on_piece, void * user, mm_stats * out) {
    mm_stats stats{};
    if (g_closing) { stats.stop_reason = -1; if (out) *out = stats; return -9; }
    std::lock_guard<std::mutex> lock(g_llm_mutex);
    // Re-check under the lock: a quit may have arrived while this call waited for the previous reply.
    if (g_closing) { stats.stop_reason = -1; if (out) *out = stats; return -9; }
    g_stop = false;
    if (!g_model || !g_ctx) { stats.stop_reason = -1; if (out) *out = stats; return -1; }

    const llama_vocab * vocab = llama_model_get_vocab(g_model);
    const int n_ctx = (int)llama_n_ctx(g_ctx);
    const char * tmpl = llama_model_chat_template(g_model, nullptr);
    // A model whose template has no <think> block answers directly: every level behaves like Instant,
    // and nothing is written into the prompt that the model was never trained to read.
    const bool thinks = g_thinks.load();
    if (!thinks) think_budget = 0;

    // Room kept free for the reply, at most a quarter of a small window. A long chat is trimmed to fit
    // instead of dead-ending.
    const int reserve = std::max(256, std::min({ max_tokens > 0 ? (int)max_tokens : 2048, 2048, n_ctx / 4 }));

    // ---- render + tokenize, dropping the oldest turns until the prompt and the reply fit ----
    std::vector<int> keep((size_t)n_messages);
    for (int i = 0; i < n_messages; ++i) keep[(size_t)i] = i;

    std::string prompt;
    std::vector<llama_token> tokens;
    bool template_opens_think = false;
    int n_prompt = 0;

    for (;;) {
        // Render the conversation with the model's own chat template.
        std::vector<llama_chat_message> msgs;
        for (int i : keep) msgs.push_back({ roles[i], contents[i] });
        if (!render_chat(tmpl, msgs.data(), msgs.size(), prompt)) { stats.stop_reason = -1; if (out) *out = stats; return -2; }

        // Instant: pre-close the think block, the same way Qwen's own enable_thinking=false does.
        const size_t tail_from = prompt.size() > 32 ? prompt.size() - 32 : 0;
        template_opens_think = thinks && prompt.find("<think>", tail_from) != std::string::npos;
        if (thinks) {
            if (think_budget <= 0) prompt += template_opens_think ? "\n</think>\n\n" : "<think>\n\n</think>\n\n";
            else if (!g_think_prefix.empty()) prompt += (template_opens_think ? "\n" : "<think>\n") + g_think_prefix;
        }

        // Tokenize (the size check below must see the finished prompt, think prefix included).
        // Some templates write the start-of-text token themselves; adding it again would double it.
        const char * bos = llama_vocab_bos(vocab) >= 0 ? llama_vocab_get_text(vocab, llama_vocab_bos(vocab)) : nullptr;
        const bool add_special = !(bos && *bos && prompt.compare(0, strlen(bos), bos) == 0);
        n_prompt = -llama_tokenize(vocab, prompt.c_str(), (int32_t)prompt.size(), nullptr, 0, add_special, true);
        tokens.assign((size_t)std::max(n_prompt, 0), 0);
        if (llama_tokenize(vocab, prompt.c_str(), (int32_t)prompt.size(), tokens.data(), n_prompt, add_special, true) < 0) {
            stats.stop_reason = -1; if (out) *out = stats; return -3;
        }
        if (n_prompt + reserve <= n_ctx - 8) break;

        // Too long: drop the oldest non-system turn, together with its reply. The newest message stays.
        size_t first = keep.size();
        for (size_t k = 0; k < keep.size(); ++k) {
            if (strcmp(roles[keep[k]], "system") != 0) { first = k; break; }
        }
        if (first + 1 >= keep.size()) break;                      // only the newest message is left
        size_t drop = 1;
        if (first + 2 < keep.size() && strcmp(roles[keep[first + 1]], "assistant") == 0) drop = 2;
        keep.erase(keep.begin() + (long)first, keep.begin() + (long)(first + drop));
    }
    // Even alone, the newest message must leave room for a short reply.
    if (n_prompt + 256 > n_ctx - 8) { stats.stop_reason = 3; if (out) *out = stats; return -4; }
    stats.prompt_tokens = n_prompt;

    // The model is hybrid (attention + recurrent layers), so each turn starts from a clean state.
    llama_memory_clear(llama_get_memory(g_ctx), true);

    llama_sampler * smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(smpl, llama_sampler_init_top_k(40));
    llama_sampler_chain_add(smpl, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.05f, 0.0f, 0.0f));
    llama_sampler_chain_add(smpl, llama_sampler_init_top_p(0.95f, 1));
    llama_sampler_chain_add(smpl, llama_sampler_init_min_p(0.05f, 1));
    llama_sampler_chain_add(smpl, llama_sampler_init_temp(temperature));
    llama_sampler_chain_add(smpl, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));

    llama_batch_ext * batch = llama_batch_ext_init(g_ctx);
    const int n_batch = 1024;

    // ---- prefill in chunks ----
    auto t0 = clock_type::now();
    int ret = 0;
    for (int start = 0; start < n_prompt && ret == 0; start += n_batch) {
        int n = std::min(n_batch, n_prompt - start);
        llama_batch_ext_clear(batch);
        for (int i = 0; i < n; ++i) {
            int idx = llama_batch_ext_add_token(batch, 0, tokens[(size_t)(start + i)]);
            llama_pos pos = start + i;
            llama_batch_ext_set_pos(batch, idx, &pos);
        }
        if (start + n == n_prompt) llama_batch_ext_set_output_logits(batch, n - 1, true);
        ret = llama_process(g_ctx, LLAMA_PROCESS_TYPE_DECODE, batch);
        if (g_stop) break;
    }
    stats.prompt_ms = ms_since(t0);

    if (ret != 0 || g_stop) {
        stats.stop_reason = g_stop ? 1 : -1;
        llama_batch_ext_free(batch); llama_sampler_free(smpl);
        if (out) *out = stats;
        return ret != 0 ? -5 : 0;
    }

    // ---- decode ----
    // Thinking budget: a small reasoning model can deliberate in circles. Once it has thought for
    // THINK_BUDGET tokens without closing </think>, we write the close ourselves and make it answer.
    const int THINK_BUDGET = think_budget;
    const bool prefixed = think_budget > 0 && !g_think_prefix.empty();
    const bool prompt_opens_think = think_budget > 0 && (template_opens_think || prefixed);
    std::string gen;          // everything generated so far, for think tracking
    int think_tokens = 0;
    bool think_closed = think_budget <= 0;

    auto t1 = clock_type::now();
    // The first token after the prompt pays a fixed GPU warm-up (~0.4 s). Speed is measured after it,
    // or a three-word reply would read as 11 tok/s on a model that runs at 55.
    double first_ms = -1;
    auto steady_ms = [&] { return first_ms < 0 ? 0.0 : ms_since(t1) - first_ms; };
    std::string pending;
    if (prefixed && on_piece) {
        const std::string shown = (template_opens_think ? std::string() : std::string("<think>\n")) + g_think_prefix;
        on_piece(shown.data(), (int32_t)shown.size(), 0, 0.0, user);
    }
    llama_pos pos = n_prompt;
    const int limit = max_tokens > 0 ? max_tokens : n_ctx;
    int rc = 0;                               // becomes -5 if decoding fails part-way
    stats.stop_reason = 0;
    while (true) {
        if (g_stop) { stats.stop_reason = 1; break; }
        if (stats.generated_tokens >= limit) { stats.stop_reason = 2; break; }
        if (pos >= n_ctx - 1) { stats.stop_reason = 3; break; }

        llama_token tok = llama_sampler_sample(smpl, g_ctx, -1);
        if (llama_vocab_is_eog(vocab, tok)) break;
        stats.generated_tokens++;

        char piece[256];
        int n = llama_token_to_piece(vocab, tok, piece, sizeof(piece), 0, false);
        if (n > 0) {
            pending.append(piece, (size_t)n);
            size_t ok = complete_utf8_prefix(pending);
            if (ok > 0 && on_piece) {
                on_piece(pending.data(), (int32_t)ok, stats.generated_tokens, steady_ms(), user);
                pending.erase(0, ok);
            }
        }

        llama_batch_ext_clear(batch);
        int idx = llama_batch_ext_add_token(batch, 0, tok);
        llama_batch_ext_set_pos(batch, idx, &pos);
        llama_batch_ext_set_output_logits(batch, idx, true);
        ++pos;
        if (llama_process(g_ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) { stats.stop_reason = -1; rc = -5; break; }
        if (first_ms < 0) first_ms = ms_since(t1);

        // ---- thinking budget ----
        if (!think_closed) {
            if (n > 0) gen.append(piece, (size_t)n);
            if (gen.find("</think>") != std::string::npos) {
                think_closed = true;
            } else if (prompt_opens_think || gen.find("<think>") != std::string::npos) {
                if (++think_tokens >= THINK_BUDGET) {
                    think_closed = true;
                    const std::string close = "\n\nThat's enough thinking; I'll answer now.\n</think>\n\n";
                    int nc = -llama_tokenize(vocab, close.c_str(), (int32_t)close.size(), nullptr, 0, false, true);
                    std::vector<llama_token> ct((size_t)nc);
                    llama_tokenize(vocab, close.c_str(), (int32_t)close.size(), ct.data(), nc, false, true);
                    if (pos + nc >= n_ctx - 1) { stats.stop_reason = 3; break; }
                    llama_batch_ext_clear(batch);
                    for (int i = 0; i < nc; ++i) {
                        int j = llama_batch_ext_add_token(batch, 0, ct[(size_t)i]);
                        llama_batch_ext_set_pos(batch, j, &pos);
                        if (i == nc - 1) llama_batch_ext_set_output_logits(batch, j, true);
                        ++pos;
                        llama_sampler_accept(smpl, ct[(size_t)i]);
                    }
                    if (llama_process(g_ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) { stats.stop_reason = -1; rc = -5; break; }
                    // Flush anything half-emitted, then show the close so the UI ends the thinking state.
                    pending.append(close);
                    if (on_piece) { on_piece(pending.data(), (int32_t)pending.size(), stats.generated_tokens, steady_ms(), user); }
                    pending.clear();
                }
            }
        }
    }
    if (!pending.empty() && on_piece) on_piece(pending.data(), (int32_t)pending.size(), stats.generated_tokens, steady_ms(), user);
    stats.generate_ms = ms_since(t1);
    stats.first_token_ms = first_ms < 0 ? 0 : first_ms;

    llama_batch_ext_free(batch);
    llama_sampler_free(smpl);
    g_stop = false;
    if (out) *out = stats;
    return rc;
}

// ---------------- whisper ----------------

int32_t mw_load(const char * model_path) {
    mm_backend_init();
    std::lock_guard<std::mutex> lock(g_stt_mutex);
    if (g_whisper) return 0;
    whisper_context_params cp = whisper_context_default_params();
    cp.use_gpu = true;
    g_whisper = whisper_init_from_file_with_params(model_path, cp);
    return g_whisper ? 0 : -1;
}

void mw_unload(void) {
    std::lock_guard<std::mutex> lock(g_stt_mutex);
    if (g_whisper) { whisper_free(g_whisper); g_whisper = nullptr; }
}

bool mw_is_loaded(void) {
    std::lock_guard<std::mutex> lock(g_stt_mutex);
    return g_whisper != nullptr;
}

char * mw_transcribe(const float * pcm, int32_t n_samples) {
    std::lock_guard<std::mutex> lock(g_stt_mutex);
    if (g_closing || !g_whisper || !pcm || n_samples <= 0) return nullptr;
    whisper_full_params p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.language         = "en";
    p.translate        = false;
    p.print_progress   = false;
    p.print_realtime   = false;
    p.print_timestamps = false;
    p.print_special    = false;
    p.no_timestamps    = true;
    p.single_segment   = false;
    p.n_threads        = thread_count();
    p.suppress_blank   = true;
    // A quit cuts a long transcription short so the app can close promptly.
    p.abort_callback   = [](void *) -> bool { return g_stt_abort.load(); };
    p.abort_callback_user_data = nullptr;
    if (whisper_full(g_whisper, p, pcm, n_samples) != 0) return nullptr;
    std::string text;
    const int n = whisper_full_n_segments(g_whisper);
    for (int i = 0; i < n; ++i) {
        // A segment whisper itself believes is silence or noise is dropped rather than pasted in.
        if (whisper_full_get_segment_no_speech_prob(g_whisper, i) > 0.6f) continue;
        text += whisper_full_get_segment_text(g_whisper, i);
    }
    text = clean_transcript(text);
    char * outp = (char *)malloc(text.size() + 1);
    memcpy(outp, text.c_str(), text.size() + 1);
    return outp;
}

void mm_free(void * p) { free(p); }

} // extern "C"
