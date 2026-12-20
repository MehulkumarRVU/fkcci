# PocketCoach phone app — design (v1)

Date: 2026-12-20. Status: draft for approval.

## Intent
Phase 2 of PocketCoach (web → phone app → hardware device). Athletes train anywhere with the
phone's camera and get instant, steady technique feedback. No account: a short onboarding,
then everything runs and is stored on the phone, offline. An optional AI-coach key (the
user's own, for a free AI tier) turns a finished session into written coaching tips.

## Goals
- Open the app, answer three onboarding screens, start training within a minute.
- Live camera training for the 9 active categories with skeleton overlay, short on-screen
  cues (optionally spoken), live score and rep/combo count.
- Feedback identical to the server's rules for the same pose (parity-tested), correct at
  any camera orientation, ratio and distance (frame units + body units from day one).
- Cues that don't flicker: smoothed landmarks and a cue must hold before it changes.
- Session summary and local history; works fully offline.
- Optional AI coaching tips from a user-supplied key.

## Non-goals (v1)
Sign-in, accounts, sync or backup; coach mode; pricing/membership; adaptive training mode;
RTMPose (v2: swap behind the pose interface); the hardware device; tablets as a target
(they should still work).

## Anti-goals (a failure even if it works)
- Any image or video leaving the phone.
- The app needing a network to train or score.
- App rules silently drifting from the server's rules.
- An API key stored in plain text or sent anywhere except the provider the user chose.

## Approaches considered
- **A. Everything on the phone — chosen.** Flutter, on-device pose, scoring rules ported
  from the backend to Dart, local storage, parity tests against the Python analyzers.
  Offline, private, fastest, and the same layout carries to the hardware device. Cost: a
  third copy of the rules, kept honest by parity tests.
- B. Phone does pose, an anonymous server endpoint scores. One rule set, but needs network,
  suffers Render cold starts (up to a minute), adds an abusable endpoint, and doesn't carry
  to hardware.
- C. Move all rules into one shared data file first. Best long term; a large refactor of
  working code before the app shows anything. Revisit once rules settle.

## Decisions made with the user
- Approach A. No sign-in; basic onboarding.
- API key is for the AI coach only (user's own key for a free tier), optional.

## Platform and libraries (builder's calls, stated)
- Flutter (stable), iOS and Android, one codebase, in `fkcci/mobile/`.
- Pose: `google_mlkit_pose_detection` (on-device BlazePose, 33 landmarks matching
  MediaPipe indices, stream mode). Behind a `PoseSource` interface so RTMPose/ONNX can
  replace it later.
- Camera: `camera` plugin, image stream; front or back; portrait or landscape.
- Storage: `shared_preferences` (profile, settings); session history as JSON files via
  `path_provider`; API key in `flutter_secure_storage` (Keychain / Keystore).
- Speech: `flutter_tts`. Network (AI coach only): `http`.

## What the user sees
1. **Onboarding** (first launch only): (1) pick sport — 9 categories with icons;
   (2) level (beginner/intermediate/advanced) and dominant hand; (3) phone placement tips
   (full body in view, 2–3 m away, any orientation) with a "Start" button.
2. **Home**: chosen sport, skill picker (skills from that sport's analyzer), big Start
   button, last 3 sessions, buttons for History and Settings.
3. **Training** (full screen camera): skeleton overlay, one main cue at a time in large
   text, live score, rep/combo count where the sport has one, timer, pause and stop,
   front/back camera switch. A "step into frame" state until the full body is visible.
4. **Summary**: overall / technique / balance scores, reps, top 3 issues with how often
   they occurred, frames analysed, and "Get AI coaching tips" (only when a key is set).
5. **History**: list of past sessions (sport, skill, date, score); open one to see its
   summary; delete one or all.
6. **Settings**: sport, level, hand, default camera, voice cues on/off, AI coach (provider,
   model, key, "test key", remove key), "delete all my data".

## On-device engine (Dart, `mobile/lib/engine/`)
- **Frame units**: convert ML Kit image coordinates using the camera image size and
  rotation so x and y share one unit (mirrors `backend/.../shared/aspect.py`); mirror for
  the front camera.
- **Body units and lean angle**: port `shared/body_units.py`.
- **Smoothing**: EMA (alpha 0.4) on landmarks, skipping low-visibility points (mirrors
  `shared/smoothing.py`; measured +6 points of cross-distance agreement).
- **Cue hysteresis**: a new top cue must win for ~0.4 s before replacing the shown one.
- **Analyzers**: port the backend (authoritative) analyzers for the 9 active categories:
  boxing, table tennis, badminton, gym (AIGymCoach), and FitnessAnalyzer for stretching,
  mobility, rehabilitation, home workouts, calisthenics; plus shared balance, confidence
  gate, skill-level profiles, thresholds, scoring/blending, reference deviation.
- **Session scoring**: port `BaseAnalyzer.analyze_session` (smoothing, low-confidence frame
  rejection, outlier-rejecting aggregation, reaction measure) and per-sport counters
  (gym reps, boxing combinations).
- **Parity**: `ml_lab/scripts/export_parity_vectors.py` runs the Python analyzers on fixed
  random poses (all 9 categories × all skills × levels × hands, frame and session level)
  and writes `mobile/test/fixtures/parity.json`; Dart tests require identical feedback
  strings and scores within 0.01. CI runs both.

## AI coach (optional)
- Providers: Google Gemini, OpenRouter, Groq, NVIDIA (NIM). The last three use the
  OpenAI-compatible chat API; Gemini uses its own. User picks provider and model (sensible
  default per provider) and pastes their key; "test key" sends a tiny request.
- Sent: sport, skill, level, hand, session length, scores, rep count, top issues with
  counts, angle ranges per tracked joint. Never images, video, landmarks or a name.
  Shown once before the first request: "This sends your session numbers (no video) to
  <provider> using your key."
- Response shown as 3–5 short tips; saved with the session. Errors (no network, bad key,
  rate limit) show a plain message; training never depends on it.

## Testing
- Dart unit tests: frame units, body units, smoothing, hysteresis, every analyzer through
  the parity fixture, session scoring, AI request building (no network).
- Widget tests: onboarding flow, settings key storage, history.
- Dev input mode: a debug-only "replay clip" source feeds image files through the same
  pipeline, since the iOS simulator has no camera. Real-device check on one iPhone and one
  Android phone before calling it done.
- Performance target: ≥ 20 pose frames/s on a mid-range phone; UI at 60 fps.

## Calls made while writing this (check these)
- ML Kit reports `inFrameLikelihood` rather than MediaPipe's `visibility`; it is fed into
  the same 0.5 confidence gate, and the replay-clip tests confirm the gate behaves the same.
- App name "PocketCoach", bundle/application id `ai.pocketcoach.app` as a placeholder until
  you have a store account; history capped at the latest 500 sessions; cues in English.
- Onboarding values are all editable later in Settings; nothing is asked that the rules
  don't use (no name, age or email).

## Left to the builder
State management choice (keep it light), widget structure, visual styling (reuse the
website's colours), exact default model per AI provider (check live free-tier lists at
build time), app icon and name in stores, file layout under `mobile/`.
