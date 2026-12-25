# Photo credits

All photos are from Pexels and fall under the Pexels License (https://www.pexels.com/license/).
That licence allows free commercial use and modification and does not require attribution.
It does not allow selling the photos unaltered, or implying that a pictured person endorses the app.

The copies here are resized and compressed (900–1080 px wide, JPEG quality 78, metadata stripped).
"See page" means the search results did not name the photographer. Their name is on the photo's page.

| File | Used for | Photo | Photographer |
|---|---|---|---|
| hero.jpg | Onboarding 1 (welcome) | https://www.pexels.com/photo/39103618/ | see page |
| about.jpg | Onboarding 2 (about you) | https://www.pexels.com/photo/40293500/ | Jaya Santoso |
| placement.jpg | Onboarding 3 (phone set-up) | https://www.pexels.com/photo/8173450/ | see page |
| boxing.jpg | Boxing | https://www.pexels.com/photo/39141443/ | Jeny Godjali |
| table_tennis.jpg | Table Tennis | https://www.pexels.com/photo/38446229/ | Anat Landa |
| gym.jpg | Gym | https://www.pexels.com/photo/19722863/ | see page |
| badminton.jpg | Badminton | https://www.pexels.com/photo/8796050/ | Luthfi Ali Qodri |
| stretching.jpg | Stretching | https://www.pexels.com/photo/6246256/ | KoolShooters |
| mobility_training.jpg | Mobility Training | https://www.pexels.com/photo/11822577/ | Yog Guru Mohan |
| rehabilitation.jpg | Rehabilitation | https://www.pexels.com/photo/30483061/ | Cansu Hangül |
| home_workouts.jpg | Home Workouts | https://www.pexels.com/photo/6975784/ | see page |
| calisthenics.jpg | Calisthenics | https://www.pexels.com/photo/4803683/ | Ketut Subiyanto |

## Demo video

| File | Used for | Source | Creator |
|---|---|---|---|
| ../demo/boxing_guard.mp4 | Settings: Watch a demo (boxing guard) | https://www.pexels.com/video/6296168/ | see page |
| ../demo/boxing_guard_poster.jpg | Frame from the same clip | as above | as above |

The video was re-encoded (720 px wide, H.264, no audio, 0.6 MB). The instructions shown over it are the app's own.

## App icon and fonts

- `assets/brand/icon.png` and the Android launcher icons were drawn for this app with ImageMagick, in Barlow Condensed on the app's palette.
- The fonts (Poppins, Barlow Condensed) are under the SIL Open Font License. Each licence is in `assets/fonts/OFL-*.txt`.

## Colour grade

Every photo here, and the demo poster, has the app's cool teal grade baked in (ImageMagick `-color-matrix`: 25% less saturation, pulled toward teal), so the app draws them without a runtime filter.

## 3D athlete on the website (`../athlete/`)

- Built with Blender by `ml_lab/scripts/build_athlete.py`. The person does not exist: the body, trainers, eyes, brows, lashes and base skin colour come from the MakeHuman system assets, released as CC0 (https://static.makehumancommunity.org/).
- The add-on MPFB (GPL-3.0-or-later) was only used as a tool to create the model. None of its code is part of the site.
- The kit, gloves, sweatbands, painted hands, hair and all bump textures were made for this project by the script and by `frontend/js/athlete-body.js`.
