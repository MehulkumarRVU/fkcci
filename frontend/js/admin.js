// Admin Dashboard JavaScript
const API_ORIGIN = window.POCKETCOACH_API_URL || (
    window.location.port === '3000' || window.location.port === '5500'
        ? `${window.location.protocol}//${window.location.hostname}:8080`
        : ''
);
const API_BASE_URL = `${API_ORIGIN}/api`;
let currentCoach = null;
let coachAthletes = [];

// Every value from the API that a user typed (usernames, emails, skill
// levels...) goes through esc() before it lands in a template string.
const esc = (value) => escapeHtml(value);
const pct = (value) => (value === null || value === undefined ? 'N/A' : `${Number(value).toFixed(1)}%`);

// Initialize on page load
document.addEventListener('DOMContentLoaded', () => {
    if (!getAuthToken()) {
        window.location.href = '../index.html';
        return;
    }

    const athlete = JSON.parse(localStorage.getItem('athlete') || '{}');
    if (athlete.role !== 'coach') {
        window.location.href = '../index.html';
        return;
    }

    currentCoach = athlete;
    loadCoachSummary();
    loadAthletes();
    loadInviteCode();
    loadPendingRequests();

    const logoutBtn = document.getElementById('logoutBtn');
    if (logoutBtn) {
        // Previously an inline onclick="logout()" called a function that
        // was never defined anywhere in the app - the button silently did
        // nothing. Wired to the same working pattern every other page uses.
        logoutBtn.addEventListener('click', (e) => {
            e.preventDefault();
            handleUnauthorized();
        });
    }
});

/**
 * Load coach summary statistics
 */
async function loadCoachSummary() {
    try {
        const response = await fetchWithAuth(`${API_BASE_URL}/analytics/coach/summary`);

        if (!response.ok) {
            if (response.status === 401) {
                return handleUnauthorized();
            }
            throw new Error(`HTTP ${response.status}`);
        }

        const data = await response.json();

        // Update summary cards
        document.getElementById('totalAthletes').textContent = data.total_athletes;
        document.getElementById('totalSessions').textContent = data.total_sessions_this_month;
        document.getElementById('avgPerformance').textContent = pct(data.avg_performance_across_athletes);
        document.getElementById('mostActive').textContent = data.most_active_athlete
            ? `${data.most_active_athlete.username} (${data.most_active_athlete.sessions})`
            : '-';

        // Display top performers
        displayTopPerformers(data.top_performers);
    } catch (error) {
        console.error('Error loading coach summary:', error);
        showAlert('Failed to load summary data', 'error');
    }
}

/**
 * Load (or note the absence of) this coach's active invite code.
 */
async function loadInviteCode() {
    try {
        const response = await fetchWithAuth(`${API_BASE_URL}/coaches/me/invite-code`);
        if (!response.ok) return;
        const data = await response.json();
        showInviteCode(data);
    } catch (error) {
        console.error('Error loading invite code:', error);
    }
}

function showInviteCode(data) {
    document.getElementById('inviteCodeValue').textContent = data ? data.code : 'No active code yet';
    const expiry = document.getElementById('inviteCodeExpiry');
    if (expiry) {
        expiry.textContent = data && data.expires_at
            ? `Expires ${formatDate(data.expires_at)}. Generating a new code stops the old one working.`
            : 'Codes expire after 7 days. Generate one to share with an athlete.';
    }
}

const regenerateInviteCodeBtn = document.getElementById('regenerateInviteCodeBtn');
if (regenerateInviteCodeBtn) {
    regenerateInviteCodeBtn.addEventListener('click', async () => {
        regenerateInviteCodeBtn.disabled = true;
        try {
            const response = await fetchWithAuth(`${API_BASE_URL}/coaches/me/invite-code`, { method: 'POST' });
            if (!response.ok) throw new Error(`HTTP ${response.status}`);
            const data = await response.json();
            showInviteCode(data);
            showAlert('New invite code generated. The old code no longer works.', 'success');
        } catch (error) {
            console.error('Error generating invite code:', error);
            showAlert('Failed to generate invite code', 'error');
        } finally {
            regenerateInviteCodeBtn.disabled = false;
        }
    });
}

