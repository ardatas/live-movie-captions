// Minimal deterministic Vosk ABI fixture. No audio recognition or model files.
#include <stdlib.h>
#include <stddef.h>

void *vosk_model_new(const char *path) { (void)path; return malloc(1); }
void vosk_model_free(void *model) { free(model); }
void *vosk_recognizer_new(void *model, float sampleRate) {
    (void)model; (void)sampleRate; return calloc(1, sizeof(unsigned));
}
void vosk_recognizer_free(void *recognizer) { free(recognizer); }
int vosk_recognizer_accept_waveform_s(void *recognizer, const short *pcm, int count) {
    (void)pcm; (void)count;
    unsigned step = ++*(unsigned *)recognizer;
    return step == 3 || step == 5 ? 1 : 0;
}
const char *vosk_recognizer_result(void *recognizer) {
    return *(unsigned *)recognizer == 5 ? "{\"text\":\"\"}" : "{\"text\":\"hello\"}";
}
const char *vosk_recognizer_partial_result(void *recognizer) {
    (void)recognizer; return "{\"partial\":\"hello\"}";
}
void vosk_set_log_level(int level) { (void)level; }
