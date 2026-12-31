# TARS UI Redesign (Phase 3: Perfect Circular Eyes + Visible Hybrid HUD)

## 1. Baseline & Isolation Reference

- **Base staging commit**: `125de5bfff558a832172ffb68912590fcdda252e` (`Merge pull request #58 from SaurabhK0205/fix/tars-wake-conversation-idle-reliability`)
- **Inherited Phase 2 state**: `/Users/thismac/projects/found_iphone4s_ui_phase2` (`ui/tars-face-hud-redesign`), untouched.
- **Phase 3 worktree**: `/Users/thismac/projects/found_iphone4s_ui_phase3` (`ui/tars-circular-face-hud-redesign`).
- **Inherited Phase 2 SHA-256 baseline**:
  - `PhysicalAgent/main.m`: `051052b2cb3b474aebbe2b4d1dc6965c6e19de36a18507900da9b7a11e892ecc`
  - `PhysicalAgent/PAHudLayoutPolicy.h`: `60d4846262573270abdecd5dd71381ca0cb2db2fd39cdc90f62f6c0bf9f2318f`
  - `tests/test_native_audit.m`: `89b5c64640f9ca99bc01a121a7a2372e03bee11a660fe1b8e0ba95a3092fff1a`

## 2. Circular-Eye Design Rationale

- Replaced the 4-corner squircle `UIBezierPath` in `ProceduralEyeView.drawRect:` with `[UIBezierPath bezierPathWithOvalInRect:circleRect]` (`W == H == 76.0f`), producing antialiased circular eyes at 2x Retina (`152 x 152 px` per eye) with zero polygonal edges and zero corner-radius artifacts.
- Expressions preserve the circular outer silhouette (`scaleX == scaleY`) across `neutral`, `listening`, `thinking`, `amused`, `skeptic`/`skeptical`, `awaiting_reply`, `error`, and `sleepy`, communicating state through even-odd parabolic eyelid masks (`ApplyEyelidEOClip`) and subtle hotspot gaze offsets.

## 3. Candidate Eye-Size Comparison (`64pt`, `76pt`, `88pt`)

Computed via `PAComputeStageLayoutMetrics` and verified in `testHudLayoutAndZenPolicy`:

| Candidate | Stage (pt) | Diameter | Gap | Total Footprint | Left / Right X | Eye Y Range | Top HUD Gap | Waveform Y | Max Card Top / Max H |
|---|---|---|---|---|---|---|---|---|---|
| 64pt Portrait | `320 x 480` | `64 x 64` | `28` | `156` | `82.0` / `174.0` | `198.4..262.4` | `160.4` | `284.4..302.4` | `356.0` / `108.0` |
| **76pt Portrait (Selected)** | `320 x 480` | `76 x 76` | `34` | `186` | `67.0` / `177.0` | `192.4..268.4` | `154.4` | `290.4..308.4` | `356.0` / `108.0` |
| 88pt Portrait | `320 x 480` | `88 x 88` | `38` | `214` | `53.0` / `179.0` | `186.4..274.4` | `148.4` | `296.4..314.4` | `356.0` / `108.0` |
| **76pt Landscape (Selected)** | `480 x 320` | `76 x 76` | `34` | `186` | `147.0` / `257.0` | `84.0..160.0` | `50.0` | `172.0..190.0` | `238.0` / `72.0` |

**Decision**: `76 x 76 pt` with `34 pt` spacing (`186 pt` total footprint, 58% of `320 pt` width) provides strong circular silhouette clarity at desk distance while keeping `154.4 pt` portrait and `50.0 pt` landscape clearance below the top telemetry strip.

## 4. Expression Geometry & Palette

- **Palette**: Pure black `#000000`, primary cyan `#70DDF2`, muted cyan `#438B9D`, slate `#687B89`, positive `#70CFA7`, warning `#E9B85F`, error `#E36A72`.
- **States**:
  - `neutral`: `1.0` circle, centered highlight (`#70DDF2`).
  - `listening`: `1.04` uniform attentive circle, upward highlight (`#70DDF2`).
  - `thinking`: `0.96` circle, asymmetric upper lids (`0.24`/`0.14`), upward-right gaze (restrained violet).
  - `amused`: `1.0` circle, asymmetric lower-lid squint (`0.26`/`0.32`, `#70CFA7`).
  - `skeptical` (`skeptic`): `1.0` circle, left open, right narrowed (`upperLidY=0.42`, `-10 deg`, `#E9B85F`).
  - `awaiting_reply`: `1.0` circle, slight lower lid (`0.08`, `#70CFA7`).
  - `error`: `0.96` circle, angled serious upper lids (`upperLidY=0.36`, `+14 deg`, `#E36A72`).
  - `sleepy`: `1.0` circle, gradual eyelid closure (`upperLidY=0.68`, `#687B89`).

