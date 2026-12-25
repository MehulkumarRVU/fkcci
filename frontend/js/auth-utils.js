// PocketCoach AI - Shared authentication utilities
const AUTH_API_URL = window.POCKETCOACH_API_URL || (
    window.location.port === '3000' || window.location.port === '5500'
        ? `${window.location.protocol}//${window.location.hostname}:8080`
        : ''
);

function getAuthToken() {
    return localStorage.getItem('token');
}

function getRefreshToken() {
    return localStorage.getItem('refresh_token');
}

function clearAuthStorage() {
    localStorage.removeItem('token');
    localStorage.removeItem('athlete');
    localStorage.removeItem('refresh_token');
}

let logoutInProgress = false;

async function logout() {
    if (logoutInProgress) return;
    logoutInProgress = true;

    const refreshToken = getRefreshToken();
    let revocationFailed = false;
    if (refreshToken) {
        try {
            const response = await fetch(`${AUTH_API_URL}/api/auth/logout`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ refresh_token: refreshToken })
            });
            if (!response.ok) {
                throw new Error(`Logout token revocation failed (${response.status})`);
            }
        } catch (error) {
            console.error('Could not revoke the server refresh token:', error);
            revocationFailed = true;
        }
    }

    clearAuthStorage();
    if (revocationFailed) {
        window.alert('The server could not revoke this session. Its refresh token may remain valid until it expires.');
    }
    window.location.href = 'login.html';
}

function handleUnauthorized() {
    clearAuthStorage();
    window.location.href = 'login.html';
}

let refreshTokenRequest = null;

async function refreshAccessToken() {
    if (refreshTokenRequest) {
        return refreshTokenRequest;
    }

    const refreshToken = getRefreshToken();
    if (!refreshToken) return false;

    refreshTokenRequest = (async () => {
        try {
            const response = await fetch(`${AUTH_API_URL}/api/auth/token/refresh`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ refresh_token: refreshToken })
            });

            if (!response.ok) return false;

            const data = await response.json();
            localStorage.setItem('token', data.access_token);
            if (data.refresh_token) {
                localStorage.setItem('refresh_token', data.refresh_token);
            }
            return true;
        } catch (err) {
            console.error('Error refreshing access token:', err);
            return false;
        }
    })().finally(() => {
        refreshTokenRequest = null;
    });
    return refreshTokenRequest;
}

async function fetchWithAuth(url, options = {}) {
    const headers = new Headers(options.headers || {});
    const token = getAuthToken();
    if (token) {
        headers.set('Authorization', `Bearer ${token}`);
    }

    if (options.body && !(options.body instanceof FormData) && !headers.has('Content-Type')) {
        headers.set('Content-Type', 'application/json');
    }

    const response = await fetch(url, { ...options, headers });
    // Only 401 means "your credentials are invalid/expired" - 403 means
    // "you're authenticated but not authorized for this specific resource"
    // (wrong role, don't own it, etc.), a legitimate business-logic
    // rejection that should flow back to the caller as a normal error, not
    // force-log-out a perfectly valid session.
    if (response.status === 401) {
        if (await refreshAccessToken()) {
            const retryHeaders = new Headers(options.headers || {});
            retryHeaders.set('Authorization', `Bearer ${getAuthToken()}`);
            if (options.body && !(options.body instanceof FormData) && !retryHeaders.has('Content-Type')) {
                retryHeaders.set('Content-Type', 'application/json');
            }
            return fetch(url, { ...options, headers: retryHeaders });
        }
        handleUnauthorized();
    }
    return response;
}

function requireAuth() {
    if (!getAuthToken()) {
        handleUnauthorized();
        return false;
    }
    return true;
}

// Downloads a protected (auth-required) file, e.g. a PDF report. A plain
// <a href> can't carry the Authorization header these endpoints need, so
// this fetches the response as a Blob and triggers the download via a
// temporary object URL instead.
async function downloadFile(url, filename) {
    const response = await fetchWithAuth(url);
    if (!response.ok) {
        throw new Error(`Download failed (${response.status})`);
    }
    const blob = await response.blob();
    const objectUrl = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = objectUrl;
    link.download = filename;
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
    URL.revokeObjectURL(objectUrl);
}

// Auto-wires every .password-toggle-btn on the page (login, signup, and
// reset-password forms) to show/hide its paired password field - one
// generic listener instead of per-page duplication.
document.addEventListener('DOMContentLoaded', () => {
    document.querySelectorAll('.password-toggle-btn').forEach((btn) => {
        btn.addEventListener('click', () => {
            const input = document.getElementById(btn.dataset.toggleFor);
            if (!input) return;
            const showing = input.type === 'text';
            input.type = showing ? 'password' : 'text';
            btn.textContent = showing ? 'Show' : 'Hide';
            btn.setAttribute('aria-label', showing ? 'Show password' : 'Hide password');
        });
    });
});

