# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users
A broad mix, with no single primary user (confirmed 2026-12-20):
- solo amateur athletes training at home or in a gym with the phone propped up;
- people doing stretching, mobility or rehabilitation routines who need safe, steady guidance;
- coaches checking students' technique.

## Product Purpose
PocketCoach gives live technique feedback from the phone camera for 9 categories: Boxing, Table Tennis, Gym, Badminton, Stretching, Mobility Training, Rehabilitation, Home Workouts and Calisthenics. Success means the user moves better: they get a clear live cue during a set and a score with tips after it.

## Positioning
Everything runs on the phone. There is no account and no sign-in, the camera frames never leave the device, and it works offline. An optional AI coach writes tips, either on the phone (Gemma 4 E2B, a one-time 2.6 GB download) or with the user's own key.

## Operating Context
The phone stands on the floor or a shelf 2–3 m away while the user moves. The live screen must be readable at a distance and mid-exercise. Setup, history and settings happen up close, between sets.

## Capabilities and Constraints
- Flutter app. Android first (minSdk 30); iOS later.
- ML Kit pose runs on-device. The rules are a Dart port of the backend pose engine, kept in step by parity tests.
- Storage is local: a profile, the latest 500 sessions and settings.
- Onboarding is three screens.
- Images must be bundled so the app works offline.

## Brand Commitments
- Name: PocketCoach AI.
- On 2026-12-20 the user chose a new look from their inspiration folder (`../../app ui inspo`) over the website's TrinariX purple and gold.
- Real human photos replace emoji and vector icons, both in onboarding and in category cards.

## Evidence on Hand
- Category photos and the boxing demo clip from Pexels, credited in `assets/photos/CREDITS.md`.
- No testimonials, user counts or accuracy claims exist. Do not invent any.

## Product Principles
1. Private by default: nothing leaves the phone unless the user turns it on.
2. Readable from across the room while the user is moving.
3. Honest feedback: show a score only when the pose is confident, and never overclaim.
4. Zero setup: open the app, pick a sport and start.

## Accessibility & Inclusion
- Cues are colour-coded and are also spoken (voice option) and written out.
- Contrast must hold on a phone in a bright gym.
