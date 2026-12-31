#ifndef PA_HUD_LAYOUT_POLICY_H
#define PA_HUD_LAYOUT_POLICY_H

#include <stdbool.h>

enum PAPowerStatePolicy {
    PA_POWER_STATE_ACTIVE = 0,
    PA_POWER_STATE_AMBIENT_IDLE = 1,
    PA_POWER_STATE_OBSIDIAN_STANDBY = 2
};

static const float kPAStatusBarHeight = 24.0f;
static const float kPAStatusBarPortraitTop = 14.0f;
static const float kPAStatusBarLandscapeTop = 10.0f;
static const float kPALandscapeEyeCenterY = 122.0f;
static const float kPAPortraitEyeCenterRatio = 0.48f;
static const float kPAWaveformHeight = 18.0f;
static const float kPAWaveformPortraitGap = 22.0f;
static const float kPAWaveformLandscapeGap = 12.0f;
static const float kPABottomPortraitMargin = 16.0f;
static const float kPABottomLandscapeMargin = 10.0f;
static const float kPACardPortraitGap = 14.0f;
static const float kPACardLandscapeGap = 10.0f;
static const float kPAPortraitMaxCardHeight = 108.0f;
static const float kPALandscapeMaxCardHeight = 72.0f;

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

    if (powerState == PA_POWER_STATE_OBSIDIAN_STANDBY) {
        return out;
    }
    if (powerState == PA_POWER_STATE_AMBIENT_IDLE) {
        if (hasCritical) {
            out.statusBarAlpha = 0.60f;
            out.thoughtCardAlpha = 0.70f;
        } else if (!zenMode) {
            out.statusBarAlpha = 0.32f;
            out.thoughtCardAlpha = 0.28f;
        }
        return out;
    }

    /* PA_POWER_STATE_ACTIVE */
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
 * Invalid non-positive inputs return zeroed metrics; small stages clamp card height
 * to zero rather than violating waveformToCardGap >= minCardGap.
 */
static inline PAStageLayoutMetrics PAComputeStageLayoutMetrics(float stageW,
                                                                 float stageH,
                                                                 float eyeW,
                                                                 float eyeH,
                                                                 float eyeSpacing) {
    PAStageLayoutMetrics m = {0};
    if (stageW <= 0.0f || stageH <= 0.0f || eyeW <= 0.0f || eyeH <= 0.0f || eyeSpacing < 0.0f) {
        return m;
    }
    bool isLandscape = (stageW > stageH);
    m.eyeW = eyeW;
    m.eyeH = eyeH;
    m.eyeSpacing = eyeSpacing;
    m.totalW = eyeW * 2.0f + eyeSpacing;
    m.leftX = (stageW - m.totalW) * 0.5f;
    m.rightX = m.leftX + eyeW + eyeSpacing;

    float statusBarY = isLandscape ? kPAStatusBarLandscapeTop : kPAStatusBarPortraitTop;
    m.statusBarBottom = statusBarY + kPAStatusBarHeight;

    m.eyeCenterY = isLandscape ? kPALandscapeEyeCenterY : (stageH * kPAPortraitEyeCenterRatio);
    m.eyeTop = m.eyeCenterY - eyeH * 0.5f;
    m.eyeBottom = m.eyeCenterY + eyeH * 0.5f;

    float waveGap = isLandscape ? kPAWaveformLandscapeGap : kPAWaveformPortraitGap;
    float waveCenterY = m.eyeBottom + waveGap + kPAWaveformHeight * 0.5f;
    m.waveformTop = waveCenterY - kPAWaveformHeight * 0.5f;
    m.waveformBottom = waveCenterY + kPAWaveformHeight * 0.5f;

    float bottomMargin = isLandscape ? kPABottomLandscapeMargin : kPABottomPortraitMargin;
    float minCardGap = isLandscape ? kPACardLandscapeGap : kPACardPortraitGap;
    m.thoughtCardBottom = stageH - bottomMargin;
    float availableCardH = m.thoughtCardBottom - (m.waveformBottom + minCardGap);
    if (availableCardH < 0.0f) {
        availableCardH = 0.0f;
    }
    float maxCap = isLandscape ? kPALandscapeMaxCardHeight : kPAPortraitMaxCardHeight;
    m.thoughtCardMaxH = (availableCardH < maxCap) ? availableCardH : maxCap;
    m.thoughtCardMaxTop = m.thoughtCardBottom - m.thoughtCardMaxH;

    m.topClearanceToHud = m.eyeTop - m.statusBarBottom;
    m.eyeToWaveformGap = m.waveformTop - m.eyeBottom;
    m.waveformToCardGap = m.thoughtCardMaxTop - m.waveformBottom;
    return m;
}

#endif /* PA_HUD_LAYOUT_POLICY_H */
