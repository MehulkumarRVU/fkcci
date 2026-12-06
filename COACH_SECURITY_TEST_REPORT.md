# Coach Mode Security Test Report

**Date:** 2026-12-06
**Branch:** `fix/coach-mode-hardening`

Every result below was produced by running the tests; none are estimated.

## 1. Backend test suite (pytest)

Command: `python -m pytest backend/tests` (run from the repository root).

| Run | Passed | Failed | Skipped |
| --- | --- | --- | --- |
| Full suite, before this work | 131 | 0 | 1 |
| Full suite, after this work | 185 | 0 | 1 |

The skipped test needs a live Redis server. No existing test was deleted or
weakened.

New file `backend/tests/test_coach_security.py` has 54 tests:

| Area | What is tested |
| --- | --- |
| XSS input | 7 payloads × 2 signup endpoints (script tag, `img onerror`, `svg onload`, encoded HTML, attribute break-out, `javascript:` URL, space) are all rejected with 422 |
| Username rules | Too short, too long and empty are rejected; `A.b_c-…` is accepted; old usernames still log in |
| Skill level | `<b>x</b>`, `expert`, `BEGINNER`, empty: rejected at signup; HTML in profile update rejected; valid update works |
| Dominant hand | HTML and `both` rejected at signup and in profile update |
| Passwords | 5 characters → 422; 6 → 201; 129 → 422, for both athlete and coach signup (direct API calls) |
| Notes | 5,000 characters accepted; 5,001 and 200,000 → 422; empty and whitespace → 400; stored verbatim; latest-N paging |
| Session tagging | Own session accepted; another athlete's or a missing session → 400 (as coach and as athlete) |
| IDOR, coach vs coach | Coach B is blocked (403) from coach A's athlete on all of: monthly report, coach PDF, session, session PDF, notes (read and write) |
| IDOR, athlete vs athlete | Athlete A is blocked from B's session, session PDF, notes, report, and from editing B's session |
| Coach session access | Connected coach can read a session and download its PDF, but can't edit or delete it |
| Revocation | After the coach disconnects **and** after the athlete leaves, all five endpoints return 403 on the next request |
| Rejected / cancelled | Neither gives the coach any access |
| Role spoofing | An `X-Role: coach` header from an athlete is ignored (403) |
| Invite codes | Code ≥ 12 characters; expired after 7 days (join → 404, GET → none); the 11th wrong code → 429; joining clears the pending request |
| Database rules | A second pending request raises an IntegrityError; startup survives existing duplicates and skips the index |
| Dashboard | Unscored sessions don't crash summary, report or PDF; leaderboard ranks with stable ties and ignores sessions older than 30 days; athlete list includes session counts |
| PDF | Username `<a href='javascript:…'>` and skill level `<b>` produce a valid PDF with no link (`/URI`) |

## 2. Browser tests (Chrome, local servers)

Run with puppeteer-core against a local backend (fresh SQLite database) and
the static frontend.

### Legacy-record XSS suite

The seed data was written straight into the database, bypassing validation,
to mimic old records:
- 6 athletes whose usernames contain payloads (`img onerror`, `svg onload`,
  `<script>`, a JS-string break-out, an attribute break-out, encoded HTML)
- the attribute payload also used as their skill level
- a pending request from an `svg` username
- a coach with an `img` username
- payloads in notes and in a session's `session_data`

Each payload increments `window.__pwned` if it runs.

**Result: 65 / 65 checks passed.**

| Page | Checked |
| --- | --- |
| Coach dashboard at 320 / 390 / 768 / 1366 px | Script count 0; no injected elements; names shown as literal text; pending request, leaderboard and invite expiry shown; no sideways scrolling; no JS errors |
| Athlete report modal | Script count 0; notes shown as text; `0 / 5000` counter; textarea capped at 5,000; a 5,001-character note (cap removed in the page) refused with "Message is too long (max 5000 characters)"; coach sends a note; tips readable; PDF downloads with a sanitized filename |
| Coach viewing a session | Page opens read-only; athlete-supplied session data shown as text; session notes visible; PDF downloads; no sideways scrolling at 320 and 1366 px |
| Athlete dashboard at 320 / 1366 px | Notes shown as text, script count 0, counter present, empty reply gets a message |
| Athlete profile, coach search at 320 px | Malicious coach name shown as text; script count 0 |
| Signup form | HTML username refused with a readable message: "Username can only contain letters, numbers, underscores (_), periods (.) and hyphens (-)" |

During this run one layout bug was found and fixed: a long name in the "Most
Active" card widened the page by 134 px at 1366 px.

### End-to-end regression (earlier scripts, re-run on the new code)

| Script | Result | Notes |
| --- | --- | --- |
| API flow, 44 checks | 43 / 44 | The one "failure" is informational: coach accounts can still start training sessions, which is unchanged and out of scope |
| UI flow, 28 checks | 26 / 28 | Both "failures" are expected: that script made its pending request from an HTML username, which signup now refuses, so there was no request to display |

## 3. Production verification

Run on 2026-12-06 against https://fkcci.vercel.app and
https://pocketcoach-ai-backend.onrender.com after commit d88f44e was
deployed. Test accounts: `qa_live_c_7f78a6`, `qa_live_a1_7f78a6`,
`qa_live_a2_7f78a6`.

**Live API: 31/31 passed.**

| Area | Checks |
| --- | --- |
| Validation | HTML username (athlete and coach), 2-character username, 5-character password, `<script>` skill level → 422 |
| Invite codes | 12 characters with `expires_at` (7 days); wrong code → 404; join → 200 |
| Coach session access | Connected athlete's session → 200, its PDF → 200; edit → 403 |
| IDOR | Unconnected athlete's session and monthly report → 403; another athlete's session → 403 |
| Coach analytics | Athlete list has `total_sessions` / `this_month_sessions`; summary → 200 |
| Notes | 5,000 characters → 201; 5,001 → 422; whitespace → 400; another athlete's session → 400; `?limit=1` returns the newest; other athlete reading the thread → 403 |
| Revocation | After disconnect: session, PDF and notes → 403 |

**Live browser (Chrome, headless): 18/18 passed.**

- The athlete dashboard at 320 px shows a `<script>alert(1)</script>` note
  as plain text: no script element, no dialog. Character counter present.
  No horizontal overflow.
- The coach dashboard at 320 px and 1366 px lists the athlete. The report
  modal shows the note as text and links to the session page. No overflow.
- The coach can open the athlete's session page.
- No alert or confirm dialogs and no page errors.

The first browser run failed 2 checks because the test script saved the
athlete's account before connecting them to the coach, so the dashboard's
cached `coach_id` was empty. The script was corrected to reload the account
after joining. The app itself refreshes that cache when the profile page,
where athletes join, is opened.

**Production data audit** (`backend/scripts/audit_account_fields.py`,
read-only, run after a backup): 25 accounts checked, 0 usernames outside
the rules (none contain HTML), 0 invalid skill level or dominant hand values.
No account needed changing.
