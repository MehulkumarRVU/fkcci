# PocketCoach vision audit: findings and measured improvements

Date: 2026-12-20. Machine: MacBook (Apple M4 Pro, CPU unless noted). All numbers below come
from runs of the scripts in `ml_lab/scripts` and `ml_lab/live`; raw outputs are in `ml_lab/reports`.

## 1. Bugs found

### 1.1 Joint angles depend on the webcam's shape (all 45 analyzer/skill pairs affected)
`PoseUtils.calculate_angle` (`backend/app/pose_engine/shared/utils.py:62`),
`SportsAnalyzer.calculateAngle` (`frontend/js/sports-analyzer.js:43`) and
`repCounterCalcAngle` (`frontend/js/rep-counter.js:18`) compute angles from MediaPipe's
normalised x/y. MediaPipe divides x by frame width and y by frame height, so on any
non-square frame every angle is stretched. The browser never sends the frame size
(`RealtimeFeedbackRequest` has no width/height), so the backend cannot correct it.

Synthetic sweep (`scripts/ratio_harness.py`, every angle 0-180 at 24 limb orientations):

| Frame | mean error | max error | angles off by >10 deg |
|---|---|---|---|
| 1:1 | 0.0 | 0.0 | 0% |
| 4:3 and 3:4 | 6.5 | 16.3 | 27.5% |
| 16:9 and 9:16 | 12.8 | 32.0 | 54.1% |
| 21:9 | 18.8 | 47.8 | 64.0% |

Effect on real feedback: the same physical pose produced different feedback in 36% of
frames at 9:16 (portrait phone) and in up to 84% of frames for table-tennis skills. On
real dataset poses, a 16:9 webcam shifts elbow/knee/hip angles by 8-12 deg on average.

**Fixed (2026-12-20).** Clients now send `frame_width`/`frame_height` with landmarks
(`/api/analysis/realtime-feedback` and `/api/analysis/analyze`; both or neither, 1-16384 px).
The server converts landmarks to units of the frame's longer side
(`backend/app/pose_engine/shared/aspect.py`) before any analyzer runs; the browser does
the same for its instant local feedback and rep counting (`frontend/js/pose-aspect.js`).
Requests without a frame size behave exactly as before. Tests:
`backend/tests/test_frame_aspect.py` (14) and `frontend/tests/pose-aspect.test.js` (14),
now also run in CI. Harness with the athlete framed identically at every ratio
(`scripts/ratio_harness.py --same-size`): skills whose feedback changes with ratio went
from 45 of 45 to 0 of 45.

