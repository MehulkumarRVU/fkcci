# Production Readiness Report

**Date:** 2026-12-06

This report covers Coach Mode readiness for controlled onboarding of real
coaches, plus the project-wide items that still block a wider launch. The
milestone plan is in PRODUCTION_READINESS_CHECKLIST.md.

## Deployment

| | |
| --- | --- |
| Frontend | https://fkcci.vercel.app (Vercel, deploys from `main`) |
| Backend | https://pocketcoach-ai-backend.onrender.com (Render free plan, deploys from `main`) |
| Coach Mode hardening | Branch `fix/coach-mode-hardening`; see "Deployment status" below |

## Coach Mode acceptance criteria

| # | Criterion | Status | Evidence |
| --- | --- | --- | --- |
| 1 | Stored XSS fixed | Completed | Browser suite: script count 0 on every page and width |
| 2 | Legacy malicious usernames can't execute | Completed | Payloads written straight into the database: none ran |
| 3 | Username validation enforced server-side | Completed | 14 XSS + 6 length tests (422) |
| 4 | Skill-level validation enforced server-side | Completed | Signup and profile-update tests |
| 5 | Coach and athlete password validation | Completed | Direct API tests: 5 → 422, 6 → 201, 129 → 422; reset → 400 |
| 6 | Message length limits | Completed | 5,000 accepted, 5,001 / 200,000 → 422; counter in UI |
| 7 | Session ownership validation for notes | Completed | Another athlete's or a missing session → 400 |
| 8 | Cross-coach access blocked | Completed | 6 endpoints → 403 |
| 9 | Cross-athlete access blocked | Completed | 5 endpoints → 403 |
| 10 | PDF authorization | Completed | Coach and session PDFs: owner / connected coach only |
| 11 | Disconnection revokes access immediately | Completed | Both directions, next request → 403 |
| 12 | Invite codes secure | Completed | 72-bit, 7-day expiry, 10 wrong guesses / 15 min |
| 13 | Existing features still work | Completed | 185/185 backend tests; API flow 43/44 (1 informational) |
| 14 | Regression tests pass | Completed | See COACH_SECURITY_TEST_REPORT.md |
| 15 | Production deployment independently verified | See "Deployment status" | |

## Deployment status

Not yet deployed. This section is updated after the live check.

## Remaining blockers (whole project)

| Item | Status |
| --- | --- |
| Real-device testing (low-end Android, iPhone, older laptop) | Not started. All tests used desktop Chrome with device emulation |
| Athlete and coach pilot (see CONTROLLED_ATHLETE_PILOT_PLAN.md) | Not started |
| Production data audit for old malicious usernames | Blocked: needs production database access; run `backend/scripts/audit_account_fields.py` |
| Hosting capacity: Render free plan (<1 CPU, sleeps when idle; login p95 27.5 s at 50 users at once) | Open: needs a paid plan before larger groups |
| Content-Security-Policy header | Not started (defence in depth) |
| Experimental sport classifier (68.9%) | Not used in live coaching; leave it out |
