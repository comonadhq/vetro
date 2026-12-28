#include "SpeechRuntime.h"
#include <whisper/whisper.h>

static void discard_log(enum ggml_log_level level, const char *text, void *data) {}

VetroDecoder *vetro_speech_open(const char *path) {
    whisper_log_set(discard_log, NULL);
    return (VetroDecoder *)whisper_init_from_file_with_params(path, whisper_context_default_params());
}

void vetro_speech_close(VetroDecoder *decoder) {
    whisper_free((struct whisper_context *)decoder);
}

int vetro_speech_language_count(void) {
    return whisper_lang_max_id() + 1;
}

const char *vetro_speech_language(int index) {
    if (index < 0 || index >= vetro_speech_language_count()) { return NULL; }
    return whisper_lang_str(index);
}

int vetro_speech_run(VetroDecoder *decoder, const float *samples, int count, const char *language,
                     const char *phrases, int threads, bool (*cancelled)(void *)) {
    struct whisper_context *context = (struct whisper_context *)decoder;
    struct whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.print_progress = false;
    params.print_realtime = false;
    params.print_special = false;
    params.print_timestamps = false;
    params.translate = false;
    params.no_context = true;
    params.no_timestamps = true;
    params.suppress_blank = true;
    params.temperature_inc = 0;
    params.greedy.best_of = 1;
    params.n_threads = threads;
    params.abort_callback = cancelled;
    params.language = language;
    params.initial_prompt = phrases;
    if (whisper_full(context, params, samples, count) != 0) { return -1; }
    return whisper_full_n_segments(context);
}

const char *vetro_speech_segment(VetroDecoder *decoder, int index) {
    struct whisper_context *context = (struct whisper_context *)decoder;
    if (index < 0 || index >= whisper_full_n_segments(context) ||
        whisper_full_get_segment_no_speech_prob(context, index) >= 0.65f) { return NULL; }
    return whisper_full_get_segment_text(context, index);
}
