# Coach Mode

Coach Mode lets a coach connect with athletes, follow their training, message
them, and download reports. This document describes what is implemented today.
Security details are in COACH_SECURITY_AUDIT.md and test results in
COACH_SECURITY_TEST_REPORT.md.

## Sports covered

A coach sees every connected athlete, whatever their sport. Coach Mode is not
limited to particular sports and works with all nine active training
categories:

1. Boxing
2. Table Tennis
3. Badminton
4. Gym
5. Stretching
6. Mobility Training
7. Rehabilitation
8. Home Workouts
9. Calisthenics

Adaptive Training sessions (standing, seated and wheelchair setups) appear in
reports like any other session.

## Accounts

- **Coach signup:** choose **Coach** as the account type on the signup page
  (`POST /api/auth/signup-coach`). Athlete-only fields (sport, skill level,
  dominant hand, body measurements) are hidden for coaches.
- **Role:** coaches and athletes share the `athletes` table; `role` is
  `"coach"` or `"athlete"`. The role is always read from the database, never
  from the request.
- **Navigation:** after login a coach lands on the normal dashboard, which
  shows a **Coach Dashboard** link (`pages/admin.html`).

### Account field rules (server-enforced, `backend/app/validation.py`)

| Field | Rule |
| --- | --- |
| Username | 3–30 characters: letters, numbers, `_`, `.`, `-` |
| Password | 6–128 characters (signup and password reset) |
| Skill level | `beginner`, `intermediate` or `advanced` |
| Dominant hand | `right` or `left` |

These apply to athlete signup, coach signup and profile updates. There is no
endpoint for changing a username. Accounts created before these rules keep
working and can still log in.

## Connecting coaches and athletes

An athlete has at most one coach at a time (`athletes.coach_id`).

### Invite code (coach shares, athlete joins)

- The coach generates a code on the Coach Dashboard (**Copy** and **Generate
  New Code** buttons). The page shows when the code expires.
- The athlete enters it under **Profile → Coach** and is connected at once:
  sharing the code is the coach's consent.
- **Policy:**
  - Codes are 12 random URL-safe characters (72 bits, `secrets.token_urlsafe(9)`).
  - A code stops working **7 days** after it was made, or as soon as the coach
    generates a new one.
  - An athlete may enter **10 wrong codes per 15 minutes**; after that they
    get HTTP 429. This counter is per server process and resets on restart.
- Joining by code removes any pending request the athlete had.

### Request (athlete asks, coach decides)

- The athlete searches coaches by username on their Profile page and sends a
  request.
- The coach sees it under **Pending Connection Requests** and can **Accept** or
  **Reject**. The athlete can cancel it while it is pending.
- An athlete can have only one pending request. The API enforces this, and so
  does the database through a unique index on pending requests.

### Disconnecting

- The coach can **Disconnect** an athlete, or the athlete can **leave** their
  coach (Profile page).
- Access ends immediately: every coach endpoint checks
  `athlete.coach_id == coach.id` against the database on each request.

## Coach Dashboard (`pages/admin.html`)

- **Summary cards:** total athletes, sessions in the last 30 days, average
  performance and most active athlete.
- **Athlete cards:** username, email, sport, skill level, sessions in the
  last 30 days, all-time sessions and join date, with **View Detailed Report**
  and **Disconnect** buttons.
- **Top performers this month:**
  - the five athletes with the highest average performance score over the
    last 30 days
  - only completed, scored sessions count
  - ties are broken by username, so the order is stable
- **Invite code** and **Pending Connection Requests** sections, as described
  above.

### Athlete report (modal)

- **Profile:** skill level, primary sport, all-time sessions and performance
  rating.
- **Last 30 days:**
  - total and completed sessions, training time
  - average technique, reaction and balance scores
  - score range (lowest to highest)
- **Recent sessions:** the last 10 sessions, each with a **View** link to the
  read-only session page.
- **Coaching feedback:** automatic tips based on the 30-day averages.
- **Notes thread:** see Messaging below.
- **Download PDF:** the same report as a PDF.