const copyInviteCodeBtn = document.getElementById('copyInviteCodeBtn');
if (copyInviteCodeBtn) {
    copyInviteCodeBtn.addEventListener('click', async () => {
        const code = document.getElementById('inviteCodeValue').textContent;
        if (!code || code === '-' || code === 'No active code yet') return;
        try {
            await navigator.clipboard.writeText(code);
            showAlert('Invite code copied to clipboard', 'success');
        } catch (error) {
            console.error('Error copying invite code:', error);
        }
    });
}

/**
 * Load pending athlete connection requests awaiting this coach's decision.
 */
async function loadPendingRequests() {
    const container = document.getElementById('pendingRequestsContainer');
    try {
        const response = await fetchWithAuth(`${API_BASE_URL}/coaches/me/requests`);
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        const requests = await response.json();

        if (!requests || requests.length === 0) {
            container.innerHTML = `<div class="card"><p style="color: var(--text-secondary);">No pending requests.</p></div>`;
            return;
        }

        container.innerHTML = `<div class="card">${requests.map(r => `
            <div class="flex justify-between align-center" style="padding: 0.5rem 0; border-bottom: 1px solid var(--border-color);">
                <span class="request-name">${r.athlete ? esc(r.athlete.username) : `Athlete #${Number(r.athlete_id)}`}</span>
                <div class="flex gap-2">
                    <button type="button" class="btn btn-primary btn-small" data-accept="${Number(r.id)}">Accept</button>
                    <button type="button" class="btn btn-outline btn-small" data-reject="${Number(r.id)}">Reject</button>
                </div>
            </div>
        `).join('')}</div>`;

        container.querySelectorAll('button[data-accept]').forEach(btn => {
            btn.addEventListener('click', async () => {
                await respondToRequest(btn.dataset.accept, 'accept');
            });
        });
        container.querySelectorAll('button[data-reject]').forEach(btn => {
            btn.addEventListener('click', async () => {
                await respondToRequest(btn.dataset.reject, 'reject');
            });
        });
    } catch (error) {
        console.error('Error loading pending requests:', error);
        container.innerHTML = `<div class="card"><p style="color: var(--danger-color);">Failed to load pending requests.</p></div>`;
    }
}

async function respondToRequest(requestId, action) {
    try {
        const response = await fetchWithAuth(`${API_BASE_URL}/coaches/requests/${requestId}/${action}`, { method: 'POST' });
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        showAlert(action === 'accept' ? 'Athlete connected!' : 'Request rejected.', 'success');
        await loadPendingRequests();
        await loadAthletes();
        await loadCoachSummary();
    } catch (error) {
        console.error(`Error responding to request:`, error);
        showAlert('Failed to respond to request', 'error');
    }
}

/**
 * Load all athletes coached by current coach
 */
async function loadAthletes() {
    try {
        const response = await fetchWithAuth(`${API_BASE_URL}/analytics/coach/athletes`);

        if (!response.ok) {
            if (response.status === 401) {
                return handleUnauthorized();
            }
            throw new Error(`HTTP ${response.status}`);
        }

        coachAthletes = await response.json();
        displayAthletes(coachAthletes);
    } catch (error) {
        console.error('Error loading athletes:', error);
        const container = document.getElementById('athletesContainer');
        container.innerHTML = `
            <div class="error-message">
                <strong>Error:</strong> Failed to load athletes. Please refresh the page.
            </div>
        `;
    }
}

/**
 * Display athletes in grid
 */
