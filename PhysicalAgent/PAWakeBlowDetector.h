#ifndef PA_WAKE_BLOW_DETECTOR_H
#define PA_WAKE_BLOW_DETECTOR_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint32_t generation;
    uint32_t streak;
    bool needsRearm;
    double lastDetectTime;
} PAMicBlowState;

typedef struct {
    float dbfs;
    float nearClipRatio;
    float zcrRatio;
} PAMicBlowMetrics;

typedef struct {
    bool isBlowBuffer;
    bool suppressSpeech;
    bool shouldClearRing;
    bool shouldTriggerEvent;
} PAMicBlowDecision;

void PAMicBlowStateReset(PAMicBlowState *state, uint32_t generation);
void PAMicBlowStateResetGeneration(PAMicBlowState *state, uint32_t generation);
PAMicBlowMetrics PAMicBlowAnalyzeSamples(const int16_t *samples, size_t count);
PAMicBlowDecision PAMicBlowEvaluateBuffer(PAMicBlowState *state,
                                          uint32_t generation,
                                          PAMicBlowMetrics metrics,
                                          double nowSec);

#ifdef __cplusplus
}
#endif

#endif
