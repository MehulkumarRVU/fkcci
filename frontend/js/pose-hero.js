/*
 * Landing-page hero: a rotatable 3D pose skeleton.
 *
 * Drawn with Canvas 2D and a small perspective projection, so it needs no 3D
 * library and stays light on low-end phones. Each movement is a short loop of
 * key poses. A pose stores one direction per bone and the body is rebuilt
 * from fixed bone lengths, so limbs never stretch while blending. The joint
 * angles in the card are measured from the 3D pose on screen.
 *
 * The loop runs only while the figure is on screen and the tab is visible.
 * With "reduce motion" on, the figure holds still and redraws only on input.
 */
(() => {
    'use strict';

    const stage = document.getElementById('poseStage');
    const canvas = document.getElementById('poseCanvas');
    const ctx = canvas && canvas.getContext ? canvas.getContext('2d') : null;
    if (!stage || !ctx) return;

    const view = canvas.parentElement;
    const $ = (id) => document.getElementById(id);
    const labelEls = [$('poseLabelA'), $('poseLabelB')];
    const metricEls = [$('poseMetricA'), $('poseMetricB')];
    const valueEls = [$('poseValueA'), $('poseValueB')];
    const cardTitle = $('poseCardTitle');
    const tabs = Array.from(stage.querySelectorAll('[data-pose]'));
    const reducedQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
    const lowEnd = (navigator.hardwareConcurrency || 4) <= 4 || (navigator.deviceMemory || 4) <= 2;

    // ---------- Vector helpers
    const V = (x, y, z) => ({ x, y, z });
    const add = (a, b) => V(a.x + b.x, a.y + b.y, a.z + b.z);
    const sub = (a, b) => V(a.x - b.x, a.y - b.y, a.z - b.z);
    const mul = (a, s) => V(a.x * s, a.y * s, a.z * s);
    const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
    const unit = (a) => mul(a, 1 / (Math.hypot(a.x, a.y, a.z) || 1));
    const mix = (a, b, t) => V(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t);
    const clamp = (n, lo, hi) => Math.max(lo, Math.min(hi, n));
    const ease = (t) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);
    const DEG = 180 / Math.PI;
    const angleAt = (a, b, c) => Math.acos(clamp(dot(unit(sub(a, b)), unit(sub(c, b))), -1, 1)) * DEG;

    // ---------- Body model (metres; y up; the figure faces +z; its left is +x)
    const LEN = { hip: 0.11, spine: 0.52, shoulder: 0.19, neck: 0.2, upperArm: 0.29, forearm: 0.27, thigh: 0.45, shin: 0.43, foot: 0.15 };
    const ANKLE_Y = 0.08;
    const KEYS = ['hipAxis', 'shAxis', 'spine', 'neck', 'face', 'lUpper', 'lFore', 'rUpper', 'rFore', 'lThigh', 'lShin', 'rThigh', 'rShin', 'lFoot', 'rFoot'];
    const BASE = {
        hipAxis: [1, 0, 0], shAxis: [1, 0, 0], spine: [0, 1, 0], neck: [0, 1, 0.06], face: [0, 0, 1],
        lUpper: [0.12, -1, 0], lFore: [0.05, -1, 0.12], rUpper: [-0.12, -1, 0], rFore: [-0.05, -1, 0.12],
        lThigh: [0.1, -1, 0], lShin: [0.02, -1, 0], rThigh: [-0.1, -1, 0], rShin: [-0.02, -1, 0],
        lFoot: [0.25, 0, 1], rFoot: [-0.25, 0, 1],
    };
    const pose = (over) => {
        const src = Object.assign({}, BASE, over);
        const out = {};
        KEYS.forEach((k) => { out[k] = unit(V(src[k][0], src[k][1], src[k][2])); });
        return out;
    };
    const lerpPose = (a, b, t) => {
        const out = {};
        KEYS.forEach((k) => { out[k] = unit(mix(a[k], b[k], t)); });
        return out;
    };

    function build(p) {
        const J = {};
        const pelvis = V(0, 0, 0);
        J.lHip = add(pelvis, mul(p.hipAxis, LEN.hip));
        J.rHip = sub(pelvis, mul(p.hipAxis, LEN.hip));
        const neckBase = add(pelvis, mul(p.spine, LEN.spine));
        J.lSh = add(neckBase, mul(p.shAxis, LEN.shoulder));
        J.rSh = sub(neckBase, mul(p.shAxis, LEN.shoulder));
        const head = add(neckBase, mul(p.neck, LEN.neck));
        J.lEl = add(J.lSh, mul(p.lUpper, LEN.upperArm));
        J.lWr = add(J.lEl, mul(p.lFore, LEN.forearm));
        J.rEl = add(J.rSh, mul(p.rUpper, LEN.upperArm));
        J.rWr = add(J.rEl, mul(p.rFore, LEN.forearm));
        J.lKn = add(J.lHip, mul(p.lThigh, LEN.thigh));
        J.lAn = add(J.lKn, mul(p.lShin, LEN.shin));
        J.lToe = add(J.lAn, mul(p.lFoot, LEN.foot));
        J.rKn = add(J.rHip, mul(p.rThigh, LEN.thigh));
        J.rAn = add(J.rKn, mul(p.rShin, LEN.shin));
        J.rToe = add(J.rAn, mul(p.rFoot, LEN.foot));

        // Face points, like the pose model's nose / eyes / ears.
        const side = unit(V(p.face.z, 0, -p.face.x));
        const front = add(head, mul(p.face, 0.07));
        J.nose = add(head, mul(p.face, 0.09));
        J.lEye = add(front, add(mul(side, 0.035), mul(p.neck, 0.03)));
        J.rEye = add(front, add(mul(side, -0.035), mul(p.neck, 0.03)));
        J.lEar = add(head, mul(side, 0.075));
        J.rEar = add(head, mul(side, -0.075));
        J.neckBase = neckBase;
        J.head = head;
        J.pelvis = pelvis;

        // Stand on the floor, centred between the ankles.
        const shift = V(-(J.lAn.x + J.rAn.x) / 2, ANKLE_Y - Math.min(J.lAn.y, J.rAn.y), -(J.lAn.z + J.rAn.z) / 2);
        Object.keys(J).forEach((k) => { J[k] = add(J[k], shift); });
        return J;
    }

    // ---------- Movements
    const guardOver = {
        hipAxis: [0.8, 0, 0.6], shAxis: [0.8, 0, 0.6], spine: [0, 1, 0.08], neck: [0, 1, 0.22], face: [0.25, 0, 1],
        lUpper: [0.15, -0.6, 0.75], lFore: [-0.2, 0.85, 0.45],
        rUpper: [0.1, -0.6, 0.7], rFore: [0.25, 0.95, 0.3],
        lThigh: [0.08, -0.93, 0.36], lShin: [0, -0.98, -0.05], lFoot: [0.25, 0, 0.97],
        rThigh: [-0.12, -0.92, -0.38], rShin: [-0.03, -0.95, -0.3], rFoot: [0.55, 0, 0.83],
    };
    const guard = pose(guardOver);
    const jab = pose(Object.assign({}, guardOver, {
        shAxis: [0.7, 0, 0.71], lUpper: [0.02, 0.08, 1], lFore: [0, 0.1, 1],
    }));
    const cross = pose(Object.assign({}, guardOver, {
        hipAxis: [0.92, 0, 0.38], shAxis: [0.98, 0, 0.2], face: [0.1, 0, 1],
        rUpper: [0.35, 0.08, 0.94], rFore: [0.3, 0.1, 0.95], rFoot: [0.3, 0, 0.95],
    }));

    const squatStand = pose({
        neck: [0, 1, 0.05],
        lUpper: [0.08, -0.35, 0.93], lFore: [0, -0.1, 1], rUpper: [-0.08, -0.35, 0.93], rFore: [0, -0.1, 1],
        lThigh: [0.12, -1, 0], lShin: [0.02, -1, 0], rThigh: [-0.12, -1, 0], rShin: [-0.02, -1, 0],
        lFoot: [0.3, 0, 0.95], rFoot: [-0.3, 0, 0.95],
    });
    const squatLow = pose({
        spine: [0, 0.82, 0.57], neck: [0, 0.9, 0.43],
        lUpper: [0.05, 0, 1], lFore: [0, 0.05, 1], rUpper: [-0.05, 0, 1], rFore: [0, 0.05, 1],
        lThigh: [0.35, -0.2, 0.92], lShin: [0.05, -0.9, -0.42], rThigh: [-0.35, -0.2, 0.92], rShin: [-0.05, -0.9, -0.42],
        lFoot: [0.3, 0, 0.95], rFoot: [-0.3, 0, 0.95],
    });

    // Overhead side stretch. Bending left rotates the upper body ~26 degrees.
    const stretchLegs = { lThigh: [0.18, -1, 0], lShin: [0.03, -1, 0], rThigh: [-0.18, -1, 0], rShin: [-0.03, -1, 0] };
    const stretchUp = pose(Object.assign({}, stretchLegs, {
        lUpper: [0.25, 0.97, 0], lFore: [-0.12, 1, 0], rUpper: [-0.25, 0.97, 0], rFore: [0.12, 1, 0],
    }));
    const stretchLeft = pose(Object.assign({}, stretchLegs, {
        spine: [0.435, 0.9, 0], neck: [0.5, 0.87, 0], shAxis: [0.9, -0.435, 0],
        lUpper: [0.647, 0.764, 0], lFore: [0.327, 0.952, 0], rUpper: [0.197, 0.982, 0], rFore: [0.543, 0.848, 0],
    }));
    const stretchRight = pose(Object.assign({}, stretchLegs, {
        spine: [-0.435, 0.9, 0], neck: [-0.5, 0.87, 0], shAxis: [0.9, 0.435, 0],
        lUpper: [-0.197, 0.982, 0], lFore: [-0.543, 0.848, 0], rUpper: [-0.647, 0.764, 0], rFore: [-0.327, 0.952, 0],
    }));

    const SPORTS = {
        boxing: {
            title: 'Jab-cross',
            description: 'throwing a boxing jab-cross',
            yaw: -0.8,
            // [pose, hold seconds, seconds to move to the next pose]
            frames: [[guard, 0.8, 0.16], [jab, 0.1, 0.24], [guard, 0.15, 0.2], [cross, 0.12, 0.3]],
            metrics: [
                { name: 'Lead elbow', label: 'elbow', joint: 'lEl', value: (J) => angleAt(J.lSh, J.lEl, J.lWr) },
                { name: 'Front knee', label: 'knee', joint: 'lKn', value: (J) => angleAt(J.lHip, J.lKn, J.lAn) },
            ],
        },
        squat: {
            title: 'Bodyweight squat',
            description: 'doing a bodyweight squat',
            yaw: 0.6,
            frames: [[squatStand, 0.6, 1.1], [squatLow, 0.35, 1.0]],
            metrics: [
                { name: 'Knee', label: 'knee', joint: 'lKn', value: (J) => angleAt(J.lHip, J.lKn, J.lAn) },
                { name: 'Hip', label: 'hip', joint: 'lHip', value: (J) => angleAt(J.lSh, J.lHip, J.lKn) },
            ],
        },
        stretch: {
            title: 'Overhead side stretch',
            description: 'doing an overhead side stretch',
            yaw: 0,
            frames: [[stretchUp, 0.5, 1.2], [stretchLeft, 0.9, 1.2], [stretchUp, 0.5, 1.2], [stretchRight, 0.9, 1.2]],
            metrics: [
                { name: 'Side bend', label: 'spine', joint: 'pelvis', value: (J) => Math.acos(clamp(unit(sub(J.neckBase, J.pelvis)).y, -1, 1)) * DEG },
                { name: 'Shoulder', label: 'shoulder', joint: 'lSh', value: (J) => angleAt(J.lHip, J.lSh, J.lEl) },
            ],
        },
    };

    function sequencePose(sport, t) {
        const frames = sport.frames;
        const total = frames.reduce((s, f) => s + f[1] + f[2], 0);
        let time = t % total;
        for (let i = 0; i < frames.length; i++) {
            const [p, hold, move] = frames[i];
            if (time < hold) return p;
            time -= hold;
            if (time < move) return lerpPose(p, frames[(i + 1) % frames.length][0], ease(time / move));
            time -= move;
        }
        return frames[0][0];
    }

    // ---------- Drawing
    const BONES = [
        ['lSh', 'rSh'], ['lSh', 'lEl'], ['lEl', 'lWr'], ['rSh', 'rEl'], ['rEl', 'rWr'],
        ['lSh', 'lHip'], ['rSh', 'rHip'], ['lHip', 'rHip'],
        ['lHip', 'lKn'], ['lKn', 'lAn'], ['lAn', 'lToe'], ['rHip', 'rKn'], ['rKn', 'rAn'], ['rAn', 'rToe'],
        ['neckBase', 'nose'],
    ];
    const JOINTS = ['lSh', 'rSh', 'lEl', 'rEl', 'lWr', 'rWr', 'lHip', 'rHip', 'lKn', 'rKn', 'lAn', 'rAn', 'lToe', 'rToe'];
    const FACE = ['nose', 'lEye', 'rEye', 'lEar', 'rEar'];
    const LABEL_COLORS = ['rgba(185, 164, 240, 0.95)', 'rgba(233, 203, 134, 0.95)'];
    const DIST = 5.5;
    const VIEW_CENTER_Y = 1.0;

    // Fixed star field (seeded, so it doesn't jump on resize).
    let seed = 7;
    const rand = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
    const STARS = Array.from({ length: 70 }, () => ({ x: rand(), y: rand(), r: 0.5 + rand() * 1.1, a: 0.15 + rand() * 0.35 }));
    const RING_STEPS = 40;

    // Stars sit on their own canvas behind the figure and are drawn only on resize.
    const starCanvas = document.createElement('canvas');
    starCanvas.className = 'pose-stars';
    starCanvas.setAttribute('aria-hidden', 'true');
    view.insertBefore(starCanvas, canvas);
    const starCtx = starCanvas.getContext('2d');

    function drawStars(dpr) {
        starCanvas.width = Math.round(W * dpr);
        starCanvas.height = Math.round(H * dpr);
        starCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
        for (const s of STARS) {
            starCtx.fillStyle = `rgba(244, 236, 221, ${s.a.toFixed(2)})`;
            starCtx.fillRect(s.x * W, s.y * H, s.r, s.r);
        }
    }

    let W = 0;
    let H = 0;

    function project(p, cam) {
        const y = p.y - VIEW_CENTER_Y;
        const x1 = p.x * cam.cosY + p.z * cam.sinY;
        const z1 = -p.x * cam.sinY + p.z * cam.cosY;
        const y2 = y * cam.cosP - z1 * cam.sinP;
        const z2 = y * cam.sinP + z1 * cam.cosP;
        const s = (cam.scale * DIST) / (DIST - z2);
        return { x: cam.ox + x1 * s, y: cam.oy - y2 * s, z: z2, s };
    }

    function ring(center, radius, cam) {
        ctx.beginPath();
        for (let k = 0; k <= RING_STEPS; k++) {
            const a = (k / RING_STEPS) * Math.PI * 2;
            const q = project(V(center.x + Math.cos(a) * radius, center.y, center.z + Math.sin(a) * radius), cam);
            if (k) ctx.lineTo(q.x, q.y); else ctx.moveTo(q.x, q.y);
        }
        ctx.stroke();
    }

    function drawFloor(cam) {
        ctx.lineWidth = 1;
        const origin = V(0, 0, 0);
        [0.35, 0.62].forEach((r) => {
            ctx.strokeStyle = 'rgba(216, 178, 106, 0.16)';
            ring(origin, r, cam);
        });
        ctx.strokeStyle = 'rgba(216, 178, 106, 0.42)';
        ring(origin, 0.85, cam);
        ctx.strokeStyle = 'rgba(216, 178, 106, 0.11)';
        ctx.beginPath();
        for (let k = 0; k < 12; k++) {
            const a = (k / 12) * Math.PI * 2;
            const p1 = project(V(Math.cos(a) * 0.15, 0, Math.sin(a) * 0.15), cam);
            const p2 = project(V(Math.cos(a) * 0.85, 0, Math.sin(a) * 0.85), cam);
            ctx.moveTo(p1.x, p1.y);
            ctx.lineTo(p2.x, p2.y);
        }
        ctx.stroke();
    }

    // The gold sphere is drawn once into small images and reused every frame:
    // a gradient per joint per frame is the costliest thing on slow phones.
    const SPRITE_R = 16;
    const GLOW = 2.3;
    function makeSprite(withGlow) {
        const size = Math.ceil(SPRITE_R * GLOW * 2) + 2;
        const c = document.createElement('canvas');
        c.width = size;
        c.height = size;
        const g2 = c.getContext('2d');
        const m = size / 2;
        if (withGlow) {
            g2.fillStyle = 'rgba(255, 240, 210, 0.08)';
            g2.beginPath();
            g2.arc(m, m, SPRITE_R * GLOW, 0, Math.PI * 2);
            g2.fill();
        }
        const g = g2.createRadialGradient(m - SPRITE_R * 0.35, m - SPRITE_R * 0.4, SPRITE_R * 0.15, m, m, SPRITE_R);
        g.addColorStop(0, '#FFF7DC');
        g.addColorStop(0.5, '#E6C277');
        g.addColorStop(1, '#8E6427');
        g2.fillStyle = g;
        g2.beginPath();
        g2.arc(m, m, SPRITE_R, 0, Math.PI * 2);
        g2.fill();
        return c;
    }
    const SPRITES = { glow: makeSprite(true), plain: makeSprite(false) };

    function drawJoint(q, radius, highlight) {
        const r = radius * q.s;
        if (r < 0.5) return;
        const sprite = radius > 0.02 ? SPRITES.glow : SPRITES.plain;
        const half = (sprite.width / 2) * (r / SPRITE_R);
        ctx.drawImage(sprite, q.x - half, q.y - half, half * 2, half * 2);
        if (highlight) {
            ctx.strokeStyle = highlight;
            ctx.lineWidth = 1.5;
            ctx.beginPath();
            ctx.arc(q.x, q.y, r * 1.9, 0, Math.PI * 2);
            ctx.stroke();
        }
    }

    function render(J, cam, sport) {
        ctx.clearRect(0, 0, W, H);

        drawFloor(cam);

        const P = {};
        Object.keys(J).forEach((k) => { P[k] = project(J[k], cam); });
        const highlight = {};
        sport.metrics.forEach((m, i) => { highlight[m.joint] = LABEL_COLORS[i]; });

        // Painter's algorithm: far items first.
        const items = [];
        for (const [a, b] of BONES) items.push({ z: (P[a].z + P[b].z) / 2, a: P[a], b: P[b] });
        for (const k of JOINTS) items.push({ z: P[k].z + 0.02, q: P[k], r: 0.03, k });
        for (const k of FACE) items.push({ z: P[k].z + 0.02, q: P[k], r: 0.017, k });
        items.sort((m, n) => m.z - n.z);

        ctx.lineCap = 'round';
        for (const it of items) {
            if (it.a) {
                const depth = clamp((it.z + 0.6) / 1.2, 0, 1);
                ctx.strokeStyle = `rgba(238, 232, 224, ${(0.55 + 0.4 * depth).toFixed(3)})`;
                ctx.lineWidth = Math.max(1.5, 0.024 * (it.a.s + it.b.s) / 2);
                ctx.beginPath();
                ctx.moveTo(it.a.x, it.a.y);
                ctx.lineTo(it.b.x, it.b.y);
                ctx.stroke();
            } else {
                drawJoint(it.q, it.r, highlight[it.k]);
            }
        }

        // Halo above the head, left out while the hands are raised through it.
        if (Math.max(J.lWr.y, J.rWr.y) > J.head.y) return P;
        const haloCenter = add(J.head, V(0, 0.15, 0));
        ctx.strokeStyle = 'rgba(156, 127, 224, 0.16)';
        ctx.lineWidth = 6;
        ring(haloCenter, 0.2, cam);
        ctx.strokeStyle = 'rgba(185, 164, 240, 0.85)';
        ctx.lineWidth = 1.6;
        ring(haloCenter, 0.2, cam);

        return P;
    }

    // ---------- State and loop
    let sportKey = 'boxing';
    let seqStart = performance.now();
    let blend = null;
    let current = null;
    let baseYaw = SPORTS.boxing.yaw;
    let cardOverlaps = false;
    let userYaw = 0;
    let pitch = 0.14;
    let swayTime = 0;
    let lastTime = 0;
    let lastDraw = 0;
    let lastCard = 0;
    let drag = null;
    let visible = true;
    let needsDraw = true;
    let rafId = 0;
    const labelSize = [{ w: 0, h: 0 }, { w: 0, h: 0 }];
    // About 30 frames a second (20 on weak devices) is plenty for this motion.
    const FRAME_MS = lowEnd ? 45 : 30;

    function updateText() {
        const sport = SPORTS[sportKey];
        cardTitle.textContent = sport.title;
        sport.metrics.forEach((m, i) => {
            metricEls[i].textContent = m.name;
            labelEls[i].textContent = m.label;
            labelSize[i] = { w: labelEls[i].offsetWidth, h: labelEls[i].offsetHeight };
        });
        canvas.setAttribute('aria-label', `3D pose skeleton ${sport.description}. Use the left and right arrow keys to rotate.`);
    }

    function draw(now) {
        const reduced = reducedQuery.matches;
        const dt = lastTime ? Math.min(0.05, (now - lastTime) / 1000) : 0;
        lastTime = now;
        const sport = SPORTS[sportKey];

        let p = sequencePose(sport, reduced ? 0 : (now - seqStart) / 1000);
        if (blend && !reduced) {
            const k = (now - blend.start) / 600;
            if (k < 1) p = lerpPose(blend.from, p, ease(k));
            else blend = null;
        } else {
            blend = null;
        }
        current = p;

        baseYaw += (sport.yaw - baseYaw) * (reduced ? 1 : Math.min(1, dt * 3));
        if (!drag && !reduced) swayTime += dt;
        const yaw = baseYaw + userYaw + (reduced ? 0 : 0.45 * Math.sin(swayTime * 0.35));
        const cam = {
            cosY: Math.cos(yaw), sinY: Math.sin(yaw), cosP: Math.cos(pitch), sinP: Math.sin(pitch),
            scale: Math.min(H, W) / 2.6, ox: W * (cardOverlaps ? 0.6 : 0.5), oy: H * 0.5,
        };

        const J = build(p);
        const P = render(J, cam, sport);

        sport.metrics.forEach((m, i) => {
            const q = P[m.joint];
            const x = clamp(q.x + 14, 0, Math.max(0, W - labelSize[i].w));
            const y = clamp(q.y - labelSize[i].h - 6, 0, Math.max(0, H - labelSize[i].h));
            labelEls[i].style.transform = `translate(${x.toFixed(1)}px, ${y.toFixed(1)}px)`;
        });
        if (now - lastCard > 150 || reduced) {
            lastCard = now;
            sport.metrics.forEach((m, i) => { valueEls[i].textContent = `${Math.round(m.value(J))}°`; });
        }
    }

    function frame(now) {
        rafId = 0;
        if (!visible || document.hidden || !W || !H) return;
        const animate = !reducedQuery.matches;
        if ((animate || needsDraw) && now - lastDraw >= FRAME_MS) {
            draw(now);
            lastDraw = now;
            needsDraw = false;
        }
        if (animate || needsDraw) rafId = requestAnimationFrame(frame);
    }

    function requestDraw() {
        needsDraw = true;
        if (!rafId) rafId = requestAnimationFrame(frame);
    }

    function selectSport(key) {
        if (!SPORTS[key] || key === sportKey) return;
        blend = current ? { from: current, start: performance.now() } : null;
        sportKey = key;
        seqStart = performance.now();
        tabs.forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.pose === key)));
        updateText();
        requestDraw();
    }

    function resize() {
        const rect = view.getBoundingClientRect();
        const dpr = Math.min(window.devicePixelRatio || 1, lowEnd ? 1 : 1.5);
        W = rect.width;
        H = rect.height;
        canvas.width = Math.round(W * dpr);
        canvas.height = Math.round(H * dpr);
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
        drawStars(dpr);
        // On wide layouts the angle card sits over the scene: move the figure clear of it.
        const card = stage.querySelector('.pose-card');
        cardOverlaps = !!card && getComputedStyle(card).position === 'absolute';
        requestDraw();
    }

    // ---------- Input
    tabs.forEach((b) => b.addEventListener('click', () => selectSport(b.dataset.pose)));

    canvas.addEventListener('pointerdown', (e) => {
        drag = { x: e.clientX, y: e.clientY };
        canvas.setPointerCapture(e.pointerId);
        stage.classList.add('is-dragging');
    });
    canvas.addEventListener('pointermove', (e) => {
        if (!drag) return;
        userYaw += (e.clientX - drag.x) * 0.012;
        pitch = clamp(pitch + (e.clientY - drag.y) * 0.004, -0.05, 0.5);
        drag = { x: e.clientX, y: e.clientY };
        requestDraw();
    });
    const endDrag = () => {
        drag = null;
        stage.classList.remove('is-dragging');
    };
    canvas.addEventListener('pointerup', endDrag);
    canvas.addEventListener('pointercancel', endDrag);
    canvas.addEventListener('keydown', (e) => {
        if (e.key === 'ArrowLeft') userYaw -= 0.2;
        else if (e.key === 'ArrowRight') userYaw += 0.2;
        else return;
        e.preventDefault();
        requestDraw();
    });

    // ---------- Pause when hidden or off screen
    if ('IntersectionObserver' in window) {
        new IntersectionObserver((entries) => {
            visible = entries[entries.length - 1].isIntersecting;
            if (visible) requestDraw();
        }).observe(stage);
    }
    document.addEventListener('visibilitychange', () => { if (!document.hidden) requestDraw(); });
    if (reducedQuery.addEventListener) reducedQuery.addEventListener('change', requestDraw);
    if ('ResizeObserver' in window) new ResizeObserver(resize).observe(view);
    else window.addEventListener('resize', resize);

    updateText();
    resize();
    stage.classList.add('is-ready');
})();
