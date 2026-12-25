// Run: node --test frontend/tests/*.test.js
// Page scripts run against a minimal stand-in for the browser's document.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const JS = path.join(__dirname, '..', 'js');
const flush = async () => { for (let i = 0; i < 20; i++) await new Promise(setImmediate); };

function element() {
    const classes = new Set();
    const listeners = {};
    const drawn = [];
    const ctx = new Proxy({ drawn }, {
        get: (t, k) => k in t ? t[k] : (...args) => { if (k === 'arc') drawn.push(args); },
        set: (t, k, v) => { t[k] = v; return true; },
    });
    return {
        value: '', textContent: '', innerHTML: '', className: '', style: {}, dataset: {}, options: [], width: 300, height: 100,
        listeners,
        classList: {
            add: (c) => classes.add(c),
            remove: (c) => classes.delete(c),
            contains: (c) => classes.has(c),
            toggle: (c, on = !classes.has(c)) => { if (on) classes.add(c); else classes.delete(c); },
        },
        addEventListener(type, fn) { (listeners[type] ||= []).push(fn); },
        async fire(type) {
            const event = { preventDefault() {}, target: this };
            if (this[`on${type}`]) await this[`on${type}`](event);
            for (const fn of listeners[type] || []) await fn(event);
        },
        getContext: () => ctx,
        querySelectorAll: () => [], querySelector: () => null, contains: () => false,
        replaceChildren() {}, add() {}, appendChild() {}, clearRect() {},
    };
}

function page(files, globals = {}) {
    const elements = {};
    const logs = [];
    const log = (...args) => logs.push(args.map((a) => typeof a === 'string' ? a : JSON.stringify(a)).join(' '));
    const store = () => {
        const data = {};
        return { getItem: (k) => data[k] ?? null, setItem: (k, v) => { data[k] = String(v); }, removeItem: (k) => { delete data[k]; } };
    };
    const window = { location: { port: '', href: '', search: '' }, addEventListener() {}, matchMedia: () => ({ matches: false }) };
    const context = vm.createContext({
        window, URLSearchParams, setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {},
        console: { log, warn: log, error: log, info: log, debug: log },
        document: {
            getElementById: (id) => (elements[id] ||= element()),
            querySelectorAll: () => [], querySelector: () => null, addEventListener() {}, createElement: element,
        },
        localStorage: store(), sessionStorage: store(), Option: class {}, alert() {},
        navigator: {}, performance, requestAnimationFrame: () => 0,
        confirm: () => true, requireAuth: () => true, handleUnauthorized() {}, escapeHtml: String, apiErrorMessage: (_, d) => d,
        ...globals,
    });
    for (const file of files) vm.runInContext(fs.readFileSync(path.join(JS, file), 'utf8'), context, { filename: file });
    return { el: context.document.getElementById, logs, run: (code) => vm.runInContext(code, context) };
}

const reply = (body, ok = true) => ({ ok, status: ok ? 200 : 400, json: async () => body, text: async () => JSON.stringify(body) });

test('signing in or up never writes the password, tokens or personal details to the console', async () => {
    const p = page(['auth.js'], {
        fetch: async () => reply({ access_token: 'ACCESS-TOKEN', refresh_token: 'REFRESH-TOKEN' }),
    });
    p.el('loginUsername').value = 'some-user';
    p.el('loginPassword').value = 'my-password';
    await p.el('loginFormElement').fire('submit');
    p.el('accountType').value = 'coach';
    p.el('signupEmail').value = 'person@example.com';
    p.el('signupPassword').value = 'my-password';
    await p.el('signupFormElement').fire('submit');
    await flush();
    assert.doesNotMatch(p.logs.join('\n'), /my-password|ACCESS-TOKEN|REFRESH-TOKEN|person@example\.com/);
});

function profilePage(twin, stats) {
    const athlete = {
        username: 'u', email: 'e', linked_sports: ['boxing'], sport_type: 'boxing', skill_level: 'beginner',
        dominant_hand: 'right', membership_tier: 'free', created_at: '2026-12-01T00:00:00', performance_rating: 70, role: 'coach',
    };
    const p = page(['profile.js'], {
        fetchWithAuth: async (url) => {
            if (url.endsWith('/auth/me')) return reply(athlete);
            if (url.endsWith('/profile-twin')) return reply(twin);
            if (url.endsWith('/stats/summary')) return reply(stats);
            return reply({}, false);
        },
        fetch: async () => reply({ exercises: {} }),
    });
    return p;
}

const point = (score) => ({ score, date: '2026-12-01T00:00:00' });

