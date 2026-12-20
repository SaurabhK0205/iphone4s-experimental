#include "PAWakeBlowDetector.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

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

static bool PAWakeIsZcrSpeechLike(float zcrRatio) {
    return isfinite(zcrRatio) &&
           (zcrRatio >= kWakeSpeechZcrMin) &&
           (zcrRatio <= kWakeSpeechZcrMax);
}

void PAWakeSpeechGateReset(PAWakeSpeechGateState *state) {
    if (!state) return;
    state->consecutiveSpeechBuffers = 0;
    state->maxConsecutiveSpeechBuffers = 0;
    state->activeVoiceSamples = 0;
    state->peakDBFS = -96.0f;
}

void PAWakeSpeechGateOnset(PAWakeSpeechGateState *state,
                           PAMicBlowMetrics metrics,
                           uint32_t sampleCount) {
    if (!state) return;
    PAWakeSpeechGateReset(state);
    state->peakDBFS = isfinite(metrics.dbfs) ? metrics.dbfs : -96.0f;
    state->activeVoiceSamples = sampleCount;
    if (PAWakeIsZcrSpeechLike(metrics.zcrRatio)) {
        state->consecutiveSpeechBuffers = 1;
        state->maxConsecutiveSpeechBuffers = 1;
    }
}

PAWakeSpeechGateStepResult PAWakeSpeechGateStep(PAWakeSpeechGateState *state,
                                                PAMicBlowMetrics metrics,
                                                float holdDB,
                                                uint32_t sampleCount) {
    PAWakeSpeechGateStepResult result = { false, false, false, 0, 0, 0 };
    if (!state) return result;

    if (isfinite(metrics.dbfs) && metrics.dbfs > state->peakDBFS) {
        state->peakDBFS = metrics.dbfs;
    }

    result.isEnergyActive = isfinite(metrics.dbfs) &&
                            isfinite(holdDB) &&
                            (metrics.dbfs >= holdDB);
    result.isZcrSpeechLike = PAWakeIsZcrSpeechLike(metrics.zcrRatio);
    result.isSpeechQualifying = result.isEnergyActive && result.isZcrSpeechLike;

    if (result.isEnergyActive) {
        if (UINT32_MAX - state->activeVoiceSamples >= sampleCount) {
            state->activeVoiceSamples += sampleCount;
        } else {
            state->activeVoiceSamples = UINT32_MAX;
        }
    }

    if (result.isSpeechQualifying) {
        state->consecutiveSpeechBuffers++;
        if (state->consecutiveSpeechBuffers > state->maxConsecutiveSpeechBuffers) {
            state->maxConsecutiveSpeechBuffers = state->consecutiveSpeechBuffers;
        }
    } else {
        state->consecutiveSpeechBuffers = 0;
    }

    result.consecutiveSpeechBuffers = state->consecutiveSpeechBuffers;
    result.maxConsecutiveSpeechBuffers = state->maxConsecutiveSpeechBuffers;
    result.activeVoiceSamples = state->activeVoiceSamples;
    return result;
}

bool PAWakeSpeechGateShouldAccept(const PAWakeSpeechGateState *state,
                                  uint32_t minVoicedSamples,
                                  uint32_t minConsecutiveBuffers,
                                  const char **rejectReasonOut) {
    if (!state) {
        if (rejectReasonOut) *rejectReasonOut = "null_state";
        return false;
    }

    bool enoughSamples = (state->activeVoiceSamples >= minVoicedSamples);
    bool enoughStreak = (state->maxConsecutiveSpeechBuffers >= minConsecutiveBuffers);
    if (enoughSamples && enoughStreak) {
        if (rejectReasonOut) *rejectReasonOut = "accepted";
        return true;
    }

    if (!enoughSamples && !enoughStreak) {
        if (rejectReasonOut) *rejectReasonOut = "short_duration_and_low_streak";
    } else if (!enoughSamples) {
        if (rejectReasonOut) *rejectReasonOut = "insufficient_voiced_samples";
    } else {
        if (rejectReasonOut) *rejectReasonOut = "insufficient_consecutive_speech";
    }
    return false;
}

