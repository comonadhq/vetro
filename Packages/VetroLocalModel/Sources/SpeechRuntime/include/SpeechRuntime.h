#pragma once
#include <stdbool.h>

typedef struct VetroDecoder VetroDecoder;

VetroDecoder *vetro_speech_open(const char *path);
void vetro_speech_close(VetroDecoder *decoder);
int vetro_speech_language_count(void);
const char *vetro_speech_language(int index);
int vetro_speech_run(VetroDecoder *decoder, const float *samples, int count, const char *language,
                     const char *phrases, int threads, bool (*cancelled)(void *));
const char *vetro_speech_segment(VetroDecoder *decoder, int index);