test('profile shows N/A, not 0 or an error, for sessions without a score', async () => {
    const p = profilePage({
        total_sessions: 3, trend_direction: 'improving', recurring_tendencies: [],
        score_trend: [point(60), point(null), point(80)],
        per_sport: { boxing: { session_count: 1, avg_score: null, trend_direction: 'insufficient_data' } },
    }, { total_sessions: 3, average_performance: null });
    await flush();
    assert.equal(p.el('statAvgPerformance').textContent, 'N/A');
    assert.match(p.el('twinPerSport').innerHTML, /N\/A avg \(1 sessions/);
    assert.equal(p.el('twinTrendCanvas').getContext().drawn.length, 2, 'only measured scores are plotted');
});

test('the connected-sports menu still opens after the profile was reloaded', async () => {
    const p = profilePage({ total_sessions: 0, score_trend: [] }, { total_sessions: 0, average_performance: 0 });
    await flush();
    await p.run('loadProfile()');
    await flush();
    await p.el('linkedSportsToggle').fire('click');
    assert.equal(p.el('profileLinkedSportsDropdown').classList.contains('open'), true);
});

test('live scores that were not measured show N/A instead of 0', () => {
    const p = page(['session-live.js']);
    p.run('for (let i = 0; i < 2; i++) recordLiveScoreSample(80, undefined, undefined, undefined)');
    assert.equal(p.el('liveScore').textContent, 80);
    assert.equal(p.el('liveTechnique').textContent, 'N/A');
    assert.equal(p.el('liveReaction').textContent, 'N/A');
    assert.equal(p.el('liveBalance').textContent, 'N/A');
});

function cameraPage(globals = {}, { metadata = true } = {}) {
    const waiting = [];
    const streams = [];
    const p = page(['pose-detection.js'], {
        Pose: class { setOptions() {} onResults() {} },
        navigator: {
            userAgent: '',
            mediaDevices: {
                getUserMedia: () => new Promise((resolve) => waiting.push(() => {
                    const track = { live: true, stop() { this.live = false; } };
                    streams.push(track);
                    resolve({ getTracks: () => [track] });
                })),
            },
        },
        ...globals,
    });
    const video = Object.assign(element(), { play: async () => {}, setAttribute() {}, videoWidth: 640, videoHeight: 480, srcObject: null });
    Object.defineProperty(video, 'onloadedmetadata', { set: (fn) => { if (fn && metadata) setImmediate(fn); } });
    const detector = p.run('new PoseDetector()');
    const grant = async () => { waiting.splice(0).forEach((f) => f()); await flush(); };
    return { detector, video, grant, live: () => streams.filter((s) => s.live).length };
}

test('starting the camera twice opens it once, and stopping turns it off', async () => {
    const c = cameraPage();
    await c.detector.initialize(c.video, element());
    const both = [c.detector.startCamera(), c.detector.startCamera()];
    await c.grant();
    assert.deepEqual(await Promise.all(both), [true, true]);
    assert.equal(c.live(), 1);
    assert.equal(await c.detector.startCamera(), true, 'already running is not a failure');
    c.detector.stopCamera();
    assert.equal(c.live(), 0);
});

test('stopping while the camera is still starting leaves it off', async () => {
    const c = cameraPage();
    await c.detector.initialize(c.video, element());
    const starting = c.detector.startCamera();
    c.detector.stopCamera();
    await c.grant();
    assert.equal(await starting, false);
    assert.equal(c.live(), 0);
    assert.equal(c.detector.isRunning, false);

    const again = c.detector.startCamera();
    await c.grant();
    assert.equal(await again, true);
    assert.equal(c.live(), 1);
});

test('a double click on Start in the demo opens one camera', async () => {
    let opened = 0;
    const p = page(['demo.js'], {
        SportsAnalyzer: class {},
        PoseDetector: class {
            async initialize() {}
            async startCamera() { opened++; await flush(); return false; }
            setOnResultsCallback() {}
        },
    });
    const start = p.el('startBtn');
    // A disabled button gets no clicks.
    const click = () => start.disabled ? null : start.fire('click');
    await Promise.all([click(), click()]);
    assert.equal(opened, 1);
    await click();
    assert.equal(opened, 2, 'can be tried again after a failure');
});

test('a reloaded profile without scores no longer shows the old trend line', () => {
    const p = page(['profile.js'], { fetchWithAuth: async () => reply({}, false) });
    let cleared = 0;
    const canvas = { width: 300, height: 100, getContext: () => ({ clearRect() { cleared++; } }) };
    p.run('drawTrendSparkline')(canvas, []);
    assert.equal(cleared, 1);
});

function livePage(globals = {}) {
    const p = page(['pose-detection.js', 'pose-aspect.js', 'sports-analyzer.js', 'session-live.js'], globals);
    p.run(`
        currentSkill = { name: 'Jab' }; athlete = { sport_type: 'boxing' }; currentSession = { id: 1 };
        sportsAnalyzer = new SportsAnalyzer('boxing');
        poseDetector = new PoseDetector();
        poseDetector.getFrameSize = () => size;
        var size = { width: 1280, height: 720 };
        var body = Array.from({ length: 33 }, () => ({ x: 0.5, y: 0.5, z: 0, visibility: 0.9 }));
    `);
    return p;
}

test('a pause does not add time between the pose samples', async () => {
    let now = 1000000;
    const p = livePage({ Date: class extends Date { static now() { return now; } }, fetchWithAuth: async () => reply({}, false) });
    p.run('onPoseResults(body)');
    now += 500;
    p.run('onPoseResults(body); pauseSession()');
    now += 30000;
    p.run('resumeSession()');
    now += 500;
    p.run('onPoseResults(body)');
    const times = p.run('sportsAnalyzer.getPoseBuffer().map(s => s.timestamp)');
    assert.deepEqual([...times].map((t) => t - times[0]), [0, 0.5, 1]);
});

test('each pose sample keeps the frame size it was taken with', async () => {
    let now = 1000000;
    const p = livePage({ Date: class extends Date { static now() { return now; } }, fetchWithAuth: async () => reply({}, false) });
    p.run('onPoseResults(body)');
    now += 600;
    p.run('size = { width: 720, height: 1280 }; onPoseResults(body)');
    const sizes = p.run('sportsAnalyzer.getPoseBuffer().map(s => [s.frame_width, s.frame_height].join())');
    assert.deepEqual([...sizes], ['1280,720', '720,1280']);
});

test('the live score turns to N/A when the current pose cannot be scored', () => {
    const p = livePage();
    p.run('recordLiveScoreSample(80, 80, 80, 80); recordLiveScoreSample(80, 80, 80, 80)');
    assert.equal(p.el('liveScore').textContent, 80);
    p.run('recordLiveScoreSample(null)');
    for (const id of ['liveScore', 'liveTechnique', 'liveReaction', 'liveBalance']) assert.equal(p.el(id).textContent, 'N/A');
    p.run('recordLiveScoreSample(90, 90, 90, 90)');
    assert.equal(p.el('liveScore').textContent, 83);
});

test('ending a session twice saves it once, and it can be retried after a failure', async () => {
    const calls = [];
    let ok = false;
    const p = livePage({ fetchWithAuth: async (url, o) => { calls.push(o.method); await flush(); return reply({ duration_minutes: 1 }, ok); } });
    await Promise.all([p.run('endSession()'), p.run('endSession()')]);
    assert.deepEqual(calls, ['PUT']);
    ok = true;
    await p.run('endSession()');
    assert.deepEqual(calls, ['PUT', 'PUT']);
});

test('restarting the camera never leaves two detection loops or a late result', async () => {
    const queued = [];
    const c = cameraPage({ requestAnimationFrame: (fn) => queued.push(fn) });
    await c.detector.initialize(c.video, element());
    for (let i = 0; i < 2; i++) {
        const started = c.detector.startCamera();
        await c.grant();
        await started;
        if (i === 0) c.detector.stopCamera();
    }
    queued.splice(0).forEach((fn) => fn());
    await flush();
    assert.equal(queued.length, 1);

    let results = 0;
    c.detector.setOnResultsCallback(() => { results++; });
    c.detector.stopCamera();
    c.detector.onResults({ poseLandmarks: Array.from({ length: 33 }, () => ({ x: 0, y: 0, z: 0, visibility: 1 })) });
    assert.equal(results, 0);
});

test('stopping before the video has metadata ends the pending start', async () => {
    const c = cameraPage({}, { metadata: false });
    await c.detector.initialize(c.video, element());
    const starting = c.detector.startCamera();
    await c.grant();
    c.detector.stopCamera();
    const outcome = await Promise.race([starting, flush().then(() => 'still waiting')]);
    assert.equal(outcome, false);
    assert.equal(c.live(), 0);
});

test('saving before the profile has loaded does not erase the saved height and weight', async () => {
    const calls = [];
    const p = page(['profile.js'], {
        fetchWithAuth: (url, o) => { calls.push(o?.method || 'GET'); return new Promise(() => {}); },
        fetch: async () => reply({ exercises: {} }), showAlert() {},
    });
    await p.el('updatePhysicalForm').fire('submit');
    assert.equal(calls.includes('PUT'), false);
});

test('the live score clears when the pose is unclear or lost, and a late answer does not bring it back', async () => {
    let answer;
    const p = livePage({ fetchWithAuth: () => new Promise((resolve) => { answer = () => resolve(reply({ score: 95, technique_accuracy: 95, balance_score: 95 })); }) });
    const show = () => p.run('recordLiveScoreSample(80, 80, 80, 80); recordLiveScoreSample(80, 80, 80, 80)');
    show();
    p.run('onPoseResults(body)');
    p.run('onPoseResults(body.map((l) => ({ ...l, visibility: 0.1 })))');
    assert.equal(p.el('liveScore').textContent, 'N/A');
    answer();
    await flush();
    assert.equal(p.el('liveScore').textContent, 'N/A');
    show();
    p.run("onTrackingState({ state: 'lost', consecutiveMisses: 3 })");
    assert.equal(p.el('liveScore').textContent, 'N/A');
});

test('a result belongs to the camera start and the frame size it was sent with', async () => {
    const c = cameraPage();
    await c.detector.initialize(c.video, element());
    const start = async () => { const s = c.detector.startCamera(); await c.grant(); await s; };
    await start();
    const sizes = [];
    c.detector.setOnResultsCallback(() => sizes.push(c.detector.getFrameSize().width));
    const result = { poseLandmarks: Array.from({ length: 33 }, () => ({ x: 0, y: 0, z: 0, visibility: 1 })) };
    c.video.videoWidth = 1280; c.video.videoHeight = 720;
    c.detector.sent = { startId: c.detector.startId, width: 1280, height: 720 };
    c.video.videoWidth = 720; c.video.videoHeight = 1280; // turned while the model was busy
    c.detector.onResults(result);
    assert.deepEqual(sizes, [1280]);
    c.detector.stopCamera();
    await start();
    c.detector.onResults(result); // still the frame of the first start
    assert.deepEqual(sizes, [1280]);
});

test('two joints at the same point do not count as a rep', () => {
    const p = page(['pose-aspect.js', 'rep-counter.js']);
    const reps = p.run(`(() => {
        const c = new RepCounter('gym', 'Squat Form');
        const pose = (knee) => { const l = Array.from({ length: 33 }, () => ({ x: 0.5, y: 0.2, visibility: 0.9 }));
            l[23] = { x: 0.5, y: 0.5, visibility: 0.9 }; l[25] = knee; l[27] = { x: 0.5, y: 0.9, visibility: 0.9 }; return l; };
        const up = pose({ x: 0.5, y: 0.7, visibility: 0.9 });
        [up, pose({ x: 0.5, y: 0.5, visibility: 0.9 }), up].forEach((l) => c.update(l));
        return c.getCount();
    })()`);
    assert.equal(reps, 0);
});

test('a practice-only session never asks the server for a score and says why there is none', async () => {
    const calls = [];
    const p = livePage({ fetchWithAuth: async (url, o) => { calls.push([o.method, url, JSON.parse(o.body)]); return reply({ duration_minutes: 1 }); } });
    p.run("currentSkill = { name: 'Bench Press', scorable: false }; onPoseResults(body)");
    assert.equal(p.el('liveScoreStatus').textContent, 'Practice only, no score');
    await p.run('endSession()');
    assert.deepEqual(calls.map(([method]) => method), ['PUT']);
    assert.equal(calls[0][2].session_data.evaluation_status, 'unsupported');
});

test('an adaptive exercise is still scored when the skill itself is practice only', async () => {
    const urls = [];
    const p = livePage({ fetchWithAuth: async (url) => { urls.push(url); return reply({ duration_minutes: 1 }); } });
    p.run("currentSkill = { name: 'Bench Press', scorable: false }; adaptiveConfig = { setup: 'seated' }; onPoseResults(body)");
    await flush();
    assert.match(urls[0], /realtime-feedback/);
});

test('choosing a practice-only skill says so before the session starts', () => {
    const p = page(['session.js'], { fetchWithAuth: async () => reply({}, false) });
    const choose = (skill) => {
        Object.assign(p.el('skillSelect'), { options: [{ dataset: { skill: JSON.stringify(skill) } }], selectedIndex: 0 });
        p.run('updateSkillNote()');
        return p.el('skillNote').textContent;
    };
    assert.match(choose({ name: 'Bench Press', scorable: false }), /^Practice only/);
    assert.equal(choose({ name: 'Squat Form', scorable: true }), '');
});
