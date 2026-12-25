# Dataset sources and attachments

This repository contains sports dataset placeholders under `dataset/`.

## Attached dataset sources

- `archive (2)` attachments include a `sports/` folder with raw dataset assets for:
  - badminton
  - baseball
  - basketball
  - boxing
  - chess
  - cricket
  - fencing
  - football
  - formula1
  - gymnastics
  - hockey
  - ice_hockey
  - kabaddi
  - motogp
  - shooting
  - swimming
  - table_tennis
  - tennis
  - volleyball
  - weight_lifting
  - wrestling
  - wwe

- `archive (3)` attachments include a Kaggle-style dataset scaffold with:
  - `dataset/train.csv`
  - `dataset/test.csv`
  - `dataset/sample_submission.csv`
  - `dataset/train/`
  - `dataset/test/`

## Imported archive data

The attached archives were imported into the repo as follows:

- `dataset/archive2/` — imported from `archive (2)/sports/`
- `dataset/archive3/` — imported from `archive (3)/dataset/`
- `dataset/archive_manifest.json` — import summary
- `dataset/import_archives.py` — helper script to refresh the import

Imported details:

- `archive2` categories imported: 21
- `archive2` files copied: 14,346
- `archive3` items copied: 10,286

Supported categories copied into existing repo directories:

- badminton
- basketball
- fencing
- football
- gymnastics
- hockey
- ice_hockey
- tennis
- volleyball
- wrestling

New categories created in `dataset/` from archive2:

- baseball
- boxing
- chess
- cricket
- formula1
- kabaddi
- motogp
- shooting
- swimming
- table_tennis
- weight_lifting
- wwe

Structured archive3 train images are also merged into sport folders as:

- `dataset/<sport>/archive3/train/`

Archive3 label mapping:

- Badminton → badminton
- Cricket → cricket
- Wrestling → wrestling
- Tennis → tennis
- Soccer → football
- Swimming → swimming
- Karate → karate

## Requested Kaggle dataset searches

Use these searches to locate supplemental datasets on Kaggle:

- [pickleball](https://www.kaggle.com/search?q=pickleball)
- [squash](https://www.kaggle.com/search?q=squash)
- [muay thai](https://www.kaggle.com/search?q=muay+thai)
- [kickboxing](https://www.kaggle.com/search?q=kickboxing)
- [taekwondo](https://www.kaggle.com/search?q=taekwondo)
- [judo](https://www.kaggle.com/search?q=judo)
- [brazilian jiu jitsu](https://www.kaggle.com/search?q=brazilian+jiu+jitsu)
- [handball](https://www.kaggle.com/search?q=handball)
- [calisthenics](https://www.kaggle.com/search?q=calisthenics)
- [stretching](https://www.kaggle.com/search?q=stretching)
- [rehabilitation exercise](https://www.kaggle.com/search?q=rehabilitation+exercise)
- [mobility exercise](https://www.kaggle.com/search?q=mobility+exercise)
- [home workout](https://www.kaggle.com/search?q=home+workout)

## Integration guidance

- Copy files from `archive (2)/sports/<sport>/` into the matching `dataset/<sport>/` directory.
- Add CSV or annotation files from `archive (3)/dataset/` into `dataset/<sport>/` as needed.
- For sports not yet in the repo, create a matching directory under `dataset/` and add a placeholder `README.md`.

## Notes

This file records the dataset sources currently available in attachments, the completed archive import, and the requested Kaggle sources for the repo.

## Movement datasets for the 9 app categories (added 2026-12-20)

Kept under `dataset/external/` (gitignored, never committed or redistributed). Check each licence before commercial use.

| Dataset | Covers | Data | Licence | Status |
|---|---|---|---|---|
| Penn Action | squat, pushup, situp, jumping jacks, tennis | 2,326 clips, 2D joints | academic (UPenn) | `external/penn_action` |
| MM-Fit | home workouts, gym, calisthenics: squats, pushups, lunges, situps, jumping jacks, dumbbell rows/presses, tricep extensions, lateral raises, bicep curls | 2D + 3D pose, IMU, rep labels (pose zip, 1.7 GB; raw video on Zenodo 7672767, 40 GB, not downloaded) | code MIT; video CC BY 4.0 (Zenodo) | `external/mm_fit` |
| EC3D | squats, lunges, planks done correctly and with labelled mistakes | 3D pose sequences (25 joints) | none stated (ACCV 2022 research release): research use only | `external/ec3d` |
| UI-PRMD | rehabilitation: deep squat, hurdle step, inline/side lunge, sit-to-stand and 5 more, correct + incorrect reps | Vicon/Kinect skeletons | ODC-PDDL (public domain) | original site offline (404), Wayback offline: retry later |
| QEVD (Qualcomm) | fitness coaching with live feedback | 300k clips + 149 coached workouts | Qualcomm research-only licence, OneID login | needs the user's login |
| 3DYoga90 | stretching / mobility (90 yoga poses) | RGB video + 3D skeletons | reported CC BY-NC-SA 4.0 (confirm in repo) | not downloaded |
| OpenTTGames | table tennis matches, 120 fps | 33 GB video + events | CC BY-NC-SA 4.0 | not downloaded (size, non-commercial) |
| BoxingVI | 6 punch types, 6,915 clips with keypoints | YouTube-derived | not stated | not downloaded |
| MultiSenseBadminton / ShuttleSet | badminton strokes | sensors + skeleton / match video | check data-availability statements | not downloaded |