static bool PAStrEqual(const char *a, const char *b) {
    if (!a || !b) return false;
    while (*a && *b) {
        if (*a != *b) return false;
        a++;
        b++;
    }
    return (*a == '\0' && *b == '\0');
}

PAWakeIntentClass PAWakeClassifyIntent(const char *reason) {
    if (!reason || reason[0] == '\0') {
        return PAWakeIntentPassive;
    }
    if (PAStrEqual(reason, "screen_touch") ||
        PAStrEqual(reason, "foreground") ||
        PAStrEqual(reason, "edge_voice_turn")) {
        return PAWakeIntentIntentional;
    }
    return PAWakeIntentPassive;
}

bool PAWakeShouldEmitAbsenceReturn(bool fromStandbyOrAmbientIdle,
                                   PAWakeIntentClass intent,
                                   double nowSec,
                                   double prevUserInteractionSec,
                                   double lastPresenceQuipSec,
                                   double minAbsenceSec,
                                   double cooldownSec) {
    if (!fromStandbyOrAmbientIdle) return false;
    if (intent != PAWakeIntentIntentional) return false;
    if (!isfinite(nowSec) || !isfinite(prevUserInteractionSec) || prevUserInteractionSec <= 0.0) {
        return false;
    }
    if ((nowSec - prevUserInteractionSec) < minAbsenceSec) {
        return false;
    }
    if (isfinite(lastPresenceQuipSec) && lastPresenceQuipSec > 0.0 &&
        (nowSec - lastPresenceQuipSec) < cooldownSec) {
        return false;
    }
    return true;
}

static void PACopyTurnId(char *dst, size_t dstSize, const char *src) {
    if (!dst || dstSize == 0) return;
    if (!src || src[0] == '\0') {
        dst[0] = '\0';
        return;
    }
    size_t i = 0;
    for (; i + 1 < dstSize && src[i] != '\0'; i++) {
        dst[i] = src[i];
    }
    dst[i] = '\0';
}

void PATurnResponseGateReset(PATurnResponseGate *gate, uint32_t sessionGen) {
    if (!gate) return;
    gate->activeSessionGen = sessionGen;
    gate->activeTurnGen = 0;
    gate->hasPendingTurn = false;
    gate->pendingTurnId[0] = '\0';
}

void PATurnResponseGateOnReconnect(PATurnResponseGate *gate, uint32_t sessionGen) {
    if (!gate) return;
    gate->activeSessionGen = sessionGen;
    gate->activeTurnGen++;
    gate->hasPendingTurn = false;
    gate->pendingTurnId[0] = '\0';
}

uint32_t PATurnResponseGateOnTurnStart(PATurnResponseGate *gate, uint32_t sessionGen, const char *turnId) {
    if (!gate) return 0;
    gate->activeSessionGen = sessionGen;
    gate->activeTurnGen++;
    gate->hasPendingTurn = true;
    PACopyTurnId(gate->pendingTurnId, sizeof(gate->pendingTurnId), turnId);
    return gate->activeTurnGen;
}

void PATurnResponseGateOnTimeout(PATurnResponseGate *gate) {
    if (!gate) return;
    gate->activeTurnGen++;
    gate->hasPendingTurn = false;
    gate->pendingTurnId[0] = '\0';
}

void PATurnResponseGateOnExplicitEnd(PATurnResponseGate *gate) {
    if (!gate) return;
    gate->activeTurnGen++;
    gate->hasPendingTurn = false;
    gate->pendingTurnId[0] = '\0';
}

