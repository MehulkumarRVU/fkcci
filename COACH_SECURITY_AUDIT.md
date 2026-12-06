# Coach Mode Security Audit

**Date:** 2026-12-06
**Scope:**
- Coach signup and login
- Coach–athlete connections (invite codes and requests)
- Coach dashboard and athlete reports
- Notes / messaging
- Session access
- PDF reports

The frontend and backend code were reviewed, then tested through the API and
in a real browser (Chrome) at 320, 390, 768 and 1366 px widths.

## Findings

| # | Severity | Finding | Status |
| --- | --- | --- | --- |
| 1 | Critical | Stored XSS: an athlete's username ran as HTML/JavaScript on the coach's dashboard | Fixed |
| 2 | High | Stored XSS through skill level, coach usernames (athlete coach search) and athlete-supplied session data | Fixed |
| 3 | High | Coach summary, athlete report and coach PDF crashed (HTTP 500) when a completed session had no score | Fixed |
| 4 | Medium | No server-side password length check on signup (any length accepted) | Fixed |
| 5 | Medium | ReportLab PDF text not escaped: markup in usernames could inject links or break PDF generation | Fixed |
| 6 | Medium | Notes had no length limit (200,000 characters accepted) | Fixed |
| 7 | Medium | Invite codes never expired, were 8 characters long, and had no limit on wrong guesses | Fixed |
| 8 | Low | A note could reference another athlete's session ID | Fixed |
| 9 | Low | An athlete could have a coach and a pending request at once (join by code after requesting) | Fixed |
| 10 | Low | The "one pending request" rule was enforced only in code, not in the database (race condition) | Fixed |
| 11 | Info | Coaches could not open their athletes' session pages (403) | Changed: read-only access for the connected coach |

### 1–2. Stored XSS

**Root cause:**
- **Input:** usernames and skill levels were plain `str` fields with no
  validation.
- **Output:** `admin.js`, `dashboard.js`, `profile.js` and
  `session-detail.js` placed these values into `innerHTML` template strings.
  `admin.js` also placed usernames inside inline `onclick="...('${username}')"`
  handlers, which is a JavaScript-string context.
- **Session data:** `session_data` (which the athlete's browser can supply when
  the server didn't score a session) was rendered the same way. This becomes
  reachable by a coach once coaches can view sessions.

**Impact:**
- Any athlete could run script in a coach's browser by sending them a
  connection request. Coaches are listed to every athlete through the search.
- From there the script could read the coach's tokens from `localStorage` and
  every connected athlete's data.

**Fix (both input and output):**
- **Server validation** (`backend/app/validation.py`):
  - usernames: 3–30 characters of `A-Z a-z 0-9 _ . -`
  - skill levels: `beginner`, `intermediate`, `advanced`
  - dominant hand: `right`, `left`
  - applied to athlete signup, coach signup and profile updates
- **Safe output:**
  - Every user value goes through `escapeHtml()` or `textContent`.
  - Notes threads are built from DOM nodes.
  - Inline handlers were replaced with `addEventListener` and numeric
    `data-*` IDs.
  - Alert helpers on five pages switched from `innerHTML` to `textContent`.
- **Old records:** output encoding protects any existing malicious usernames
  as well. `backend/scripts/audit_account_fields.py` reports such records.

### 3. Crash on unscored sessions

**Root cause:**
- Session completion can store `NULL` scores: unsupported exercise, low pose
  confidence, or a session ended before scoring.
- The coach analytics code summed the score fields directly, and its response
  model required numbers.

**Fix:**
- Averages, minimums and maximums use measured values only.
- The affected fields are now optional.
- The UI shows "N/A".

### 4. Passwords

**Fix:**
- 6–128 characters, enforced by the API for athlete signup, coach signup and
  password reset.
- There is no separate "change password" endpoint.
- PBKDF2-SHA256 hashing (100,000 iterations) is unchanged.
- Passwords are not logged.

### 5. PDF injection

**Fix:**
- Every value in a ReportLab `Paragraph` is XML-escaped.
- Table cells are drawn as plain text and need no escaping.
- Download filenames are reduced to safe characters.
- The session PDF now names the session's owner, not whoever downloaded it.

### 6, 8. Notes

**Fix:**
- `message` has a 5,000-character limit; longer messages get 422 and are never
  truncated.
- `session_id` must belong to the thread's athlete.
- `GET` returns the latest 200 messages (`?limit=` up to 500).

### 7, 9, 10. Connections

**Fix:**
- Invite codes are 72-bit (12 characters) and expire after 7 days.
- An athlete gets 10 wrong codes per 15 minutes, then 429. This is on top of
  the 180 requests/minute per-account rate limit.
- Joining by code deletes the athlete's pending request.
- A unique partial index allows one pending request per athlete, and the API
  returns 400 if two requests race.

### 11. Session access

Investigated: the 403 came from an owner-only check, with no coach
relationship considered.

**Change:**
- `load_viewable_session()` allows the owner and the owner's **current**
  coach, checked against the database on every request.
- Editing and deleting stay owner-only.

## Authorization model (verified)

- Identity always comes from the signed JWT; role and relationships are read
  from the database.
- Request bodies, query strings and headers can't change role or ownership.
- A coach can reach an athlete's data only while
  `athlete.coach_id == coach.id`. This covers:
  - monthly report and coach PDF
  - notes
  - session view and session PDF
- An athlete can reach only their own sessions, notes and PDFs.
- Disconnecting (by either side) revokes access on the very next request, with
  no caching.

## Residual risks and follow-ups

- **Invite-code guess limit is in memory:** it is per process and resets on
  restart. Production runs one process; if it scales out, move the counter to
  Redis.
- **Old malicious usernames:** they are neutralized on display but not
  renamed. Run `python backend/scripts/audit_account_fields.py` against
  production to list them.
- **Production data audit not run:** this audit had no access to the
  production database. Run the script above.
- **Usernames are case-sensitive and unique:** names like `Coach` and `coach`
  can both exist. Consider making them case-insensitive.
- **Tokens in `localStorage`:** any future XSS would expose them.
  - The output-encoding rules above are the main defence.
  - A Content-Security-Policy header on Vercel would add defence in depth. It
    isn't set yet because pages still use many inline `style` attributes. No
    inline event handlers remain.
- **Coach accounts can start training sessions:** this is unchanged and out of
  scope for this audit.
