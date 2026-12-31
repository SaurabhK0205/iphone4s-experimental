# TARS UI Redesign (Phase 2: Hybrid Instrument) Implementation Record

## 1. Baseline Reference

- **Baseline branch**: `origin/staging`
- **Baseline commit SHA**: `125de5bfff558a832172ffb68912590fcdda252e` (`Merge pull request #58 from SaurabhK0205/fix/tars-wake-conversation-idle-reliability`)
- **Worktree branch**: `ui/tars-face-hud-redesign`
- **Worktree path**: `/Users/thismac/projects/found_iphone4s_ui_phase2`
- **Baseline file SHA-256 hashes**:
  - `PhysicalAgent/main.m`: `fca97977be64bfda8749674313d8945dd5777cca0c7878a1be2a3ff5c8f4a691`
  - `DESIGN.md`: `6f15efcd63f51c1dd9798972ceb7e394b612680818bdf1a652994e58095a24f2`
  - `docs/PROCEDURAL_FACE_SPEC.md`: `bb0a574dfc59375006f286b092e5b71bd6924e4f31e8fc3783e5a957ec2121d3`
  - `tests/test_native_audit.m`: `5c2043add2ab2b680482ce2e28b4015731b9c79300e7e2f7db49eee1bec58530`

## 2. Design Decisions & Spec Reconciliation

1. **Canvas & Shadow Invariant**: Retained `#000000` pure black background and `shadowOpacity = 0.0f` on `ProceduralEyeView` rather than `#030406` and `16pt` shadow blur referenced in `DESIGN.md`. Pure black blends seamlessly with the iPhone 4S black glass bezel, and zero `CALayer` shadow blur avoids expensive offscreen fill-rate passes on the PowerVR SGX543MP2 GPU.
2. **State-Driven Contextual HUD (Hybrid Instrument)**: Replaced permanently hidden `_zenMode = YES` default with `_zenMode = NO` paired with automatic inactivity fade-out (`12.0s` timer) for `_statusBarPill` and state-gated visibility for `_thoughtCard`. At rest in Idle, the screen returns to pure black with living eyes. Double-tap `toggleZenMode` remains intact as a manual pure-face override.
3. **Critical Warning Persistence**: `_hasCriticalBatteryWarning` (battery `<= 10%` unplugged) and `_hasConnectionError` (Edge WebSocket disconnected) keep both `_thoughtCard` and `_statusBarPill` visible (including dimmed visibility in `AmbientIdle` when `!_zenMode`) until the underlying condition resolves.
4. **Geometry-First Expression Semantics**: Added dedicated `"listening"`, `"awaiting_reply"`, and `"error"` presets in `GetEmotionPreset` so every core state has distinct eyelid/aperture geometry in grayscale, reinforced by semantic color rather than depending solely on color.

## 3. Before / After Comparison

| Before | After | Why |
|---|---|---|
| `_zenMode = YES` by default; `_statusBarPill` and `_thoughtCard` invisible unless double-tapped | `_zenMode = NO` with Hybrid Instrument contextual HUD; telemetry auto-hides after `12.0s` of inactivity and `_thoughtCard` appears only during active states or critical warnings | Keeps idle screen minimal while surfacing listening, thinking, speaking, reply, battery, and offline states automatically |
| `ScanlineOverlayView` `_scanlineOpacity = 0.20f` | `_scanlineOpacity = 0.10f` | Subtle CRT texture without washing out eye contrast or dim states |
| `animateWaveBars` uses `arc4random_uniform(18)` and mutates `UIView.frame` on `_waveTimer`, overwriting real `AVAudioPlayer` metering | Unified `updateWaveformWithNormalizedLevel:` using `CALayer` `transform` (`CATransform3DMakeScale`); real `AVAudioPlayer`/`AVAudioRecorder` `averagePowerForChannel:0` and mic `dbfs` drive the bars when available, and a deterministic phase-stepped sine cadence is used only when speaking without an active player/recorder | Eliminates fabricated random audio visualization and eliminates per-tick `UIView.frame` layout thrashing |
| `blink` runs `0.060s` ease-out close / `0.110s` ease-in open | `0.080s` ease-in close / `0.100s` ease-out open | Natural physical eyelid snap |
| `setExpression:` uses uniform `0.28s` duration | Semantic durations: `0.18s` (`alert`, `surprised`, `error`, `listening`), `0.25s` (normal morphs), `0.55s` (`sleepy`, `sleep`, `asleep`) | Motion speed matches state urgency |
| Debug-style strings (`"PHYSICAL AGENT // ONLINE"`, `"EDGE MONOLITH // THINKING"`, `"AGENT SPEAKING //"`) | Concise companion copy (`"Online"`, `"Listening"`, `"Thinking"`, `"Speaking"`, `"Awaiting reply"`, `"Low battery"`, `"Offline"`, `"Turn failed"`) | Fits 3-7 string restraint and desk-distance legibility |
| `viewDidLoad` hardcoded `eyeY = 190.0` | `eyeY = (screenH - eyeH) * 0.5f` (`180.0f` on `480pt`) | Matches `applyLayoutForBounds:` optical centering on initial load |