document.addEventListener('click', (event) => {
    if (!(event.target instanceof Element)) return;
    const logoutButton = event.target.closest('#logoutBtn');
    if (!logoutButton) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    void logout();
}, true);

// ---- Safe rendering helpers -------------------------------------------
// Anything that came from a user (usernames, emails, skill levels, notes,
// session data) must reach the page as text, never as HTML. Prefer
// textContent; when a template string is unavoidable, pass every value
// through escapeHtml().
function escapeHtml(value) {
    return String(value === null || value === undefined ? '' : value)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

// Readable message from a FastAPI error body: a string detail, or the first
// entry of a 422 validation list (without pydantic's "Value error, " prefix).
function apiErrorMessage(body, fallback = 'Something went wrong') {
    const detail = body && body.detail;
    if (typeof detail === 'string') return detail;
    if (Array.isArray(detail) && detail.length > 0) {
        const first = detail[0];
        const msg = first && typeof first.msg === 'string' ? first.msg : '';
        const field = first && Array.isArray(first.loc) ? first.loc[first.loc.length - 1] : '';
        if (/at most \d+ characters/.test(msg) && field === 'message') {
            return `Message is too long (max ${NOTE_MAX_LENGTH} characters)`;
        }
        if (msg) return msg.replace(/^Value error, /, '');
    }
    return fallback;
}

const NOTE_MAX_LENGTH = 5000;

// Renders a coach<->athlete notes thread with DOM nodes and textContent only.
// selfLabel is how the viewer's own non-coach messages are labelled.
function renderNotesThread(threadEl, notes, { emptyText = 'No notes yet.', athleteLabel = 'Athlete' } = {}) {
    threadEl.replaceChildren();
    if (!notes || notes.length === 0) {
        const empty = document.createElement('p');
        empty.style.color = 'var(--text-secondary)';
        empty.textContent = emptyText;
        threadEl.appendChild(empty);
        return;
    }
    for (const note of notes) {
        const bubble = document.createElement('div');
        bubble.className = `note-bubble ${note.is_coach ? 'from-coach' : 'from-athlete'}`;
        const meta = document.createElement('div');
        meta.className = 'note-meta';
        meta.textContent = `${note.author_username} (${note.is_coach ? 'Coach' : athleteLabel}) - ${new Date(note.created_at).toLocaleString()}`;
        const message = document.createElement('div');
        message.className = 'note-message';
        message.textContent = note.message;
        bubble.append(meta, message);
        threadEl.appendChild(bubble);
    }
    threadEl.scrollTop = threadEl.scrollHeight;
}

// Caps a note textarea at NOTE_MAX_LENGTH and shows a live "n / 5000" counter
// under it. The server enforces the same limit and rejects (never truncates)
// longer messages.
function attachNoteCounter(textarea) {
    if (!textarea || textarea.dataset.counterAttached) return;
    textarea.dataset.counterAttached = '1';
    textarea.maxLength = NOTE_MAX_LENGTH;
    const counter = document.createElement('div');
    counter.className = 'note-char-counter';
    counter.setAttribute('aria-live', 'polite');
    const update = () => {
        const used = textarea.value.length;
        counter.textContent = `${used} / ${NOTE_MAX_LENGTH}`;
        counter.classList.toggle('near-limit', used > NOTE_MAX_LENGTH * 0.9);
    };
    textarea.addEventListener('input', update);
    const composer = textarea.closest('.notes-composer');
    (composer || textarea).insertAdjacentElement('afterend', counter);
    update();
    return update;
}

// A small error line under a note composer (created once, reused).
function noteErrorElement(textarea) {
    const composer = textarea.closest('.notes-composer') || textarea;
    let el = composer.parentElement.querySelector('.note-error');
    if (!el) {
        el = document.createElement('p');
        el.className = 'note-error';
        el.setAttribute('role', 'alert');
        composer.insertAdjacentElement('afterend', el);
    }
    return el;
}

// Posts a note and returns null on success or a readable error message.
async function postNote(url, payload) {
    const response = await fetchWithAuth(url, { method: 'POST', body: JSON.stringify(payload) });
    if (response.ok) return null;
    let body = null;
    try { body = await response.json(); } catch (_) { /* non-JSON error */ }
    return apiErrorMessage(body, `Couldn't send the note (error ${response.status}).`);
}

window.escapeHtml = escapeHtml;
window.apiErrorMessage = apiErrorMessage;
window.renderNotesThread = renderNotesThread;
window.attachNoteCounter = attachNoteCounter;
window.postNote = postNote;
window.noteErrorElement = noteErrorElement;
window.NOTE_MAX_LENGTH = NOTE_MAX_LENGTH;
window.getAuthToken = getAuthToken;
window.refreshAccessToken = refreshAccessToken;
window.fetchWithAuth = fetchWithAuth;
window.handleUnauthorized = handleUnauthorized;
window.logout = logout;
window.requireAuth = requireAuth;
window.downloadFile = downloadFile;