## 5. Visible Hybrid HUD & Visibility Rules

- **Top Telemetry (`_statusBarPill`)**: Borderless, transparent background, monospace `HH:mm` (left), `ONLINE` / `OFFLINE` / `USB ONLINE` (center), `100%` (right). Visible at `0.72` alpha during Active idle, `0.88` during active turns, `0.95` on critical warnings, `0.32` in `AmbientIdle`.
- **Bottom Status (`_thoughtCard`)**: Borderless centered label (`STANDBY` at `0.65` alpha in Idle; `LISTENING`, `THINKING`, `SPEAKING`, `AWAITING REPLY`, `OFFLINE`, `LOW BATTERY`, `TURN FAILED` at `1.0` alpha when active/critical) with up to 2-line truncated caption beneath.
- **Zen Mode**: Double-tap hides ordinary HUD elements (`0.0` alpha) while keeping `_hasCriticalBatteryWarning` and `_hasConnectionError` visible (`0.85`/`1.0` in Active, `0.60`/`0.70` in `AmbientIdle`).

## 6. Animation Timings & Performance

- Blink: `0.080s` ease-in close, `0.100s` ease-out open.
- Expression morphs: `0.18s` (`alert`/`surprised`/`error`/`listening`), `0.25s` standard, `0.55s` sleep.
- Quiet idle: `startBreathingCycle` no longer runs an infinite `HUGE_VALF` scale loop.
- GPU & memory safety: `#000000` canvas, `shadowOpacity = 0.0f` on eyes, `CALayer.transform` waveform bars driven by real `AVAudioPlayer`/`AVAudioRecorder` metering + coalesced main-queue AudioQueue updates.

## 7. Files Changed

- [PhysicalAgent/main.m](file:///Users/thismac/projects/found_iphone4s_ui_phase3/PhysicalAgent/main.m)
- [PhysicalAgent/PAHudLayoutPolicy.h](file:///Users/thismac/projects/found_iphone4s_ui_phase3/PhysicalAgent/PAHudLayoutPolicy.h)
- [tests/test_native_audit.m](file:///Users/thismac/projects/found_iphone4s_ui_phase3/tests/test_native_audit.m)
- [docs/UI_REDESIGN_PHASE_3.md](file:///Users/thismac/projects/found_iphone4s_ui_phase3/docs/UI_REDESIGN_PHASE_3.md)

## 8. Visual Evidence (Simulated CoreGraphics Previews at 2x Retina)

All previews below were rendered on macOS using CoreGraphics (`CGPathAddEllipseInRect`, `ApplyEyelidEOClip`, and `PAComputeStageLayoutMetrics`) and represent simulated off-device previews rather than physical iPhone 4S captures:
- `phase3_size_comparison.png` (`64pt` / `76pt` / `88pt` comparison)
- `phase3_portrait_idle.png`, `phase3_portrait_listening.png`, `phase3_portrait_thinking.png`, `phase3_portrait_speaking.png`, `phase3_portrait_error.png`
- `phase3_landscape_idle.png`, `phase3_landscape_active.png`

## 9. Known Limitations & Physical-Device Validation Checklist

- Live UIKit/CoreAnimation rendering, 60 FPS frame pacing, IPS contrast, and Mach VM free RAM (>= 150 MB) on the physical iPhone 4S require on-device testing once authorized.
- [ ] Verify circular eye antialiasing and `#000000` bezel blend on physical 3.5" Retina IPS display.
- [ ] Verify persistent top telemetry (`HH:mm`, `ONLINE`, `100%`) and bottom `STANDBY` legibility at 2-3 ft in Idle.
- [ ] Verify `LISTENING`, `THINKING`, `SPEAKING`, `AWAITING REPLY`, `OFFLINE`, and `LOW BATTERY` states + Zen mode override.
- [ ] Verify portrait (`320x480`) and landscape (`480x320`) rotation without overlap or clipping.