function displayAthletes(athletes) {
    const container = document.getElementById('athletesContainer');

    if (!athletes || athletes.length === 0) {
        container.innerHTML = `
            <div class="empty-state">
                <p>📊 No athletes assigned to you yet.</p>
                <p style="font-size: 13px; margin-top: 10px;">Athletes will appear here once they're assigned to your account.</p>
            </div>
        `;
        return;
    }

    container.innerHTML = athletes.map(athlete => `
        <div class="athlete-card">
            <div class="athlete-header">
                <h3>${esc(athlete.username)}</h3>
                <div class="info">
                    <span class="badge badge-${esc(athlete.sport_type)}">${esc(athlete.sport_type)}</span>
                    <span style="margin-left: 8px;">Level: ${esc(athlete.skill_level)}</span>
                </div>
            </div>
            <div class="athlete-body">
                <div class="athlete-stat">
                    <label>Email:</label>
                    <value>${esc(athlete.email)}</value>
                </div>
                <div class="athlete-stat">
                    <label>Sessions (30 days):</label>
                    <value>${Number(athlete.this_month_sessions || 0)}</value>
                </div>
                <div class="athlete-stat">
                    <label>All-time sessions:</label>
                    <value>${Number(athlete.total_sessions || 0)}</value>
                </div>
                <div class="athlete-stat">
                    <label>Sports:</label>
                    <value>${esc((athlete.linked_sports || []).join(', '))}</value>
                </div>
                <div class="athlete-stat">
                    <label>Joined:</label>
                    <value>${esc(formatDate(athlete.created_at))}</value>
                </div>
            </div>
            <div class="athlete-footer flex gap-2">
                <button type="button" class="btn-view-details" data-view-athlete="${Number(athlete.id)}">
                    View Detailed Report
                </button>
                <button type="button" class="btn btn-outline btn-small" data-disconnect-athlete="${Number(athlete.id)}">
                    Disconnect
                </button>
            </div>
        </div>
    `).join('');

    // Listeners instead of inline onclick, so no username is ever placed
    // inside a JavaScript string in the markup.
    container.querySelectorAll('[data-view-athlete]').forEach(btn => {
        btn.addEventListener('click', () => viewAthleteDetails(Number(btn.dataset.viewAthlete)));
    });
    container.querySelectorAll('[data-disconnect-athlete]').forEach(btn => {
        const athlete = athletes.find(a => a.id === Number(btn.dataset.disconnectAthlete));
        btn.addEventListener('click', () => disconnectAthlete(athlete.id, athlete.username));
    });
}

/**
 * Display top performers
 */
function displayTopPerformers(topPerformers) {
    const container = document.getElementById('topPerformersContainer');

    if (!topPerformers || topPerformers.length === 0) {
        container.innerHTML = `
            <div class="empty-state">
                <p>📈 No performance data yet.</p>
            </div>
        `;
        return;
    }

    container.innerHTML = `
        <div class="top-performers">
            ${topPerformers.map((performer, index) => `
                <div class="performer-item">
                    <span class="performer-name">
                        ${index + 1}. ${esc(performer.username)}
                    </span>
                    <span class="performer-score">${pct(performer.avg_performance)}</span>
                </div>
            `).join('')}
        </div>
    `;
}

/**
 * Disconnect an athlete from this coach (wired up in displayAthletes).
 */
async function disconnectAthlete(athleteId, username) {
    if (!confirm(`Disconnect ${username} from your athletes?`)) return;
    try {
        const response = await fetchWithAuth(`${API_BASE_URL}/coaches/me/athletes/${athleteId}`, { method: 'DELETE' });
        if (!response.ok && response.status !== 204) throw new Error(`HTTP ${response.status}`);
        showAlert(`${username} disconnected.`, 'success');
        await loadAthletes();
        await loadCoachSummary();
    } catch (error) {
        console.error('Error disconnecting athlete:', error);
        showAlert('Failed to disconnect athlete', 'error');
    }
}

/**
 * View detailed report for an athlete
 */
