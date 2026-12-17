#include "engine.h"

#include "llama.h"
#include "whisper.h"

#include <atomic>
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

std::mutex          g_stt_mutex;
whisper_context *   g_whisper = nullptr;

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
    mm_backend_init();
    std::lock_guard<std::mutex> lock(g_llm_mutex);
    if (g_model) return 0;

    llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = 999;                    // everything on the GPU (Metal)
    llama_model * model = llama_model_load_from_file(gguf_path, mp);
    if (!model) return -1;

    llama_context_params cp = llama_context_default_params();
    cp.n_ctx           = n_ctx > 0 ? n_ctx : 16384;
    cp.n_batch         = 1024;
    cp.n_threads       = thread_count();
    cp.n_threads_batch = thread_count();
    llama_context * ctx = llama_init_from_model(model, cp);
    if (!ctx) { llama_model_free(model); return -2; }

    g_model = model;
    g_ctx   = ctx;
    return 0;
}

void mm_unload(void) {
    g_stop = true;                            // break out of any running generation first
    std::lock_guard<std::mutex> lock(g_llm_mutex);
    if (g_ctx)   { llama_free(g_ctx); g_ctx = nullptr; }
    if (g_model) { llama_model_free(g_model); g_model = nullptr; }
    g_stop = false;
}

bool mm_is_loaded(void) {
    std::lock_guard<std::mutex> lock(g_llm_mutex);
    return g_model != nullptr;
}

int32_t mm_context_size(void) {
    std::lock_guard<std::mutex> lock(g_llm_mutex);
    return g_ctx ? (int32_t)llama_n_ctx(g_ctx) : 0;
}

void mm_request_stop(void) { g_stop = true; }

int32_t mm_generate(const char * const * roles, const char * const * contents, int32_t n_messages,
                    float temperature, int32_t max_tokens, int32_t think_budget,
                    mm_piece_cb on_piece, void * user, mm_stats * out) {
    mm_stats stats{};
    std::lock_guard<std::mutex> lock(g_llm_mutex);
    g_stop = false;
    if (!g_model || !g_ctx) { stats.stop_reason = -1; if (out) *out = stats; return -1; }

    const llama_vocab * vocab = llama_model_get_vocab(g_model);

    // ---- render the conversation with the model's own chat template ----
    std::vector<llama_chat_message> msgs((size_t)n_messages);
    size_t chars = 0;
    for (int i = 0; i < n_messages; ++i) {
        msgs[i] = { roles[i], contents[i] };
        chars += strlen(contents[i]) + 64;
    }
    const char * tmpl = llama_model_chat_template(g_model, nullptr);
    std::vector<char> buf(chars * 2 + 1024);
    int len = llama_chat_apply_template(tmpl, msgs.data(), msgs.size(), true, buf.data(), (int32_t)buf.size());
    if (len > (int)buf.size()) {
        buf.resize((size_t)len + 1);
        len = llama_chat_apply_template(tmpl, msgs.data(), msgs.size(), true, buf.data(), (int32_t)buf.size());
    }
    if (len < 0) { stats.stop_reason = -1; if (out) *out = stats; return -2; }
    std::string prompt(buf.data(), (size_t)len);

    // Instant: pre-close the think block, the same way Qwen's own enable_thinking=false does.
    const size_t tail_from = prompt.size() > 32 ? prompt.size() - 32 : 0;
    const bool template_opens_think = prompt.find("<think>", tail_from) != std::string::npos;
    if (think_budget <= 0) prompt += template_opens_think ? "\n</think>\n\n" : "<think>\n\n</think>\n\n";

    // ---- tokenize ----
    int n_prompt = -llama_tokenize(vocab, prompt.c_str(), (int32_t)prompt.size(), nullptr, 0, true, true);
    std::vector<llama_token> tokens((size_t)n_prompt);
    if (llama_tokenize(vocab, prompt.c_str(), (int32_t)prompt.size(), tokens.data(), n_prompt, true, true) < 0) {
        stats.stop_reason = -1; if (out) *out = stats; return -3;
    }
    const int n_ctx = (int)llama_n_ctx(g_ctx);
    if (n_prompt >= n_ctx - 8) { stats.stop_reason = 3; if (out) *out = stats; return -4; }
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
    const bool prompt_opens_think = think_budget > 0 && template_opens_think;
    std::string gen;          // everything generated so far, for think tracking
    int think_tokens = 0;
    bool think_closed = think_budget <= 0;

    auto t1 = clock_type::now();
    std::string pending;
    llama_pos pos = n_prompt;
    const int limit = max_tokens > 0 ? max_tokens : n_ctx;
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
                on_piece(pending.data(), (int32_t)ok, stats.generated_tokens, ms_since(t1), user);
                pending.erase(0, ok);
            }
        }

        llama_batch_ext_clear(batch);
        int idx = llama_batch_ext_add_token(batch, 0, tok);
        llama_batch_ext_set_pos(batch, idx, &pos);
        llama_batch_ext_set_output_logits(batch, idx, true);
        ++pos;
        if (llama_process(g_ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) { stats.stop_reason = -1; break; }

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
                    if (llama_process(g_ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) { stats.stop_reason = -1; break; }
                    // Flush anything half-emitted, then show the close so the UI ends the thinking state.
                    pending.append(close);
                    if (on_piece) { on_piece(pending.data(), (int32_t)pending.size(), stats.generated_tokens, ms_since(t1), user); }
                    pending.clear();
                }
            }
        }
    }
    if (!pending.empty() && on_piece) on_piece(pending.data(), (int32_t)pending.size(), stats.generated_tokens, ms_since(t1), user);
    stats.generate_ms = ms_since(t1);

    llama_batch_ext_free(batch);
    llama_sampler_free(smpl);
    g_stop = false;
    if (out) *out = stats;
    return 0;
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
    if (!g_whisper || !pcm || n_samples <= 0) return nullptr;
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
    if (whisper_full(g_whisper, p, pcm, n_samples) != 0) return nullptr;
    std::string text;
    const int n = whisper_full_n_segments(g_whisper);
    for (int i = 0; i < n; ++i) text += whisper_full_get_segment_text(g_whisper, i);
    // trim
    size_t a = text.find_first_not_of(" \t\n");
    size_t b = text.find_last_not_of(" \t\n");
    text = (a == std::string::npos) ? std::string() : text.substr(a, b - a + 1);
    char * outp = (char *)malloc(text.size() + 1);
    memcpy(outp, text.c_str(), text.size() + 1);
    return outp;
}

void mm_free(void * p) { free(p); }

} // extern "C"
