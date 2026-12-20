// Run: node --test frontend/tests
// Browser scripts are loaded into one vm context, the same way <script> tags share globals.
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

const FRAMES = { '16:9': [1280, 720], '4:3': [640, 480], '3:4': [480, 640], '9:16': [720, 1280], '1:1': [720, 720] };

// Same body as backend/tests/test_frame_aspect.py: left elbow 90 deg, right elbow 135 deg.
function physicalPose() {
    const p = {};
    for (let i = 0; i < 11; i++) p[i] = [0, -0.7];
    Object.assign(p, {
        11: [-0.2, -0.5], 12: [0.2, -0.5], 23: [-0.12, 0.05], 24: [0.12, 0.05],
        25: [-0.15, 0.45], 26: [0.15, 0.45], 27: [-0.15, 0.85], 28: [0.15, 0.85],
        29: [-0.17, 0.9], 30: [0.17, 0.9], 31: [-0.1, 0.92], 32: [0.1, 0.92],
        13: [-0.2, -0.2], 15: [0.1, -0.2], 14: [0.2, -0.2],
    });
    const a = 135 * Math.PI / 180;
    p[16] = [0.2 + 0.3 * Math.sin(a), -0.2 - 0.3 * Math.cos(a)];
    for (const i of [17, 19, 21]) p[i] = p[15];
    for (const i of [18, 20, 22]) p[i] = p[16];
    return p;
}

// Project into a frame and normalise like MediaPipe (x / width, y / height).
function render(width, height) {
    const s = 0.4 * Math.min(width, height);
    const p = physicalPose();
    return Array.from({ length: 33 }, (_, i) => ({
        x: (width / 2 + p[i][0] * s) / width, y: (height / 2 + p[i][1] * s) / height, z: 0, visibility: 0.99,
    }));
}

test('toFrameUnits keeps x and scales y on landscape frames', () => {
    const [pt] = run('PoseAspect').toFrameUnits([{ x: 0.5, y: 0.5, z: 0.1, visibility: 0.9 }], 1280, 720);
    assert.equal(pt.x, 0.5);
    assert.ok(Math.abs(pt.y - 0.5 * 720 / 1280) < 1e-12);
    assert.equal(pt.z, 0.1);
    assert.equal(pt.visibility, 0.9);
});

test('toFrameUnits keeps y and scales x on portrait frames', () => {
    const [pt] = run('PoseAspect').toFrameUnits([{ x: 0.5, y: 0.5, z: 0, visibility: 1 }], 720, 1280);
    assert.ok(Math.abs(pt.x - 0.5 * 720 / 1280) < 1e-12);
    assert.equal(pt.y, 0.5);
});

test('toFrameUnits returns landmarks unchanged when the frame size is unknown', () => {
    const lm = [{ x: 0.25, y: 0.75, z: 0, visibility: 1 }];
    assert.equal(run('PoseAspect').toFrameUnits(lm, 0, 0), lm);
});

for (const [ratio, [w, h]] of Object.entries(FRAMES)) {
    test(`local analyzer measures exact elbow angles at ${ratio}`, () => {
        const analyzer = run('new SportsAnalyzer("boxing")');
        const lm = run('PoseAspect').toFrameUnits(render(w, h), w, h);
        assert.ok(Math.abs(analyzer.calculateAngle(lm[11], lm[13], lm[15]) - 90) < 1e-6);
        assert.ok(Math.abs(analyzer.calculateAngle(lm[12], lm[14], lm[16]) - 135) < 1e-6);
    });

    test(`rep counter measures exact elbow angles at ${ratio}`, () => {
        const lm = run('PoseAspect').toFrameUnits(render(w, h), w, h);
        // The 135 deg arm is oblique, so a stretched frame distorts it (the 90 deg arm is axis-aligned).
        assert.ok(Math.abs(run('repCounterCalcAngle')(lm[12], lm[14], lm[16]) - 135) < 1e-6);
    });
}

test('local jab extension feedback is identical at every ratio', () => {
    const outputs = new Set();
    for (const [w, h] of Object.values(FRAMES)) {
        const analyzer = run('new SportsAnalyzer("boxing")');
        const result = analyzer.analyzeLocally(run('PoseAspect').toFrameUnits(render(w, h), w, h), 'Jab');
        outputs.add(JSON.stringify(result.feedback));
    }
    assert.equal(outputs.size, 1, [...outputs].join('\n'));
});