async function viewAthleteDetails(athleteId) {
    const modal = document.getElementById('detailModal');
    modal.classList.add('show');
    document.getElementById('modalAthleteTitle').textContent = 'Loading report...';
    document.getElementById('modalBody').innerHTML = '<div class="loading"><div class="spinner"></div></div>';

    try {
        const response = await fetchWithAuth(`${API_BASE_URL}/analytics/coach/athlete/${athleteId}/monthly-report`);

        if (!response.ok) {
            if (response.status === 401) {
                return handleUnauthorized();
            }
            throw new Error(`HTTP ${response.status}`);
        }

        const data = await response.json();
        document.getElementById('modalAthleteTitle').textContent = `${data.athlete_username} - Monthly Report`;
        displayAthleteDetails(data);
    } catch (error) {
        console.error('Error loading athlete details:', error);
        document.getElementById('modalBody').innerHTML = `
            <div class="error-message">
                <strong>Error:</strong> Failed to load athlete details. Please try again.
            </div>
        `;
    }
}

/**
 * Display detailed athlete report in modal
 */
function displayAthleteDetails(report) {
    const stats = report.monthly_stats;
    const range = stats.highest_performance === null || stats.highest_performance === undefined
        ? 'N/A'
        : `${pct(stats.lowest_performance)} – ${pct(stats.highest_performance)}`;

    const html = `
        <!-- Profile Section -->
        <div class="detail-section">
            <div class="flex justify-between align-center detail-section-header">
                <h3 style="margin: 0; border: none; padding: 0;">👤 Athlete Profile</h3>
                <button type="button" id="downloadCoachPdfBtn" class="btn btn-outline btn-small">📄 Download PDF</button>
            </div>
            <div class="stats-grid" style="margin-top: 15px;">
                <div class="stat-box">
                    <label>Skill Level</label>
                    <value>${esc(report.skill_level)}</value>
                </div>
                <div class="stat-box">
                    <label>Primary Sport</label>
                    <value>${esc(report.sport_type)}</value>
                </div>
                <div class="stat-box">
                    <label>All-Time Sessions</label>
                    <value>${Number(report.total_sessions)}</value>
                </div>
                <div class="stat-box">
                    <label>Performance Rating</label>
                    <value>${pct(report.performance_rating)}</value>
                </div>
            </div>
        </div>

        <!-- Monthly Performance Section -->
        <div class="detail-section">
            <h3>📊 This Month's Performance (Past 30 Days)</h3>
            <div class="stats-grid">
                <div class="stat-box">
                    <label>Total Sessions</label>
                    <value>${Number(stats.total_sessions)}</value>
                </div>
                <div class="stat-box">
                    <label>Completed Sessions</label>
                    <value>${Number(stats.completed_sessions)}</value>
                </div>
                <div class="stat-box">
                    <label>Avg Performance</label>
                    <value>${pct(stats.avg_performance_score)}</value>
                </div>
                <div class="stat-box">
                    <label>Training Time</label>
                    <value>${formatMinutes(stats.total_training_minutes)}</value>
                </div>
            </div>

            <div class="stats-grid">
                <div class="stat-box">
                    <label>Technique Accuracy</label>
                    <value>${pct(stats.avg_technique_accuracy)}</value>
                </div>
                <div class="stat-box">
                    <label>Reaction Score</label>
                    <value>${pct(stats.avg_reaction_score)}</value>
                </div>
                <div class="stat-box">
                    <label>Balance Score</label>
                    <value>${pct(stats.avg_balance_score)}</value>
                </div>
                <div class="stat-box">
                    <label>Score Range</label>
                    <value>${range}</value>
                </div>
            </div>
        </div>

        <!-- Recent Sessions Section -->
        <div class="detail-section">
            <h3>📋 Recent Sessions</h3>
            ${report.recent_sessions.length > 0 ? `
                <div class="table-scroll">
                <table class="sessions-table">
                    <thead>
                        <tr>
                            <th>Date</th>
                            <th>Sport</th>
                            <th>Type</th>
                            <th>Duration</th>
                            <th>Performance</th>
                            <th>Status</th>
                            <th><span class="sr-only">Open</span></th>
                        </tr>
                    </thead>
                    <tbody>
                        ${report.recent_sessions.map(session => `
                            <tr>
                                <td>${esc(formatDate(session.start_time))}</td>
                                <td><span class="badge badge-${esc(session.sport_type)}">${esc(session.sport_type)}</span></td>
                                <td>${esc(session.session_type)}</td>
                                <td>${Number(session.duration_minutes || 0)}m</td>
                                <td>
                                    <strong style="color: ${getScoreColor(session.performance_score)};">
                                        ${pct(session.performance_score)}
                                    </strong>
                                </td>
                                <td>
                                    <span class="badge ${session.is_completed ? 'badge-completed' : 'badge-in-progress'}">
                                        ${session.is_completed ? 'Completed' : 'In Progress'}
                                    </span>
                                </td>
                                <td><a href="session-detail.html?id=${Number(session.id)}" class="btn btn-outline btn-small">View</a></td>
                            </tr>
                        `).join('')}
                    </tbody>
                </table>
                </div>
            ` : `
                <div class="empty-state">
                    <p>No sessions in the last 30 days.</p>
                </div>
            `}
        </div>

        <!-- Feedback Section -->
        <div class="detail-section">
            <h3>💡 Coaching Feedback</h3>
            <div class="coaching-feedback">
                ${generateCoachingFeedback(stats)}
            </div>
        </div>

        <!-- Coach Notes Section -->
        <div class="detail-section">
            <h3>📝 Coach Notes</h3>
            <div id="notesThread" class="notes-thread">
                <p style="color: var(--text-secondary);">Loading notes...</p>
            </div>
            <div class="notes-composer">
                <label for="noteComposerInput" class="sr-only">Note for this athlete</label>
                <textarea id="noteComposerInput" class="form-textarea" maxlength="${NOTE_MAX_LENGTH}" placeholder="Leave a note for this athlete..."></textarea>
                <button type="button" id="noteComposerSendBtn" class="btn btn-primary">Send</button>
            </div>
        </div>
    `;

    document.getElementById('modalBody').innerHTML = html;
    document.getElementById('downloadCoachPdfBtn').addEventListener('click', (e) => {
        downloadCoachReportPdf(report.athlete_id, report.athlete_username, e.currentTarget);
    });
    loadNotesForModal(report.athlete_id);
}