bool PATurnResponseGateShouldAccept(PATurnResponseGate *gate,
                                    uint32_t sessionGen,
                                    bool isEventAction,
                                    const char *incomingTurnId,
                                    const char **rejectReasonOut) {
    if (!gate) {
        if (rejectReasonOut) *rejectReasonOut = "null_gate";
        return false;
    }
    if (sessionGen != gate->activeSessionGen) {
        if (rejectReasonOut) *rejectReasonOut = "session_mismatch";
        return false;
    }
    if (isEventAction) {
        if (rejectReasonOut) *rejectReasonOut = "accepted_event";
        return true;
    }
    if (!gate->hasPendingTurn) {
        if (rejectReasonOut) *rejectReasonOut = "no_pending_turn_or_timed_out";
        return false;
    }
    if (gate->pendingTurnId[0] != '\0') {
        if (!incomingTurnId || incomingTurnId[0] == '\0') {
            if (rejectReasonOut) *rejectReasonOut = "missing_turn_id";
            return false;
        }
        if (!PAStrEqual(incomingTurnId, gate->pendingTurnId)) {
            if (rejectReasonOut) *rejectReasonOut = "turn_id_mismatch";
            return false;
        }
    }
    gate->hasPendingTurn = false;
    gate->pendingTurnId[0] = '\0';
    if (rejectReasonOut) *rejectReasonOut = "accepted";
    return true;
}

bool PATurnResponseGateShouldAcceptTerminal(PATurnResponseGate *gate,
                                            uint32_t sessionGen,
                                            const char *incomingTurnId,
                                            const char **rejectReasonOut) {
    if (!gate) {
        if (rejectReasonOut) *rejectReasonOut = "null_gate";
        return false;
    }
    if (sessionGen != gate->activeSessionGen) {
        if (rejectReasonOut) *rejectReasonOut = "session_mismatch";
        return false;
    }
    if (!gate->hasPendingTurn) {
        if (rejectReasonOut) *rejectReasonOut = "no_pending_turn";
        return false;
    }
    if (gate->pendingTurnId[0] != '\0') {
        if (!incomingTurnId || incomingTurnId[0] == '\0') {
            if (rejectReasonOut) *rejectReasonOut = "missing_turn_id";
            return false;
        }
        if (!PAStrEqual(incomingTurnId, gate->pendingTurnId)) {
            if (rejectReasonOut) *rejectReasonOut = "turn_id_mismatch";
            return false;
        }
    }
    gate->hasPendingTurn = false;
    gate->pendingTurnId[0] = '\0';
    if (rejectReasonOut) *rejectReasonOut = "accepted_terminal";
    return true;
}

bool PAStagingValidateEdgeConnect(const char *requestedHost,
                                  const char *stagingHost,
                                  const char *callerToken,
                                  const char *plistStagingToken,
                                  const char **rejectReasonOut) {
    if (!stagingHost || stagingHost[0] == '\0') {
        if (rejectReasonOut) *rejectReasonOut = "missing_staging_host";
        return false;
    }
    if (requestedHost && requestedHost[0] != '\0' && !PAStrEqual(requestedHost, stagingHost)) {
        if (rejectReasonOut) *rejectReasonOut = "staging_url_mismatch";
        return false;
    }
    if (!plistStagingToken || plistStagingToken[0] == '\0') {
        if (rejectReasonOut) *rejectReasonOut = "missing_staging_edge_token";
        return false;
    }
    if (callerToken && callerToken[0] != '\0' && !PAStrEqual(callerToken, plistStagingToken)) {
        if (rejectReasonOut) *rejectReasonOut = "staging_token_mismatch";
        return false;
    }
    if (rejectReasonOut) *rejectReasonOut = "accepted";
    return true;
}

float PAAmbientIdleDimmedBrightness(float activeBrightness) {
    if (isfinite(activeBrightness) && activeBrightness >= 0.0f && activeBrightness < 0.05f) {
        return activeBrightness;
    }
    float base = (isfinite(activeBrightness) && activeBrightness >= 0.05f && activeBrightness <= 1.0f)
        ? activeBrightness
        : 0.85f;
    float dimmed = base * 0.20f;
    if (dimmed < 0.08f) dimmed = 0.08f;
    if (dimmed > 0.22f) dimmed = 0.22f;
    return dimmed;
}
