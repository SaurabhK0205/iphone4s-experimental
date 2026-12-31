#ifndef PA_HUD_LAYOUT_POLICY_H
#define PA_HUD_LAYOUT_POLICY_H

#include <stdbool.h>

typedef struct {
    float statusBarAlpha;
    float thoughtCardAlpha;
} PAHudAlphaState;

typedef struct {
    float eyeW;
    float eyeH;
    float eyeSpacing;
    float totalW;
    float leftX;
    float rightX;
    float eyeTop;
    float eyeBottom;
    float eyeCenterY;
    float statusBarBottom;
    float waveformTop;
    float waveformBottom;
    float thoughtCardMaxTop;
    float thoughtCardBottom;
    float thoughtCardMaxH;
    float topClearanceToHud;
    float eyeToWaveformGap;
    float waveformToCardGap;
} PAStageLayoutMetrics;

/**
 * Computes target alpha values for the Phase 3 visible instrument HUD.
 * Normal Active idle keeps top telemetry (0.72) and bottom status (0.65) visible.
 * Zen mode hides ordinary HUD elements while preserving critical battery/connection warnings.
 */
static inline PAHudAlphaState PAComputeHudAlphas(int powerState,
                                                  bool zenMode,
                                                  bool hudTelemetryVisible,
                                                  bool isSpeaking,
                                                  bool isRecording,
                                                  bool wakeUtteranceInFlight,
                                                  bool isWakeHearing,
                                                  bool isAwaitingReply,
                                                  bool hudTransientThoughtActive,
                                                  bool hasCriticalBatteryWarning,
                                                  bool hasConnectionError) {
    (void)hudTelemetryVisible;
    PAHudAlphaState out = { 0.0f, 0.0f };
    bool hasCritical = (hasCriticalBatteryWarning || hasConnectionError);

    if (powerState == 2 /* MonolithPowerStateObsidianStandby */) {
        return out;
    }
    if (powerState == 1 /* MonolithPowerStateAmbientIdle */) {
        if (hasCritical) {
            out.statusBarAlpha = 0.60f;
            out.thoughtCardAlpha = 0.70f;
        } else if (!zenMode) {
            out.statusBarAlpha = 0.32f;
            out.thoughtCardAlpha = 0.28f;
        }
        return out;
    }

    /* MonolithPowerStateActive */
    if (zenMode) {
        if (hasCritical) {
            out.statusBarAlpha = 0.85f;
            out.thoughtCardAlpha = 1.0f;
        }
        return out;
    }

    bool hasActiveThought = (isSpeaking || isRecording || wakeUtteranceInFlight ||
                             isWakeHearing || isAwaitingReply ||
                             hudTransientThoughtActive || hasCritical);
    out.statusBarAlpha = hasCritical ? 0.95f : (hasActiveThought ? 0.88f : 0.72f);
    out.thoughtCardAlpha = hasActiveThought ? 1.0f : 0.65f;
    return out;
}

/**
 * Computes non-overlapping circular eye, waveform, and bottom status metrics
 * for portrait (320x480pt) and landscape (480x320pt) stages.
 */
static inline PAStageLayoutMetrics PAComputeStageLayoutMetrics(float stageW,
                                                                 float stageH,
                                                                 float eyeW,
                                                                 float eyeH,
                                                                 float eyeSpacing) {
    PAStageLayoutMetrics m;
    bool isLandscape = (stageW > stageH);
    m.eyeW = eyeW;
    m.eyeH = eyeH;
    m.eyeSpacing = eyeSpacing;
    m.totalW = eyeW * 2.0f + eyeSpacing;
    m.leftX = (stageW - m.totalW) * 0.5f;
    m.rightX = m.leftX + eyeW + eyeSpacing;

    float statusBarY = isLandscape ? 10.0f : 14.0f;
    float statusBarH = 24.0f;
    m.statusBarBottom = statusBarY + statusBarH;

    if (isLandscape) {
        m.eyeCenterY = 122.0f;
    } else {
        m.eyeCenterY = stageH * 0.48f;
    }
    m.eyeTop = m.eyeCenterY - eyeH * 0.5f;
    m.eyeBottom = m.eyeCenterY + eyeH * 0.5f;

    float waveH = 18.0f;
    float waveGap = isLandscape ? 12.0f : 22.0f;
    float waveCenterY = m.eyeBottom + waveGap + waveH * 0.5f;
    m.waveformTop = waveCenterY - waveH * 0.5f;
    m.waveformBottom = waveCenterY + waveH * 0.5f;

    float bottomMargin = isLandscape ? 10.0f : 16.0f;
    float minCardGap = isLandscape ? 10.0f : 14.0f;
    m.thoughtCardBottom = stageH - bottomMargin;
    float availableCardH = m.thoughtCardBottom - (m.waveformBottom + minCardGap);
    if (availableCardH < 44.0f) {
        availableCardH = 44.0f;
    }
    float maxCap = isLandscape ? 72.0f : 108.0f;
    m.thoughtCardMaxH = (availableCardH < maxCap) ? availableCardH : maxCap;
    m.thoughtCardMaxTop = m.thoughtCardBottom - m.thoughtCardMaxH;

    m.topClearanceToHud = m.eyeTop - m.statusBarBottom;
    m.eyeToWaveformGap = m.waveformTop - m.eyeBottom;
    m.waveformToCardGap = m.thoughtCardMaxTop - m.waveformBottom;
    return m;
}

#endif /* PA_HUD_LAYOUT_POLICY_H */