Unit change to note: y-measured thresholds are now in long-side units, so on landscape
frames they are slightly more lenient than before (e.g. `BALANCE_LEVEL_DIFF` 0.05 now
equals 0.089 of a 16:9 frame's height instead of 0.05). x-measured thresholds are unchanged
on landscape frames.

### 1.1b Distance thresholds depended on how much of the frame the athlete fills (fixed 2026-12-20)
Guard height, lean, hip rotation, head offset, knee/ankle level, lunge depth, anchor
distance and jump height were compared with fixed fractions of the frame, so the same
athlete got different feedback when standing further back or off-centre.

Now all of them are in **body units**: max(torso length, 1.4 x shoulder width), from
`backend/app/pose_engine/shared/body_units.py` and its browser twin `PoseBody` in
`frontend/js/pose-aspect.js`. Constants live in `shared/thresholds.py` and
`PoseThresholds.body`, each with the old value it replaces. Values keep the old behaviour
at a reference framing (athlete = 80% of a 16:9 frame's height), except:
- **Hip rotation / weight shift** (boxing Cross, combat, tennis, browser pivot check)
  recalibrated to 0.40 body units. The old values (0.57-0.68) were wider than real hips
  get (measured on 672 athlete images: median 0.39, p95 0.56), so "rotate your hips
  more" fired almost every time.
- **Fitness lean** is now the torso's angle from vertical (25 deg) in backend and browser.
  The browser check compared the torso's vertical length with 0.35 of the frame, so it
  never caught a real lean and could flag an athlete for standing close to the camera.
- Also fixed: four call sites could add an empty (None) message to the feedback list.

Verification: `backend/tests/test_body_relative.py` (36 tests: every registered sport and
skill, random poses, 6 framings from 30% to 90% of the frame, off-centre, 4 ratios) and
`frontend/tests/body-relative.test.js` (15 tests, including jump counting). Ratio
harness with the athlete's share of the frame changing per ratio: 45 of 45 skills
affected before, 0 of 45 after.

Real video (`scripts/distance_check.py`: Penn clips shrunk to 62% and 40% inside a larger
frame, RTMPose-s): the body unit tracks the athlete's size (0.608 and 0.383 measured vs
0.62 and 0.40 expected) and body-unit distances stay stable (ankle level median 0.33,
0.34, 0.34). Per-frame feedback still matches the full-size frame only ~60% of the time,
before and after this change, because the pose model's own noise at lower resolution
moves values across hard cut-offs (the reliability gate, stance-width ratio, angles).
Temporal landmark smoothing (EMA alpha 0.4) raises that to 66%; adding it to the live
path is the next step for stable feedback.

### 1.2 3D landmarks are thrown away
MediaPipe returns metric 3D `poseWorldLandmarks`, but `frontend/js/pose-detection.js:272`
only uses the 2D `poseLandmarks`. 2D angles differ from true 3D angles by 15-25 deg on
average when a limb points toward or away from the camera.

### 1.3 Dataset scripts no longer run
`dataset/compare_pose_models.py` and `train_pose_model.py` use `mp.solutions.pose`, which no
longer exists in current MediaPipe (1.5.0 and 0.10.35 checked). They need the Tasks API
(`PoseLandmarker`), as used in `ml_lab/scripts/extract.py`.

### 1.4 Legacy browser pose library
The web client loads `@mediapipe/pose@0.5.1675469404` (the deprecated "solutions" build).
Its replacement, `@mediapipe/tasks-vision`, adds a GPU delegate and world landmarks.

### 1.5 MediaPipe telemetry
Current MediaPipe Python builds try to upload usage logs ("clearcut") on start. Disable
this for the app and hardware builds.

## 2. Dataset: not fit to train coaching models

- `dataset/` holds 24,306 web-scraped sport photos in 26 folders. Only 3 match active
  categories: badminton 2,302, boxing 689, table_tennis 696. None at all exist for gym,
  stretching, mobility, rehabilitation, home workouts or calisthenics.
- Images are broadcast and stock photos, not training footage. There are no technique
  labels, no video, and no athlete identity, so no technique, rep or form model can be
  trained or validated on them.
- With a person detector: 38% of table_tennis images contain no person (product photos of
  tables and paddles), and 74% of boxing images contain 2 or more people. MediaPipe
  "found" a pose in 69 images that contain nobody, which poisoned the old training set.
- The existing sport-from-pose classifier is capped by the data, not the model. Six model
  types and two feature sets all land at macro-F1 0.61-0.64 (table tennis 0.37-0.41). A
  plain scene-image classifier scores 0.93 on the same split, because the label is
  learned from the court, table or ring, not from the body. The 90% gate in
  `dataset/MODEL_ACCURACY_AUDIT.md` cannot be met with pose features on this data.

Downloaded: **Penn Action** (2,326 clips, 15 actions, hand-labelled joints; UPenn academic
dataset, check terms before commercial use). It covers squat, pushup, pullup, situp,
jumping jacks, jump rope, bench press, clean and jerk, and tennis forehand/serve. It is used
here for the temporal model and as ground truth for pose accuracy.

## 3. Models trained and measured

### 3.1 Pose model accuracy (Penn Action test frames, ground-truth joints, 300 frames)
PCK@0.1 = share of joints within 10% of body size of the true joint.

| Model | PCK@0.1 | missed person | ms/frame | 9:16 PCK |
|---|---|---|---|---|
| MediaPipe Lite (current web default) | 0.829 | 7.3% | 20 | 0.817 |
| MediaPipe Full | 0.856 | 7.3% | 22 | 0.840 |
| MediaPipe Heavy | 0.876 | 5.3% | 20 | 0.868 |
| RTMO-s (one-stage, multi-person) | 0.942 | 0% | 27 | 0.917 |
| **RTMPose-s + YOLOX-tiny** | **0.950** | **0%** | **17** | 0.935 |
| RTMPose-m + YOLOX-m | 0.979 | 0% | 83 | 0.957 |

RTMPose-s is both more accurate and faster than every MediaPipe variant. It is Apache-2.0
and ships as ONNX, so it runs in ONNX Runtime (Web/WebGPU, Android, iOS/CoreML, Jetson/TensorRT).

### 3.2 Exercise recognition from motion (new, temporal)
Penn Action, 14 actions, official subject-disjoint split (1,212 train / 1,020 test clips):

| Model | accuracy | macro-F1 | CPU latency | size |
|---|---|---|---|---|
| Window statistics + gradient boosting | 89.0% | 0.893 | 0.16 ms/clip | n/a |
| **Temporal CNN (ONNX)** | **90.7%** | **0.908** | **0.4 ms/window** | 57k params |

Per class (temporal CNN): pullup 0.96, jumping jacks 0.97, pushup 0.91, squat 0.90,
situp 0.90, tennis serve 0.91, tennis forehand 0.89, bench press 0.80. This is the
foundation for rep counting and "is the athlete doing the selected drill" checks; it is
not a technique-quality score.

### 3.3 Scene model: athlete vs equipment-only, with sport context
Labels: sport x {athlete, equipment_only}; "equipment only" = no person detected and no pose.
Trained with random crops at 16:9, 4:3, 1:1, 3:4, 9:16 and 21:9.

| Model | test accuracy | table-only F1 | table-tennis athlete F1 | CPU |
|---|---|---|---|---|
| MobileNetV3-small embedding + logistic regression | 88.6% | 0.73 | 0.74 | 2.6 ms |
| **MobileNetV3-large fine-tuned (ONNX)** | **91.6%** | **0.81** | **0.81** | 6.8 ms |

With the sport selected in the UI (only that sport's two classes compared), the live
engine recognises **89.6% of table-only** test images and **98.5% of athlete** images.
Boxing has only 11 equipment-only images, too few to learn; collect more.
Portrait (9:16) remains the weakest ratio (F1 0.71). More portrait training images needed.

## 4. Live lab (`ml_lab/live`)
Desktop test bench: webcam or video, sport/skill picker that sets the context for every
model, traffic-camera style detection with ByteTrack IDs, athlete lock-on, aspect-correct
angles, backend analyzer feedback, scene and exercise panels, and live ratio switching.

Measured headless on Penn test clips (`live/selftest.py`), every ratio:

| Pose model | FPS | pose coverage | angle diff vs uncropped (median / p90) |
|---|---|---|---|
| MediaPipe Lite | 28-46 | 76-100% | 4-6 deg / 24-38 deg |
| RTMPose-s | 35-39 | 100% | 1.0-2.5 deg / 6-10 deg (pushup side view 74: L/R swaps) |

## 5. Recommendations, in order
1. Done: aspect-ratio fix and body-relative distance thresholds (1.1, 1.1b). Next: temporal smoothing + hysteresis on live feedback so it stops flickering near cut-offs.
2. Move the web client to `@mediapipe/tasks-vision` (GPU) or RTMPose-s via `onnxruntime-web`
   (WebGPU), and send world landmarks plus frame size.
3. Keep live feedback on-device (it already is); the server call per second adds network
   and Render cold-start latency without adding accuracy.
4. Replace sport-folder training with movement data: Penn Action now; then record consented
   athlete video per skill with rep and form labels. Use free vision-LLM tiers to pre-label.
5. Add temporal smoothing (One-Euro filter) and left/right consistency to cut angle jitter.
6. Deployment path: the same ONNX models serve web (onnxruntime-web), app (ONNX Runtime
   Mobile / CoreML / NNAPI) and hardware (Jetson TensorRT, or Raspberry Pi 5 + Hailo).

## 6. Free hosted AI tiers (checked 2026-12-20; limits change often, verify before use)
Hosted vision LLMs take 0.5-3 s per call and are capped per day, so they cannot drive
per-frame feedback. Use them for end-of-session coaching summaries, labelling training
data, and checking hard cases offline.

- **Google Gemini API**: free tier still exists for Flash / Flash-Lite and Gemma models.
  Google does not publish free-tier limits; community figures are about 10 RPM and 1,500
  requests/day. Best free vision option. Free-tier data may be used to improve Google products.
- **OpenRouter**: `:free` models capped at 20 RPM and 50/day (1,000/day after buying $10 of
  credits). Free vision models include NVIDIA Nemotron 3.5 Super VL and Gemma 4.
- **NVIDIA build.nvidia.com (NIM)**: free hosted endpoints for prototyping, including
  Llama 3.2 11B/90B Vision and Nemotron VL. Rate-limited; credit amounts unconfirmed.
- **Groq**: very fast, but recent reports say Llama 4 (its vision model) left the free
  tier and free limits dropped to about 10 RPM / 100 per day from 2026-12-14. Unconfirmed.
- **Hugging Face Inference Providers**: free accounts appear to get no monthly credit now;
  PRO ($9/month) includes $2. Hugging Face remains the place to get open models to run
  yourself (RTMPose, YOLOX, ViTPose, Qwen-VL, SmolVLM).
- **Cloudflare Workers AI**: 10,000 Neurons/day free, shared across models; vision-model
  cost per call not published.

## 7. Hardware for tests and training
The MacBook was enough for everything here (scene fine-tune about 2 minutes on MPS;
temporal model seconds). The RTX 5060 laptop (8 GB VRAM) is the better fit for: fine-tuning
RTMPose/ViTPose or video models on larger datasets, CUDA/TensorRT latency tests that
match a Jetson-class hardware target, and long batch runs. Run the same
`ml_lab` scripts there with `onnxruntime-gpu`; `engine.py` picks CUDA when present.

Sources: Gemini rate limits https://aistudio.google.com/docs/rate-limits ; OpenRouter
pricing https://openrouter.ai/pricing ; NVIDIA NIM tracker
https://mvalentsev.github.io/awesome-free-ai-coding/providers/nvidia-nim/ ; Groq
https://tokenmix.ai/blog/groq-free-tier-limits-2026 ; Hugging Face
https://www.developersdigest.tech/models/free-api/huggingface ; Cloudflare
https://llms.free/apis/cloudflare-workers-ai

## 8. Phone app (phase 2), started 2026-12-20
Flutter app in `mobile/` (iOS + Android), no sign-in, fully on the phone. Design:
`docs/superpowers/specs/2026-12-20-phone-app-design.md`; plan:
`docs/superpowers/plans/2026-12-20-phone-app.md`.
- The backend rules for all 9 categories are ported to Dart and proven identical by a parity
  fixture exported from the Python analyzers: 2,160 frame cases and 90 sessions, every
  feedback string equal and every number within 0.01 (`ml_lab/scripts/export_parity_vectors.py`).
- Frame units and body units are built in; live landmarks are smoothed (EMA 0.4) and a cue
  must stay on top 0.4 s before it changes, so feedback doesn't flicker.
- Optional AI coach with the user's own free-tier key (Gemini, OpenRouter, Groq, NVIDIA),
  stored in Keychain/Keystore; sends only session numbers, never video.
- 43 automated tests (`flutter test`), plus a simulator walkthrough with screenshots.