## 4. Eye Dimensions Selected & Reproducible Layout Comparison

Computed directly from `PAComputeStageLayoutMetrics` in [PAHudLayoutPolicy.h](file:///Users/thismac/projects/found_iphone4s_ui_phase2/PhysicalAgent/PAHudLayoutPolicy.h) (verified by `testHudLayoutAndZenPolicy` in [test_native_audit.m](file:///Users/thismac/projects/found_iphone4s_ui_phase2/tests/test_native_audit.m)):

| Configuration | Stage (pt) | Eye Box (pt) | Spacing (pt) | Left / Right X | Eye Y Range | Center Y | Top HUD Gap | Waveform Y Range | Max Card Top / Max H |
|---|---|---|---|---|---|---|---|---|---|
| Portrait (Selected) | `320 x 480` | `84 x 120` | `36` | `58.0` / `178.0` | `180.0..300.0` | `240.0` | `138.0` | `314.0..334.0` | `344.0` / `118.0` |
| Portrait (Proposed Alt) | `320 x 480` | `52 x 72` | `22` | `97.0` / `171.0` | `204.0..276.0` | `240.0` | `162.0` | `290.0..310.0` | `344.0` / `118.0` |
| Landscape (Selected) | `480 x 320` | `96 x 136` | `44` | `122.0` / `262.0` | `56.0..192.0` | `124.0` | `16.0` | `202.0..222.0` | `232.0` / `76.0` |
| Landscape (Proportional Alt) | `480 x 320` | `60 x 84` | `26` | `167.0` / `253.0` | `82.0..166.0` | `124.0` | `42.0` | `176.0..196.0` | `232.0` / `76.0` |

**Recommendation**: Retain `84 x 120 pt` (portrait) and `96 x 136 pt` (landscape, shifted to `centerY = 124.0 pt`). Both `84 x 120` and `96 x 136` maintain >= `16 pt` top HUD clearance, >= `10 pt` eye-to-waveform clearance, and >= `10 pt` waveform-to-card clearance with zero overlap, while preserving 38-40% larger eye silhouette area than `52 x 72` / `60 x 84` for 2-3 feet desk-distance legibility.

## 5. HUD Visibility Rules

- **Idle (`MonolithPowerStateActive`, no active turn/warning)**: `_thoughtCard` hidden (`alpha = 0.0`). `_statusBarPill` reveals at `0.80` alpha on wake/tap and fades to `0.0` after `12.0s` (`_hudAutoHideTimer`).
- **Listening / Thinking / Speaking / Awaiting reply**: `_thoughtCard` visible (`0.96` alpha) with concise state label; `_isWakeHearing` surfaces `_thoughtCard` immediately during wake speech onset; `_waveformContainer` visible during active speech/listening.
- **Critical Battery (`<= 10%` unplugged) or Offline/Connection Error**: `_thoughtCard` and `_statusBarPill` remain visible (`0.80`/`0.96` in `Active`, `0.55`/`0.65` in `AmbientIdle`), **including when `_zenMode == YES`**, until charging/battery > 10% or WebSocket reconnects.
- **`AmbientIdle`**: Normal telemetry and thought card hidden (`0.0`); critical warnings remain visible at dimmed alpha (`0.55`/`0.65`).
- **`_zenMode == YES` (Active)**: Ordinary HUD elements are hidden (`0.0` alpha); critical warnings remain visible (`0.80`/`0.96`).
- **`ObsidianStandby`**: All HUD elements at `0.0` alpha.

## 6. State-to-Expression Mapping

| State | Expression Preset | Geometry & Motion Cue | Color Accent |
|---|---|---|---|
| Idle (Active) | `neutral` | Balanced `84x120pt` squircle, `4.2s` breathing, periodic blinks/saccades | Cyber cyan |
| Listening | `listening` | Widened attentive aperture (`scaleX=1.02, scaleY=1.08`), crisp inner radius (`0.62`), upward hotspot | Cyber cyan |
| Thinking | `thinking` | Asymmetric upper-lid squint (`0.22`/`0.12`), `+4 deg` tilt, upward-right gaze | Amethyst |
| Speaking | Active / Action expression | Real `AVAudioPlayer` `averagePowerForChannel:0` (or deterministic sine cadence) on `CALayer` bars | Semantic action tint |
| Awaiting reply | `awaiting_reply` | Relaxed open aperture (`scaleY=1.03`), soft inner radius (`0.78`), subtle lower lid (`0.08`) | Emerald-cyan |
| Error / Offline / Low battery | `error` | Angled upper brows (`16 deg`, `upperLidY=0.38`), `scaleY=0.88`, lower lid (`0.18`) | Crimson |
| AmbientIdle | `sleepy` | Half-closed slanted lids (`upperLidY=0.65`, `-8 deg`), `0.28` eye alpha | Slate blue |
| ObsidianStandby | `asleep` / faded | Fades to `0.0` alpha black, pauses `CADisplayLink` | Off |

## 7. Animation Timing Changes

- **Blink**: `0.080s` ease-in close, `0.100s` ease-out open.
- **Expression transitions**: `0.18s` for urgent/attentive (`alert`, `surprised`, `error`, `listening`), `0.25s` standard, `0.55s` for sleep transitions.
- **HUD visibility transitions**: `0.22s` ease-out alpha fade.
- **Telemetry auto-hide**: `12.0s` inactivity timer in `Active`, invalidated on `AmbientIdle`, `ObsidianStandby`, `_zenMode = YES`, and `dealloc`.

## 8. Waveform Implementation & Real Audio Availability

- **Wake listening**: Real microphone `dbfs` from `onWakeAudioSamples:count:` drives `updateWakeWaveformLevel:` -> `updateWaveformWithNormalizedLevel:`.
- **TTS playback & recording**: Real `[_audioPlayer averagePowerForChannel:0]` / `[_audioRecorder averagePowerForChannel:0]` in `updateAudioMeters:` drives `updateWaveformWithNormalizedLevel:`. `_waveTimer` is no longer started when `_audioPlayer` or `_audioRecorder` is active, preventing random overwrite of real metering.
- **Remote `setSpeaking:YES` without local player/recorder**: Uses a restrained deterministic phase-stepped sine wave (`_speakingWavePhase += 0.45f`), zero `arc4random_uniform`.
- **Rendering**: All 5 `_waveBars` keep fixed `bounds` and animate via `CALayer.transform` (`CATransform3DMakeScale(1.0f, scaleY, 1.0f)`).

## 9. A5 / PowerVR SGX543MP2 Performance Considerations

- Zero `CALayer` outer shadows on animated eyes (`shadowOpacity = 0.0f`).
- Zero `UIView.frame` / `bounds` mutations on waveform ticks (`CALayer` `transform` only).
- `CADisplayLink` paused in `ObsidianStandby` and when not interpolating.
- `_hudAutoHideTimer` properly invalidated on state sleep transitions and `dealloc`.

## 10. Files Changed

- [PhysicalAgent/main.m](file:///Users/thismac/projects/found_iphone4s_ui_phase2/PhysicalAgent/main.m): Hybrid Instrument UI, contextual HUD lifecycle, `CALayer` waveform, expression presets, blink/expression timings, thread-safe wake visual dispatch, and landscape clearance.
- [PhysicalAgent/PAHudLayoutPolicy.h](file:///Users/thismac/projects/found_iphone4s_ui_phase2/PhysicalAgent/PAHudLayoutPolicy.h): Pure-C HUD alpha policy (`PAComputeHudAlphas`) and stage layout calculator (`PAComputeStageLayoutMetrics`).
- [tests/test_native_audit.m](file:///Users/thismac/projects/found_iphone4s_ui_phase2/tests/test_native_audit.m): Added `testHudLayoutAndZenPolicy` covering Zen warnings, wake onset card visibility, timeout reset, and landscape clearance.
- [docs/UI_REDESIGN_PHASE_2.md](file:///Users/thismac/projects/found_iphone4s_ui_phase2/docs/UI_REDESIGN_PHASE_2.md): This implementation record, remediation log, and validation checklist.

## 11. Audit Remediation Log

1. **Critical warnings hidden in Zen mode**:
   - *Root cause*: `updateHudVisibilityAnimated:` returned `0.0f` for `_zenMode == YES` before checking `hasCritical`.
   - *Fix*: Extracted `PAComputeHudAlphas(...)` in `PAHudLayoutPolicy.h` so `hasCritical` keeps `_statusBarPill` and `_thoughtCard` visible in both Zen mode and `AmbientIdle` until resolved.
   - *Evidence*: `testHudLayoutAndZenPolicy` assertions 1-5 (`188 passed, 0 failed`).
2. **Wake listening UIKit calls off main thread & hidden `"Listening"` card**:
   - *Root cause*: `onWakeAudioSamples:count:` called `setWakeListeningVisualState:YES` and `updateWakeWaveformLevel:` directly on the AudioQueue thread, and `hasActiveThought` relied on `_wakeUtteranceInFlight` (still `NO` during speech onset).
   - *Fix*: Dispatched onset `setWakeListeningVisualState:YES` to `dispatch_get_main_queue()` with MRC `retain`/`release` + `_wakeGen` guard, coalesced waveform updates via `OSAtomicCompareAndSwap32`, added main-thread guard in `setWakeListeningVisualState:levelDB:`, reset `_waveBars` `layer.transform` on `hearing == NO`, and added `_isWakeHearing` to `PAComputeHudAlphas`.
   - *Evidence*: `testHudLayoutAndZenPolicy` wake-onset assertion + `PAHudLayoutPolicy.h` / `main.m` inspection.
3. **Awaiting-reply HUD/expression stuck on timeout**:
   - *Root cause*: `resetConversationToIdleNotifyEdge:` and `behaviourTick:` `replyTimedOut` reset `_conversationState` without reverting `"awaiting_reply"` or updating HUD visibility/copy.
   - *Fix*: Both paths now revert `"awaiting_reply"` -> `"neutral"`, clear `"Awaiting reply"` when no critical warning is active, and call `updateHudVisibilityAnimated:YES` on the main thread.
   - *Evidence*: `testHudLayoutAndZenPolicy` timeout assertion + `main.m` inspection.
4. **Landscape `_thoughtCard` overlap**:
   - *Root cause*: Landscape `eyeCenterY = 160 pt` + unbounded `cardH <= 118 pt` overlapped `_waveformContainer` and eyes.
   - *Fix*: `PAComputeStageLayoutMetrics` sets landscape `eyeCenterY = 124.0 pt`, caps `thoughtCardMaxH = 76.0 pt` (`10 pt` gap below waveform), and uses `NSLineBreakByTruncatingTail`.
   - *Evidence*: `testHudLayoutAndZenPolicy` landscape clearance assertions (`topGap=16.0`, `eyeToWaveformGap=10.0`, `waveformToCardGap=10.0`).

## 11. Unresolved Limitations

- Real device rendering, frame rate, and thermal/memory telemetry on the physical iPhone 4S (iOS 6.1.3) have not been executed yet in Phase 2 (pending explicit installation approval).
- `DESIGN.md` and `docs/PROCEDURAL_FACE_SPEC.md` were left unchanged in this phase so historical design intent remains intact; any final doc sync can be done after physical verification.

## 12. Physical-Device Validation Checklist

- [ ] **Idle appearance**: After `12s` of inactivity in `Active`, `_statusBarPill` and `_thoughtCard` fade out completely, leaving pure black `#000000` with living eyes.
- [ ] **Listening expression**: Direct wake onset transitions to `listening` geometry + `"Listening"` pill + real mic-driven `CALayer` waveform bars.
- [ ] **Thinking expression**: Turn submission transitions to `thinking` geometry + `"Thinking"` pill.
- [ ] **Speaking animation**: TTS playback drives `_waveBars` via real `AVAudioPlayer` metering (`CALayer` transform) without jitter.
- [ ] **Awaiting-reply expression**: After TTS finishes with follow-up open, eyes settle to `awaiting_reply` geometry with `"Awaiting reply"` pill.
- [ ] **Error & connection-loss visibility**: Disconnecting Wi-Fi/Edge shows `"Offline"` + `error` expression and stays visible until reconnected.
- [ ] **Battery warning visibility**: Unplugged battery `<= 10%` shows `"Low battery"` and stays visible even through inactivity until docked or > 10%.
- [ ] **Zen-mode toggle**: Two-finger tap toggles `_zenMode`, forcing all HUD to `0.0` when enabled and revealing contextual telemetry when disabled.
- [ ] **Portrait and landscape layout**: Rotate/verify `320x480pt` and `480x320pt` have zero eye/HUD overlap.
- [ ] **AmbientIdle & ObsidianStandby compatibility**: Screen touch wakes `AmbientIdle` cleanly; `ObsidianStandby` fades to `0.0` black and pauses `CADisplayLink`.
- [ ] **Responsiveness & frame rate**: Smooth 60 FPS blinks, saccades, and waveform scaling without UI stutter.
- [ ] **Thermal & memory behaviour**: Mach VM free RAM remains >= 150 MB during extended idle + conversation cycles.
