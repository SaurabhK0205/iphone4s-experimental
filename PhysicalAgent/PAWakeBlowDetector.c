#include "PAWakeBlowDetector.h"
#include <math.h>
#include <stdlib.h>

void PAMicBlowStateReset(PAMicBlowState *state, uint32_t generation) {
    if (!state) return;
    state->generation = generation;
    state->streak = 0;
    state->needsRearm = false;
    state->lastDetectTime = 0.0;
}

void PAMicBlowStateResetGeneration(PAMicBlowState *state, uint32_t generation) {
    if (!state) return;
    state->generation = generation;
    state->streak = 0;
    state->needsRearm = false;
}

PAMicBlowMetrics PAMicBlowAnalyzeSamples(const int16_t *samples, size_t count) {
    PAMicBlowMetrics metrics = { -96.0f, 0.0f, 1.0f };
    if (!samples || count == 0) {
        return metrics;
    }

    double sumSq = 0.0;
    size_t nearClipSamples = 0;
    size_t zeroCrossings = 0;
    int16_t prevSample = samples[0];

    for (size_t i = 0; i < count; i++) {
        int16_t raw = samples[i];
        int absVal = raw < 0 ? -((int)raw) : (int)raw;
        if (absVal >= 22000) {
            nearClipSamples++;
        }
        if (i > 0 && ((raw >= 0 && prevSample < 0) || (raw < 0 && prevSample >= 0))) {
            zeroCrossings++;
        }
        prevSample = raw;
        double s = (double)raw / 32768.0;
        sumSq += s * s;
    }

    float rms = (float)sqrt(sumSq / (double)count);
    metrics.dbfs = (rms > 1e-6f) ? (20.0f * log10f(rms)) : -96.0f;
    metrics.nearClipRatio = (float)nearClipSamples / (float)count;
    metrics.zcrRatio = (count > 1) ? ((float)zeroCrossings / (float)(count - 1)) : 1.0f;
    return metrics;
}

PAMicBlowDecision PAMicBlowEvaluateBuffer(PAMicBlowState *state,
                                          uint32_t generation,
                                          PAMicBlowMetrics metrics,
                                          double nowSec) {
    PAMicBlowDecision decision = { false, false, false, false };
    if (!state) return decision;

    if (state->generation != generation) {
        state->generation = generation;
        state->streak = 0;
        state->needsRearm = false;
    }

    // Require high SPL plus both near-clipping turbulence and low ZCR wind dominance.
    bool isBlow = (metrics.dbfs >= -13.5f) &&
                  (metrics.nearClipRatio >= 0.05f) &&
                  (metrics.zcrRatio <= 0.18f);
    decision.isBlowBuffer = isBlow;

    if (isBlow) {
        state->streak++;
        if (state->needsRearm) {
            decision.suppressSpeech = true;
            decision.shouldClearRing = true;
            return decision;
        }
        if (state->streak >= 4) {
            state->needsRearm = true;
            state->streak = 0;
            decision.suppressSpeech = true;
            decision.shouldClearRing = true;
            if (isfinite(nowSec) && (state->lastDetectTime == 0.0 || (nowSec - state->lastDetectTime) >= 8.0)) {
                state->lastDetectTime = nowSec;
                decision.shouldTriggerEvent = true;
            }
            return decision;
        }
        // Wait for 4-buffer confirmation before suppressing VAD.
        return decision;
    }

    state->streak = 0;
    state->needsRearm = false;
    return decision;
}