function formatMinutes(minutes) {
    const total = Number(minutes || 0);
    if (total < 60) return `${total} min`;
    const hours = Math.floor(total / 60);
    const rest = total % 60;
    return rest ? `${hours}h ${rest}m` : `${hours}h`;
}

/**
 * Load and render the coach<->athlete notes thread inside the currently
 * open detail modal, and wire the composer's send button.
 */
async function loadNotesForModal(athleteId) {
    const threadEl = document.getElementById('notesThread');
    const sendBtn = document.getElementById('noteComposerSendBtn');
    const input = document.getElementById('noteComposerInput');
    if (!threadEl) return;
    const updateCounter = attachNoteCounter(input);

    async function refresh() {
        try {
            const response = await fetchWithAuth(`${API_BASE_URL}/notes/athlete/${athleteId}`);
            if (!response.ok) throw new Error(`HTTP ${response.status}`);
            const notes = await response.json();
            renderNotesThread(threadEl, notes, {
                emptyText: 'No notes yet - start the conversation below.',
                athleteLabel: 'Athlete',
            });
        } catch (error) {
            console.error('Error loading notes:', error);
            threadEl.textContent = 'Failed to load notes.';
        }
    }

    if (sendBtn) {
        sendBtn.onclick = async () => {
            const message = input.value.trim();
            if (!message) {
                showAlert('Write a message before sending.', 'error');
                return;
            }
            sendBtn.disabled = true;
            try {
                const error = await postNote(`${API_BASE_URL}/notes/athlete/${athleteId}`, { message });
                if (error) {
                    showAlert(error, 'error');
                    return;
                }
                input.value = '';
                if (updateCounter) updateCounter();
                await refresh();
            } catch (error) {
                console.error('Error posting note:', error);
                showAlert('Failed to send note', 'error');
            } finally {
                sendBtn.disabled = false;
            }
        };
    }

    await refresh();
}

