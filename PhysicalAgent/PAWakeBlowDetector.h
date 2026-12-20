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

// Provisional experimental speech-activity gate bounds for 16 kHz / 100 ms buffers.
#define kWakeSpeechZcrMin 0.025f
#define kWakeSpeechZcrMax 0.42f
#define kWakeMinConsecutiveSpeechBuffers 3U

typedef struct {
    uint32_t consecutiveSpeechBuffers;
    uint32_t maxConsecutiveSpeechBuffers;
    uint32_t activeVoiceSamples;
    float peakDBFS;
} PAWakeSpeechGateState;

typedef struct {
    bool isEnergyActive;
    bool isZcrSpeechLike;
    bool isSpeechQualifying;
    uint32_t consecutiveSpeechBuffers;
    uint32_t maxConsecutiveSpeechBuffers;
    uint32_t activeVoiceSamples;
} PAWakeSpeechGateStepResult;

void PAWakeSpeechGateReset(PAWakeSpeechGateState *state);
void PAWakeSpeechGateOnset(PAWakeSpeechGateState *state,
                           PAMicBlowMetrics metrics,
                           uint32_t sampleCount);
PAWakeSpeechGateStepResult PAWakeSpeechGateStep(PAWakeSpeechGateState *state,
                                                PAMicBlowMetrics metrics,
                                                float holdDB,
                                                uint32_t sampleCount);
bool PAWakeSpeechGateShouldAccept(const PAWakeSpeechGateState *state,
                                  uint32_t minVoicedSamples,
                                  uint32_t minConsecutiveBuffers,
                                  const char **rejectReasonOut);

// Standby wake-intent classification and absence_return policy.
#define kWakeAbsenceMinSeconds 1800.0
#define kWakeAbsenceCooldownSeconds 1800.0

typedef enum {
    PAWakeIntentPassive = 0,
    PAWakeIntentIntentional = 1
} PAWakeIntentClass;

PAWakeIntentClass PAWakeClassifyIntent(const char *reason);
bool PAWakeShouldEmitAbsenceReturn(bool fromStandbyOrAmbientIdle,
                                   PAWakeIntentClass intent,
                                   double nowSec,
                                   double prevUserInteractionSec,
                                   double lastPresenceQuipSec,
                                   double minAbsenceSec,
                                   double cooldownSec);

// Turn response generation gate to prevent late/stale TTS playback after timeout or reconnect.
typedef struct {
    uint32_t activeSessionGen;
    uint32_t activeTurnGen;
    bool hasPendingTurn;
    char pendingTurnId[64];
} PATurnResponseGate;

void PATurnResponseGateReset(PATurnResponseGate *gate, uint32_t sessionGen);
void PATurnResponseGateOnReconnect(PATurnResponseGate *gate, uint32_t sessionGen);
uint32_t PATurnResponseGateOnTurnStart(PATurnResponseGate *gate, uint32_t sessionGen, const char *turnId);
void PATurnResponseGateOnTimeout(PATurnResponseGate *gate);
void PATurnResponseGateOnExplicitEnd(PATurnResponseGate *gate);
bool PATurnResponseGateShouldAccept(PATurnResponseGate *gate,
                                    uint32_t sessionGen,
                                    bool isEventAction,
                                    const char *incomingTurnId,
                                    const char **rejectReasonOut);
bool PATurnResponseGateShouldAcceptTerminal(PATurnResponseGate *gate,
                                            uint32_t sessionGen,
                                            const char *incomingTurnId,
                                            const char **rejectReasonOut);
bool PAStagingValidateEdgeConnect(const char *requestedHost,
                                  const char *stagingHost,
                                  const char *callerToken,
                                  const char *plistStagingToken,
                                  const char **rejectReasonOut);

// AmbientIdle UIKit dimming calculation (preserves touch delivery on iOS 6.1.3).
float PAAmbientIdleDimmedBrightness(float activeBrightness);

#ifdef __cplusplus
}
#endif

#endif
