// Run: node --test frontend/tests/*.test.js
// Local (instant) feedback must not change when the athlete stands closer, further or off-centre.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const JS = path.join(__dirname, '..', 'js');
const context = vm.createContext({ console: { log() {}, warn() {}, error() {} }, window: {}, Math, Date });
for (const file of ['pose-thresholds.js', 'pose-aspect.js', 'sports-analyzer.js', 'rep-counter.js']) {
    vm.runInContext(fs.readFileSync(path.join(JS, file), 'utf8'), context, { filename: file });
}
const run = (code) => vm.runInContext(code, context);

// Median body proportions, same pose as backend/tests/test_body_relative.py.
const BASE = {
    0: [0, -0.75], 11: [-0.18, -0.5], 12: [0.18, -0.5], 13: [-0.33, -0.25], 14: [0.33, -0.25],
    15: [-0.28, -0.55], 16: [0.28, -0.55], 23: [-0.12, 0.05], 24: [0.12, 0.05],
    25: [-0.15, 0.45], 26: [0.15, 0.45], 27: [-0.15, 0.85], 28: [0.15, 0.85],
    29: [-0.17, 0.9], 30: [0.17, 0.9], 31: [-0.1, 0.92], 32: [0.1, 0.92],
};
const BODY_SPAN = 1.67;

function makePose(rand, jitter = 0.15, overrides = {}) {
    const p = { ...BASE };
    for (let i = 1; i < 11; i++) p[i] = [p[0][0] + 0.02 * (i - 5), p[0][1] + 0.02];
    if (rand) for (const k of Object.keys(p)) p[k] = [p[k][0] + (rand() * 2 - 1) * jitter, p[k][1] + (rand() * 2 - 1) * jitter];
    Object.assign(p, overrides);
    for (const i of [17, 19, 21]) p[i] = p[15];
    for (const i of [18, 20, 22]) p[i] = p[16];
    return p;
}

function render(pose, width, height, fill = 0.8, shift = [0, 0]) {
    const s = fill * height / BODY_SPAN;
    const cx = width / 2 + shift[0] * width;
    const cy = height / 2 + shift[1] * height;
    const raw = Array.from({ length: 33 }, (_, i) => ({
        x: (cx + pose[i][0] * s) / width, y: (cy + pose[i][1] * s) / height, z: 0, visibility: 0.99,
    }));
    return run('PoseAspect').toFrameUnits(raw, width, height);
}

function seeded(seed) {
    let a = seed >>> 0;
    return () => { a = (a + 0x6D2B79F5) >>> 0; let t = a; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}

const FRAMINGS = [[[1280, 720], 0.8, [0, 0]], [[1280, 720], 0.45, [0.2, 0.1]], [[1280, 720], 0.3, [-0.25, 0.2]],
    [[720, 1280], 0.5, [0, 0]], [[640, 480], 0.65, [0.1, -0.05]], [[2560, 1080], 0.9, [0, 0]]];
const CASES = {
    boxing: ['Jab', 'Cross', 'Hook', 'Uppercut', 'Guard Position', 'Slip & Roll', 'Pivot Footwork'],
    table_tennis: ['Forehand Drive', 'Topspin'],
    badminton: ['Smash', 'Clear'],
    indoor_archery: ['Draw'],
    stretching: ['Basic Stretching Technique'],
    gym: ['Squat Form'],
};

for (const [sport, skills] of Object.entries(CASES)) {
    test(`${sport}: local feedback is identical at any distance, position and ratio`, () => {
        const rand = seeded(sport.length * 7919);
        for (const skill of skills) {
            for (let k = 0; k < 8; k++) {
                const pose = makePose(rand);
                const outputs = new Set();
                for (const [[w, h], fill, shift] of FRAMINGS) {
                    const analyzer = run(`new SportsAnalyzer(${JSON.stringify(sport)})`);
                    outputs.add(JSON.stringify(analyzer.analyzeLocally(render(pose, w, h, fill, shift), skill)));
                }
                assert.equal(outputs.size, 1, `${sport} / ${skill}:\n${[...outputs].join('\n')}`);
            }
        }
    });
}

test('PoseBody.bodyUnit is the torso length for an upright front view', () => {
    const lm = render(makePose(), 720, 720, 1.0);
    const s = 720 / BODY_SPAN / 720;
    assert.ok(Math.abs(run('PoseBody').bodyUnit(lm) - 0.55 * s) < 1e-9);
});

function lean(deg) {
    const a = deg * Math.PI / 180;
    const hip = [0, 0.05];
    const over = {};
    for (const [k, [x, y]] of Object.entries(BASE)) {
        if (Number(k) >= 23) continue;
        const dx = x - hip[0]; const dy = y - hip[1];
        over[k] = [hip[0] + dx * Math.cos(a) - dy * Math.sin(a), hip[1] + dx * Math.sin(a) + dy * Math.cos(a)];
    }
    return makePose(null, 0, over);
}

for (const fill of [0.3, 0.8, 0.95]) {
    test(`fitness: an upright athlete is not told to fix their lean (fill ${fill})`, () => {
        const fb = run('new SportsAnalyzer("stretching")').analyzeLocally(render(lean(10), 1280, 720, fill), 'x').feedback;
        assert.ok(fb.includes('✅ Good torso posture'), fb.join(' | '));
    });
    test(`fitness: a 40 degree lean is flagged (fill ${fill})`, () => {
        const fb = run('new SportsAnalyzer("stretching")').analyzeLocally(render(lean(40), 1280, 720, fill), 'x').feedback;
        assert.ok(fb.includes('⚠️ Keep your torso upright and avoid excessive lean'), fb.join(' | '));
    });
}

test('boxing pivot: square-on hips count as rotated, side-on hips do not', () => {
    const fb = (half) => run('new SportsAnalyzer("boxing")').analyzeLocally(
        render(makePose(null, 0, { 23: [-half, 0.05], 24: [half, 0.05] }), 1280, 720), 'Pivot Footwork').feedback;
    assert.ok(fb(0.13).includes('✅ Good hip rotation through the pivot'));
    assert.ok(fb(0.04).includes('⚠️ Rotate your hips more through the pivot'));
});

test('rep counter counts the same jumps at any distance from the camera', () => {
    const counts = new Set();
    for (const fill of [0.3, 0.55, 0.85]) {
        const rc = run('new RepCounter("basketball", "Jump Shot")');
        // Five quick hops: one frame in the air, 0.15 pose units (~0.27 torso lengths) up.
        for (let t = 0; t < 20; t++) {
            const lift = t % 4 === 2 ? 0.15 : 0;
            const pose = makePose(null, 0, Object.fromEntries(Object.entries(BASE).map(([k, [x, y]]) => [k, [x, y - lift]])));
            rc.update(render(pose, 1280, 720, fill));
        }
        counts.add(rc.getCount());
    }
    assert.deepEqual([...counts], [5]);
});
