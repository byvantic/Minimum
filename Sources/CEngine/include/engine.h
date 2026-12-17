// Minimum engine: a tiny C surface over llama.cpp (chat) and whisper.cpp (speech).
// Everything runs in-process; there is no server and no network.
#pragma once
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t prompt_tokens;
    int32_t generated_tokens;
    double  prompt_ms;      // prefill time
    double  generate_ms;    // decode time
    double  first_token_ms; // part of generate_ms spent on the first token (GPU warm-up after the prompt)
    int32_t stop_reason;    // 0 = end of turn, 1 = stopped by user, 2 = token limit, 3 = context full, -1 = error
} mm_stats;

// Called for every decoded piece of text. Only complete UTF-8 characters are emitted.
// n_generated and decode_ms come from the engine's own clock, so live speed matches the final figure.
// decode_ms is steady-state time: it starts after the first token, whose warm-up would skew short replies.
typedef void (*mm_piece_cb)(const char * piece, int32_t length, int32_t n_generated, double decode_ms, void * user);

// ---- language model ----
void mm_backend_init(void);
// 0 on success. n_ctx <= 0 picks a default (and a model trained on less is given only what it was trained on).
// -1: llama.cpp can't read the file (an architecture it doesn't know, or not a model); -2: the context
// couldn't be created (usually memory); -3: no chat format Minimum can render; -9: the app is closing.
int32_t mm_load(const char * gguf_path, int32_t n_ctx);

typedef struct {
    bool    thinks;          // the chat template writes <think> blocks
    int32_t context_train;   // the context length the model was trained for
} mm_model_info;
// Reads a GGUF's header without loading its weights, so a download can be checked before it replaces
// anything. Returns what mm_load would for the file, except that it never allocates the model.
int32_t mm_inspect(const char * gguf_path, mm_model_info * out);
// Whether the loaded model thinks. When it doesn't, every thinking level answers directly.
bool    mm_supports_thinking(void);
// `text` with every run the loaded model would read as one of its own special tokens (chat markers, think and
// tool tags) broken by a zero-width space after its first character. Text from outside, such as a web page,
// goes through this before it joins a conversation, so it can't forge a turn. Returns a malloc'd UTF-8 string
// (free with mm_free); with no model loaded the text comes back unchanged.
char *  mm_defang(const char * text);
void    mm_unload(void);
bool    mm_is_loaded(void);
int32_t mm_context_size(void);

// Generates an assistant turn for the given conversation. Blocks until finished.
// If the conversation is too long for the context window, the oldest user/assistant turns are
// dropped (system messages and the newest message are always kept).
// Returns 0 on success; -4 when the newest message alone does not fit, -5 when decoding failed
// part-way (the text already streamed is valid), -9 when the engine is shutting down.
// think_budget: 0 = no thinking (Instant), N > 0 = close the think block after N thinking tokens.
// Words the engine writes at the start of the model's thinking (after its <think> tag) on every reply
// that thinks. Steers a small reasoning model into a short, plain style of thinking. NULL or "" clears it.
void mm_set_think_prefix(const char * prefix);

int32_t mm_generate(const char * const * roles, const char * const * contents, int32_t n_messages,
                    float temperature, int32_t max_tokens, int32_t think_budget,
                    mm_piece_cb on_piece, void * user, mm_stats * out_stats);
// Asks a running mm_generate to stop at the next token. Safe from any thread.
void    mm_request_stop(void);
// Called once on quit, from any thread. Stops the running reply, aborts a model load or a
// transcription that is in progress, and makes every later mm_load / mm_generate return -9.
void    mm_shutdown(void);

// ---- speech to text ----
int32_t mw_load(const char * model_path);
void    mw_unload(void);
bool    mw_is_loaded(void);
// pcm: mono float32 at 16 kHz. Returns a malloc'd UTF-8 string (free with mm_free) or NULL.
char *  mw_transcribe(const float * pcm, int32_t n_samples);
void    mm_free(void * p);

#ifdef __cplusplus
}
#endif
