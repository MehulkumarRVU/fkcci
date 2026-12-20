# PocketCoach — phone app

Offline technique coaching with the phone camera, for the 9 active PocketCoach categories.
No account: three onboarding screens, then everything runs and is stored on the phone.
Design: `docs/superpowers/specs/2026-12-20-phone-app-design.md`.

## Run

```bash
cd mobile
flutter pub get
flutter run                                  # real device (camera + ML Kit)
flutter run --dart-define=REPLAY=squat       # debug only: replays a recorded squat (simulator has no camera)
```

Replay clips (`squat`, `pushup`, `tennis_forehand`) are generated locally and not committed,
because they are derived from the Penn Action research dataset:
`ml_lab/.venv/bin/python ml_lab/scripts/export_replay_asset.py` (see `assets/replay/README.md`).

## Test

```bash
flutter analyze
flutter test                                  # engine parity, live pipeline, storage, AI client, UI flows
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/app_test.dart --dart-define=REPLAY=squat -d <simulator id>
```

The walkthrough saves screenshots to `build/screenshots/`.

## How it fits together

| Folder | What |
|---|---|
| `lib/engine/` | Dart port of the backend rules (`backend/app/pose_engine`): analyzers for the 9 categories, confidence gate, body units, session scoring. |
| `lib/live/` | Frame units (camera pixels to one unit on both axes), live smoothing, steady cue selection. |
| `lib/pose/` | `PoseSource`: ML Kit on the camera stream, or a replay. |
| `lib/training/` | One training session: live feedback, reps/combos, samples for the final score. |
| `lib/data/` | Profile/settings, history (JSON files, latest 500), AI key in secure storage. |
| `lib/coach/` | Optional AI coach (Gemini, OpenRouter, Groq, NVIDIA) with the user's own key; sends only session numbers. |
| `lib/ui/` | Screens: onboarding, home, training, summary, history, settings. |

### Keeping the rules in step with the server

`test/fixtures/parity.json` holds the Python analyzers' outputs for 2,160 frames and 90
sessions. After changing any rule in `backend/app/pose_engine`, regenerate it and port the change:

```bash
backend/.venv/bin/python ml_lab/scripts/export_parity_vectors.py
cd mobile && flutter test test/engine
```

## Platform notes
- iOS 15.5+, Android minSdk 24. Camera permission text in `ios/Runner/Info.plist`.
- App id `ai.pocketcoach.app` is a placeholder until a store account exists.
- Android builds need the Android SDK command-line tools (`flutter doctor`).