Scores can be empty. A completed session has no score when the server could
not measure it: an unsupported exercise, low pose confidence, or a session
ended before scoring. Averages use measured sessions only, and empty values
show as "N/A".

### Session pages

The connected coach can open any of their athlete's sessions read-only
(`GET /api/sessions/{id}`) and download the session PDF. Only the athlete can
change or delete a session.

## Messaging (notes)

- Each athlete has one two-way thread with their coach.
- **Coach:** reads and writes the thread in the athlete report.
- **Athlete:** reads and replies on their dashboard. On a session page, notes
  can be tied to that session.
- **Limits:**
  - Messages are 1–5,000 characters.
  - Empty or whitespace-only messages are rejected (400).
  - Longer messages are rejected (422), never truncated.
  - The composer shows a live `n / 5000` counter.
- **Session tags:** a note may only reference one of that athlete's own
  sessions.
- **Retrieval:** `GET` returns the latest 200 messages by default
  (`?limit=`, maximum 500).
- **Access:** only the athlete and their current coach can read or write the
  thread.

## API

| Method | Path | Who |
| --- | --- | --- |
| POST | `/api/auth/signup-coach` | anyone |
| GET | `/api/coaches/search?q=` | athlete |
| POST | `/api/coaches/{coach_id}/request` | athlete |
| DELETE | `/api/coaches/requests/{id}` | athlete (own pending request) |
| GET | `/api/coaches/me/requests` | coach |
| POST | `/api/coaches/requests/{id}/accept` and `.../reject` | coach (own requests) |
| POST, GET | `/api/coaches/me/invite-code` | coach |
| POST | `/api/coaches/join/{code}` | athlete |
| GET | `/api/coaches/me/connection-status` | athlete |
| POST | `/api/coaches/me/leave` | athlete |
| DELETE | `/api/coaches/me/athletes/{athlete_id}` | coach |
| GET | `/api/analytics/coach/summary` | coach |
| GET | `/api/analytics/coach/athletes` | coach (includes session counts) |
| GET | `/api/analytics/coach/athlete/{id}/monthly-report` | that athlete's coach |
| GET | `/api/reports/coach/athlete/{id}/pdf` | that athlete's coach |
| GET | `/api/sessions/{id}`, `/api/reports/session/{id}/pdf` | owner, or owner's coach |
| GET, POST | `/api/notes/athlete/{athlete_id}` | the athlete, or their coach |

## Data model

| Table | Purpose |
| --- | --- |
| `athletes` | `role`, `coach_id` |
| `coach_connection_requests` | `athlete_id`, `coach_id`, `status` (pending / accepted / rejected), timestamps |
| `coach_invites` | `coach_id`, `code` (unique), `revoked`, `created_at` |
| `coach_notes` | `athlete_id` (thread), `author_id`, optional `session_id`, `message` |

At startup, `ensure_coach_indexes()` in `backend/app/database.py` creates
these indexes. It only adds indexes and never changes rows; to undo, `DROP
INDEX` the same names.

- `ix_coach_notes_athlete_id_created_at`
- `ix_coach_requests_coach_id_status`
- `ix_coach_requests_athlete_id_status`
- `ix_coach_invites_coach_id`
- `ux_coach_requests_one_pending_per_athlete`: a unique partial index on
  pending requests. It is skipped, with a warning in the log, if existing data
  already has duplicates.

## Safe rendering

- Every page that shows user-provided text uses `textContent` or
  `escapeHtml()` from `frontend/js/auth-utils.js`. That covers usernames,
  emails, skill levels, notes and session data.
- Notes threads are built with DOM nodes (`renderNotesThread`).
- No usernames are placed inside inline event handlers.
- PDF text is escaped before ReportLab parses it.

## Existing data

`backend/scripts/audit_account_fields.py` lists accounts whose username,
skill level or dominant hand break the rules above. It only reads by default.

- `--fix-profile-fields --backup file.csv` resets invalid skill levels and
  hands to their defaults, after saving the old values to the CSV.
- Usernames are never changed automatically, and accounts are never deleted.