/**
 * Generate coaching feedback based on stats
 */
function generateCoachingFeedback(stats) {
    const feedback = [];
    const perf = stats.avg_performance_score;
    const tech = stats.avg_technique_accuracy;
    const balance = stats.avg_balance_score;

    if (perf === null || perf === undefined) {
        feedback.push('ℹ️ No scored sessions in the last 30 days yet.');
    } else if (perf >= 85) {
        feedback.push('✅ Excellent performance! This athlete is one of your top performers.');
    } else if (perf >= 70) {
        feedback.push('👍 Good performance. Maintain the current training regime.');
    } else if (perf >= 50) {
        feedback.push('⚠️ Average performance. Consider increasing training frequency or intensity.');
    } else {
        feedback.push('❌ Below average performance. Recommend one-on-one coaching sessions.');
    }

    if (tech !== null && tech !== undefined) {
        if (tech >= 80) {
            feedback.push('✅ Technique accuracy is excellent!');
        } else if (tech < 60) {
            feedback.push('⚠️ Technique accuracy needs improvement. Focus on form drills.');
        }
    }

    if (stats.total_sessions >= 8) {
        feedback.push('✅ Great commitment with ' + Number(stats.total_sessions) + ' training sessions.');
    } else if (stats.total_sessions < 4) {
        feedback.push('⚠️ Low training frequency. Encourage more regular practice.');
    }

    if (balance !== null && balance !== undefined) {
        if (balance >= 80) {
            feedback.push('✅ Balance and posture are excellent!');
        } else if (balance < 60) {
            feedback.push('⚠️ Balance score is below target. Include stability exercises in training.');
        }
    }

    // Fixed strings only (no user data), escaped anyway.
    return feedback.map(f => `<div class="coaching-feedback-item">${esc(f)}</div>`).join('');
}

/**
 * Close detail modal
 */
const modalCloseBtn = document.getElementById('modalCloseBtn');
if (modalCloseBtn) modalCloseBtn.addEventListener('click', () => closeModal());

function closeModal() {
    document.getElementById('detailModal').classList.remove('show');
}

/**
 * Get color based on score
 */
function getScoreColor(score) {
    if (score === null || score === undefined) return 'var(--text-secondary)';
    if (score >= 80) return '#28a745';
    if (score >= 60) return '#ffc107';
    return '#dc3545';
}

/**
 * Format date
 */
function formatDate(dateString) {
    const date = new Date(dateString);
    return date.toLocaleDateString('en-US', {
        month: 'short',
        day: 'numeric',
        year: 'numeric'
    });
}

/**
 * Show alert message
 */
function showAlert(message, type = 'info') {
    const alertClass = type === 'error' ? 'error-message' : 'success-message';
    const alert = document.createElement('div');
    alert.className = alertClass;
    alert.textContent = message;
    
    const container = document.querySelector('.container');
    container.insertBefore(alert, container.firstChild);
    
    setTimeout(() => alert.remove(), 5000);
}

// Close modal when clicking outside
document.addEventListener('click', (e) => {
    const modal = document.getElementById('detailModal');
    if (e.target === modal) {
        closeModal();
    }
});
document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') closeModal();
});

/**
 * Download a coach's PDF report for one athlete.
 */
async function downloadCoachReportPdf(athleteId, username, button) {
    const originalText = button ? button.textContent : '';
    if (button) {
        button.disabled = true;
        button.textContent = 'Generating...';
    }
    try {
        // The filename is only used locally; keep it to safe characters.
        const safeName = String(username).replace(/[^A-Za-z0-9_.-]/g, '_');
        await downloadFile(`${API_BASE_URL}/reports/coach/athlete/${athleteId}/pdf`, `${safeName}_coach_report.pdf`);
    } catch (error) {
        console.error('Error downloading coach report:', error);
        showAlert('Failed to download report', 'error');
    } finally {
        if (button) {
            button.disabled = false;
            button.textContent = originalText;
        }
    }
}
