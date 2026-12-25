// PocketCoach AI - things on the landing page you can pick up and turn: the score card and the logo.
import * as THREE from '../vendor/three-0.160.0.module.min.js';

const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const INK = 0x101820, TEAL = 0x1A435A, STEEL = 0x4987A4, SLATE = 0x354B60, MIST = 0xB8D0DE, FROST = 0xF0F5F7, ICE = 0xD3EBF9;
const mix = (a, b, t) => a + (b - a) * t;

// A canvas with one object: lit, turned by the pointer or the arrow keys, drawn only while it is on screen.
function stage(canvas, build, { distance, shadowAt }) {
    const renderer = new THREE.WebGLRenderer({ canvas, alpha: true, antialias: true });
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.15;
    const scene = new THREE.Scene(), camera = new THREE.PerspectiveCamera(28, 1, .1, 60);

    const studio = new THREE.Scene();
    studio.background = new THREE.Color(0x5b7486);
    for (const [x, y, z, w, h, power] of [[-4, 4, 4, 3, 5, 5], [5, 1, 2, .8, 7, 7], [0, 6, -1, 6, 3, 4], [-5, 0, -2, 2, 6, 3]]) {
        const lamp = new THREE.Mesh(new THREE.PlaneGeometry(w, h), new THREE.MeshBasicMaterial({ color: new THREE.Color(ICE).multiplyScalar(power), side: THREE.DoubleSide }));
        lamp.position.set(x, y, z);
        lamp.lookAt(0, 0, 0);
        studio.add(lamp);
    }
    const pmrem = new THREE.PMREMGenerator(renderer);
    scene.environment = pmrem.fromScene(studio, .02).texture;
    pmrem.dispose();
    const key = new THREE.DirectionalLight(0xffffff, 1.8);
    key.position.set(-3, 5, 6);
    scene.add(key);

    const object = new THREE.Group();
    scene.add(object);
    const update = build(object, renderer);

    // A soft shadow under it, which shrinks as it floats up.
    const c = document.createElement('canvas');
    c.width = c.height = 128;
    const g = c.getContext('2d'), glow = g.createRadialGradient(64, 64, 0, 64, 64, 64);
    glow.addColorStop(0, 'rgba(16,24,32,.55)'); glow.addColorStop(1, 'rgba(16,24,32,0)');
    g.fillStyle = glow; g.fillRect(0, 0, 128, 128);
    const shadow = new THREE.Mesh(new THREE.PlaneGeometry(1, 1), new THREE.MeshBasicMaterial({ map: new THREE.CanvasTexture(c), transparent: true, depthWrite: false, toneMapped: false }));
    shadow.rotation.x = -Math.PI / 2;
    shadow.position.y = shadowAt;
    scene.add(shadow);

    const control = { turn: 0, tilt: 0, enter: 1 }; // set by the page
    const own = { x: 0, y: 0, vx: 0, vy: 0, idle: 9 }; // set by the visitor
    const pointer = new THREE.Vector2(9, 9), ray = new THREE.Raycaster();
    let held = null, seen = false, last = 0, time = 0, width = 0, height = 0;

    canvas.addEventListener('pointerdown', (e) => {
        held = { x: e.clientX, y: e.clientY, far: 0 };
        canvas.setPointerCapture(e.pointerId);
        own.vx = own.vy = 0;
    });
    canvas.addEventListener('pointermove', (e) => {
        const box = canvas.getBoundingClientRect();
        pointer.set((e.clientX - box.left) / box.width * 2 - 1, 1 - (e.clientY - box.top) / box.height * 2);
        if (!held) { if (still) draw(0); return; }
        const dx = e.clientX - held.x, dy = e.clientY - held.y;
        held.x = e.clientX; held.y = e.clientY; held.far += Math.abs(dx) + Math.abs(dy);
        own.y += dx * .009; own.x += e.pointerType === 'touch' ? 0 : dy * .007; // on a phone, up and down scrolls the page
        own.vy = dx * .5; own.vx = e.pointerType === 'touch' ? 0 : dy * .35;
        own.idle = 0;
        if (still) draw(0);
    });
    const release = (e) => {
        if (held && held.far < 6 && e.type === 'pointerup') update.press?.(ray);
        held = null;
        if (e.pointerType === 'touch') pointer.set(9, 9);
    };
    for (const type of ['pointerup', 'pointercancel']) canvas.addEventListener(type, release);
    canvas.addEventListener('pointerleave', () => pointer.set(9, 9));
    canvas.addEventListener('keydown', (e) => {
        const by = { ArrowLeft: [0, -.35], ArrowRight: [0, .35], ArrowUp: [-.25, 0], ArrowDown: [.25, 0] }[e.key];
        if (!by) return;
        e.preventDefault();
        if (still) { own.x += by[0]; own.y += by[1]; draw(0); } else { own.vx += by[0] * 5; own.vy += by[1] * 5; }
        own.idle = 0;
    });

    function draw(delta) {
        const w = canvas.clientWidth, h = canvas.clientHeight;
        if (!w || !h) return;
        if (w !== width || h !== height) {
            width = w; height = h;
            renderer.setPixelRatio(Math.min(devicePixelRatio || 1, 2));
            renderer.setSize(w, h, false);
            camera.aspect = w / h;
            camera.position.set(0, .15, distance * Math.max(1, .82 / camera.aspect));
            camera.lookAt(0, 0, 0);
            camera.updateProjectionMatrix();
        }
        time += delta;
        if (!held) {
            own.idle += delta;
            own.x += own.vx * delta; own.y += own.vy * delta;
            own.vx *= Math.exp(-delta * 2.4); own.vy *= Math.exp(-delta * 2.4);
            if (own.idle > 2.5) { // back to where the page wants it, the short way round
                const home = Math.round(own.y / (Math.PI * 2)) * Math.PI * 2, t = 1 - Math.exp(-delta * 1.4);
                own.y += (home - own.y) * t; own.x += (0 - own.x) * t;
            }
        }
        const lean = pointer.x < 2 && !held ? 1 : 0;
        object.rotation.set(control.tilt + own.x + Math.sin(time * .9) * .035 - lean * pointer.y * .07, control.turn + own.y + Math.sin(time * .7) * .06 + lean * pointer.x * .1, Math.sin(time * .55) * .012);
        object.position.y = Math.sin(time * 1.1) * .06 - (1 - control.enter) * 1.4;
        object.scale.setScalar(mix(.7, 1, control.enter));
        const flat = Math.abs(Math.cos(object.rotation.y));
        shadow.scale.set(mix(1.1, 4.2, flat), 1.5, 1);
        shadow.material.opacity = (.8 - object.position.y * 2) * control.enter;
        object.updateMatrixWorld();
        ray.setFromCamera(pointer, camera);
        update(delta, time, ray, control);
        renderer.render(scene, camera);
    }
    function frame(now) {
        if (!seen) return;
        draw(Math.min(.05, (now - last) / 1000));
        last = now;
        requestAnimationFrame(frame);
    }
    new IntersectionObserver(([entry]) => {
        const was = seen;
        seen = entry.isIntersecting;
        if (seen && still) draw(0);
        else if (seen && !was) { last = performance.now(); requestAnimationFrame(frame); }
    }, { rootMargin: '80px' }).observe(canvas);
    if (still) addEventListener('resize', () => draw(0));
    draw(0);
    return control;
}

function rounded(w, h, r) {
    const s = new THREE.Shape(), x = -w / 2, y = -h / 2;
    s.moveTo(x + r, y); s.lineTo(x + w - r, y); s.absarc(x + w - r, y + r, r, -Math.PI / 2, 0);
    s.lineTo(x + w, y + h - r); s.absarc(x + w - r, y + h - r, r, 0, Math.PI / 2);
    s.lineTo(x + r, y + h); s.absarc(x + r, y + h - r, r, Math.PI / 2, Math.PI);
    s.lineTo(x, y + r); s.absarc(x + r, y + r, r, Math.PI, Math.PI * 1.5);
    return s;
}

const DIGITS = { 8: '01110100011000101110100011000101110', 4: '00010001100101010010111110001000010' };

/** The example session as a solid card: dots and bars stand out of the front, the fixes are on the back. */
export async function scoreCard(canvas) {
    await Promise.all(['500 40px Poppins', '600 40px Poppins', 'italic 700 40px "Barlow Condensed"'].map((f) => document.fonts.load(f)));
    const W = 3.3, H = 4.1, D = .3, PX = 320;
    const print = (paint) => {
        const c = document.createElement('canvas');
        c.width = W * PX; c.height = H * PX;
        const g = c.getContext('2d');
        const light = g.createRadialGradient(c.width * .04, 0, 0, c.width * .04, 0, c.height * 1.02);
        for (const [at, color] of [[0, '#7394AC'], [.34, '#2B6482'], [.62, '#1A435A'], [1, '#101820']]) light.addColorStop(at, color);
        g.fillStyle = light;
        g.fillRect(0, 0, c.width, c.height);
        g.fillStyle = '#F0F5F7';
        paint(g, c);
        const t = new THREE.CanvasTexture(c);
        t.colorSpace = THREE.SRGBColorSpace;
        t.anisotropy = 8;
        // The front is the shape's own x and y, so the picture is placed by them.
        t.repeat.set(1 / W, 1 / H);
        t.offset.set(.5, .5);
        return t;
    };
    const m = .32 * PX;
    const text = (g, s, x, y, font, align = 'left') => { g.font = font; g.textAlign = align; g.fillText(s, x, y); };
    const front = print((g, c) => {
        text(g, 'Boxing', m, .56 * PX, '500 56px Poppins');
        text(g, 'Example session', c.width - m, .56 * PX, '500 56px Poppins', 'right');
        text(g, 'Technique', m, 2.87 * PX, '500 60px Poppins'); text(g, '94', c.width - m, 2.87 * PX, '600 76px Poppins', 'right');
        text(g, 'Balance', m, 3.5 * PX, '500 60px Poppins'); text(g, '69', c.width - m, 3.5 * PX, '600 76px Poppins', 'right');
    });
    const reverse = print((g, c) => {
        text(g, 'What to work on', m, .56 * PX, '500 56px Poppins');
        text(g, 'Jab', c.width - m, .56 * PX, '500 56px Poppins', 'right');
        [['19×', 'Punch not', 'fully extended.'], ['16×', 'Stance too narrow.', 'Widen your feet.']].forEach(([n, a, b], i) => {
            const y = (1.5 + i * 1.5) * PX;
            text(g, n, m, y, 'italic 700 200px "Barlow Condensed"');
            text(g, a, m, y + 100, '500 62px Poppins'); text(g, b, m, y + 180, '500 62px Poppins');
        });
    });

    return stage(canvas, (card) => {
        const shape = rounded(W, H, .14);
        const slab = new THREE.ExtrudeGeometry(shape, { depth: D - .06, bevelEnabled: true, bevelThickness: .03, bevelSize: .03, bevelOffset: -.03, bevelSegments: 4, curveSegments: 10 }).translate(0, 0, -(D - .06) / 2);
        const gloss = (map) => new THREE.MeshPhysicalMaterial({ map, roughness: .38, clearcoat: 1, clearcoatRoughness: .08, envMapIntensity: .55 });
        const edge = new THREE.MeshPhysicalMaterial({ color: STEEL, metalness: .65, roughness: .25, clearcoat: 1 });
        const hidden = new THREE.MeshPhysicalMaterial({ color: TEAL, roughness: .4 });
        card.add(new THREE.Mesh(slab, [hidden, edge]));
        const face = new THREE.ShapeGeometry(rounded(W - .05, H - .05, .12), 12);
        const a = new THREE.Mesh(face, gloss(front)), b = new THREE.Mesh(face, gloss(reverse));
        a.position.z = D / 2 + .002;
        b.position.z = -D / 2 - .002; b.rotation.y = Math.PI;
        card.add(a, b);

        // The number: small studs, and large ones for the dots that are on.
        const step = .218, dots = [];
        [8, 4].forEach((digit, n) => [...DIGITS[digit]].forEach((on, i) => dots.push({
            x: -W / 2 + .57 + n * step * 6.05 + (i % 5) * step, y: H / 2 - 1.02 - Math.floor(i / 5) * step, on: on === '1', out: 0,
        })));
        const stud = new THREE.InstancedMesh(new THREE.SphereGeometry(1, 28, 18), new THREE.MeshPhysicalMaterial({ roughness: .22, clearcoat: 1, clearcoatRoughness: .1 }), dots.length);
        dots.forEach((d, i) => stud.setColorAt(i, new THREE.Color(d.on ? 0xffffff : 0x7394AC)));
        card.add(stud);

        const bars = [], block = new THREE.BoxGeometry(1, 1, 1), from = new THREE.Color(STEEL), to = new THREE.Color(ICE), off = new THREE.Color(SLATE);
        [94, 69].forEach((value, row) => {
            for (let i = 0; i < 10; i++) {
                const fill = Math.min(1, Math.max(0, value / 10 - i)), w = (W - .64) / 10 - .035, y = H / 2 - 3.06 - row * .63;
                const left = -W / 2 + .32 + i * (w + .035);
                if (fill < 1) bars.push({ x: left + w * (fill + 1) / 2, y, w: w * (1 - fill), z: .02, color: off, i, row });
                if (fill > 0) bars.push({ x: left + w * fill / 2, y, w: w * fill, z: .1, color: from.clone().lerp(to, i / 9), i, row });
            }
        });
        const bar = new THREE.InstancedMesh(block, new THREE.MeshPhysicalMaterial({ roughness: .3, clearcoat: .8 }), bars.length);
        bars.forEach((s, i) => bar.setColorAt(i, s.color));
        card.add(bar);

        const place = new THREE.Matrix4(), plane = new THREE.Plane(), local = new THREE.Vector3(), normal = new THREE.Vector3(), size = new THREE.Vector3(), at = new THREE.Vector3(), none = new THREE.Quaternion();
        let wave = 9;
        const update = (delta, time, ray, { enter }) => {
            // Dots rise under the pointer, and a slow wave runs over them all the time.
            normal.set(0, 0, 1).transformDirection(card.matrixWorld);
            plane.setFromNormalAndCoplanarPoint(normal, at.set(0, 0, D / 2).applyMatrix4(card.matrixWorld));
            const over = normal.z > .1 && ray.ray.origin.z > 0 && ray.ray.intersectPlane(plane, local);
            if (over) card.worldToLocal(local);
            wave += delta;
            dots.forEach((d, i) => {
                const near = over ? Math.exp(-(((d.x - local.x) ** 2 + (d.y - local.y) ** 2) / .1)) : 0;
                const pulse = Math.exp(-(((Math.hypot(d.x - (update.x || 0), d.y - (update.y || 0)) - wave * 2.6) / .25) ** 2)) * (wave < 2 ? 1 : 0);
                const drift = still ? 0 : .5 + .5 * Math.sin(time * 1.8 - d.x * 2.2 + d.y * 1.4);
                d.out += (near * .16 + pulse * .22 + drift * (d.on ? .035 : .01) - d.out) * (delta ? 1 - Math.exp(-delta * 12) : 1);
                const born = Math.min(1, Math.max(0, enter * 2.2 - .3 - (i % 35) * .02)), r = (d.on ? .094 : .026) * (born + near * .12);
                stud.setMatrixAt(i, place.compose(at.set(d.x, d.y, D / 2 + d.out), none, size.set(r, r, (d.on ? .07 : .02) * born + 1e-4)));
            });
            stud.instanceMatrix.needsUpdate = true;
            bars.forEach((s, i) => {
                const born = Math.min(1, Math.max(0, enter * 2.6 - .8 - s.i * .08)), glow = still || s.z < .05 ? 0 : .03 * Math.max(0, Math.sin(time * 2 - s.i * .55 - s.row));
                bar.setMatrixAt(i, place.compose(at.set(s.x, s.y, D / 2 + (s.z * born + glow) / 2), none, size.set(s.w, .1, s.z * born + glow + 1e-3)));
            });
            bar.instanceMatrix.needsUpdate = true;
        };
        update.press = (ray) => {
            const hit = ray.ray.intersectPlane(plane, new THREE.Vector3());
            if (!hit) return;
            card.worldToLocal(hit);
            update.x = hit.x; update.y = hit.y; wave = 0;
        };
        return update;
    }, { distance: 11.2, shadowAt: -2.45 });
}

// Balls are smooth spheres; their panels are drawn from the position on the sphere.
function ball(radius, paint) {
    const material = new THREE.MeshPhysicalMaterial({ color: 0xffffff, roughness: .42, clearcoat: .5, clearcoatRoughness: .3 });
    material.onBeforeCompile = (shader) => {
        shader.vertexShader = shader.vertexShader.replace('#include <common>', '#include <common>\nvarying vec3 vSpot;').replace('#include <begin_vertex>', '#include <begin_vertex>\nvSpot = position;');
        shader.fragmentShader = shader.fragmentShader.replace('#include <common>', '#include <common>\nvarying vec3 vSpot;')
            .replace('#include <map_fragment>', `vec3 spot = normalize(vSpot); vec3 ink = vec3(.0052, .0091, .0144), blue = vec3(.0103, .0561, .1022);\n${paint}`);
    };
    material.customProgramCacheKey = () => paint;
    return new THREE.Mesh(new THREE.SphereGeometry(radius, 64, 48), material);
}
const FOOTBALL = /* glsl */`
    float g = 1.618034, best = -1., second = -1.; vec3 a = abs(spot);
    vec3 v[3]; v[0] = vec3(0., 1., g); v[1] = vec3(1., g, 0.); v[2] = vec3(g, 0., 1.);
    float patchy = max(dot(a, v[0]), max(dot(a, v[1]), dot(a, v[2]))) / length(v[0]);
    vec3 f[4]; f[0] = vec3(1.); f[1] = vec3(1. / g, 0., g); f[2] = vec3(0., g, 1. / g); f[3] = vec3(g, 1. / g, 0.);
    for (int i = 0; i < 4; i++) {
        for (int k = 0; k < 8; k++) {
            vec3 s = vec3((k & 1) == 0 ? 1. : -1., (k & 2) == 0 ? 1. : -1., (k & 4) == 0 ? 1. : -1.);
            if ((f[i].x == 0. && s.x < 0.) || (f[i].y == 0. && s.y < 0.) || (f[i].z == 0. && s.z < 0.)) continue;
            float d = dot(spot, normalize(f[i] * s));
            if (d > best) { second = best; best = d; } else if (d > second) second = d;
        }
    }
    float w = fwidth(patchy) + .002;
    diffuseColor.rgb = mix(diffuseColor.rgb, ink, max(smoothstep(.937 - w, .937 + w, patchy), 1. - smoothstep(.014, .024, best - second)));`;
const VOLLEYBALL = /* glsl */`
    vec3 a = abs(spot); float across, end;
    if (a.x > a.y && a.x > a.z) { across = spot.y / a.x; end = a.z / a.x; }
    else if (a.y > a.z) { across = spot.z / a.y; end = a.x / a.y; }
    else { across = spot.x / a.z; end = a.y / a.z; }
    float turn = atan(across) / .7854, seam = min(min(abs(abs(turn) - .333), 1. - abs(turn)), 1. - atan(end) / .7854);
    diffuseColor.rgb = mix(diffuseColor.rgb, vec3(.33, .53, .66), step(.333, abs(turn)) * .55);
    diffuseColor.rgb = mix(blue, diffuseColor.rgb, smoothstep(.02, .045, seam));`;

/** The logo as an object: four tiles, each with its sport's real ball, and the football in the middle. */
export function emblem(canvas) {
    return stage(canvas, (logo) => {
        const tile = (sx, sy, color, corners) => {
            // Rounded corners like the drawn mark, and a round bite for the football.
            const s = new THREE.Shape(), near = .16, far = 1.92, r = .85, bite = .93;
            const [outer, right, top] = corners, start = Math.sqrt(bite * bite - near * near);
            s.moveTo(start, near);
            if (right) { s.lineTo(far - r, near); s.absarc(far - r, near + r, r, -Math.PI / 2, 0); } else s.lineTo(far, near);
            if (outer) { s.lineTo(far, far - r); s.absarc(far - r, far - r, r, 0, Math.PI / 2); } else s.lineTo(far, far);
            if (top) { s.lineTo(near + r, far); s.absarc(near + r, far - r, r, Math.PI / 2, Math.PI); } else s.lineTo(near, far);
            s.lineTo(near, start);
            const from = Math.atan2(start, near), to = Math.atan2(near, start);
            s.absarc(0, 0, bite, from, to, true);
            const g = new THREE.ExtrudeGeometry(s, { depth: .3, bevelEnabled: true, bevelThickness: .06, bevelSize: .05, bevelOffset: -.05, bevelSegments: 5, curveSegments: 24 });
            const mesh = new THREE.Mesh(g, new THREE.MeshPhysicalMaterial({ color, roughness: .32, clearcoat: 1, clearcoatRoughness: .12, side: THREE.DoubleSide }));
            mesh.position.z = -.3;
            mesh.scale.set(sx, sy, 1);
            const group = new THREE.Group();
            group.add(mesh);
            logo.add(group);
            return group;
        };
        const pieces = [];
        const add = (group, thing, x, y, z = .36) => { thing.position.set(x, y, z); group.add(thing); pieces.push({ group, thing, z, up: 0, hop: 9, spin: 0 }); };
        const white = new THREE.MeshPhysicalMaterial({ color: FROST, roughness: .4, clearcoat: .6, side: THREE.DoubleSide });

        add(tile(-1, 1, 0x2B6482, [true]), ball(.42, VOLLEYBALL), -1.12, 1.14);

        const shuttle = new THREE.Group(), feather = new THREE.Shape();
        feather.moveTo(-.02, 0); feather.lineTo(-.085, .5); feather.quadraticCurveTo(0, .66, .085, .5); feather.lineTo(.02, 0);
        for (let i = 0; i < 14; i++) {
            const f = new THREE.Mesh(new THREE.ShapeGeometry(feather, 6), white), holder = new THREE.Group();
            f.position.z = .12; f.rotation.x = .38; f.rotation.y = .25;
            holder.rotation.y = i / 14 * Math.PI * 2;
            holder.add(f);
            shuttle.add(holder);
        }
        const mistMaterial = new THREE.MeshPhysicalMaterial({ color: MIST, roughness: .4 });
        const cork = new THREE.Mesh(new THREE.SphereGeometry(.15, 32, 20, 0, Math.PI * 2, Math.PI / 2, Math.PI / 2), white), collar = new THREE.Mesh(new THREE.CylinderGeometry(.155, .15, .1, 32), mistMaterial);
        cork.position.y = -.08; collar.position.y = -.03;
        const rings = [.2, .36].map((y) => { const t = new THREE.Mesh(new THREE.TorusGeometry(.12 + y * .4, .008, 8, 40).rotateX(Math.PI / 2), mistMaterial); t.position.y = y; return t; });
        shuttle.add(cork, collar, ...rings);
        shuttle.children.forEach((child) => { child.position.y -= .18; });
        const shuttleHolder = new THREE.Group();
        shuttleHolder.add(shuttle); shuttleHolder.rotation.set(.25, 0, -.35);
        add(tile(1, 1, 0x4987A4, [false, true]), shuttleHolder, 1.14, 1.12, .5);

        const bat = new THREE.Group(), blade = new THREE.CylinderGeometry(.36, .36, .06, 48).rotateX(Math.PI / 2);
        const rubber = new THREE.Mesh(new THREE.CylinderGeometry(.35, .35, .02, 48).rotateX(Math.PI / 2), new THREE.MeshPhysicalMaterial({ color: 0x7FB2CC, roughness: .7 }));
        rubber.position.z = .04;
        const rubberBack = rubber.clone(); rubberBack.position.z = -.04;
        const grip = new THREE.Mesh(new THREE.CapsuleGeometry(.075, .34, 8, 20).scale(1, 1, .8), mistMaterial);
        grip.position.y = -.5;
        const pong = new THREE.Mesh(new THREE.SphereGeometry(.1, 32, 20), white);
        pong.position.set(.3, .42, .22);
        bat.add(new THREE.Mesh(blade, white), rubber, rubberBack, grip, pong);
        bat.rotation.z = -.65;
        add(tile(-1, -1, SLATE, [true]), bat, -1.05, -1.02, .4);

        const baseball = ball(.42, ''), seam = [];
        for (let i = 0; i <= 160; i++) {
            const t = i / 160 * Math.PI * 4, A = .44, p = Math.PI / 2 - (Math.PI / 2 - A) * Math.cos(t), q = t / 2 + A * Math.sin(2 * t);
            seam.push(new THREE.Vector3(Math.sin(p) * Math.cos(q), Math.sin(p) * Math.sin(q), Math.cos(p)).multiplyScalar(.421));
        }
        const curve = new THREE.CatmullRomCurve3(seam.slice(0, -1), true), thread = new THREE.MeshPhysicalMaterial({ color: STEEL, roughness: .5 });
        baseball.add(new THREE.Mesh(new THREE.TubeGeometry(curve, 240, .0075, 6, true), thread));
        const stitches = new THREE.InstancedMesh(new THREE.CapsuleGeometry(.0075, .06, 3, 6), thread, 84), o = new THREE.Object3D();
        for (let i = 0; i < 84; i++) {
            const p = curve.getPointAt(i / 84), along = curve.getTangentAt(i / 84), out = p.clone().normalize(), side = along.clone().cross(out);
            o.position.copy(p); o.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), side.addScaledVector(along, .35).normalize()); o.updateMatrix();
            stitches.setMatrixAt(i, o.matrix);
        }
        baseball.add(stitches);
        add(tile(1, -1, 0x2B6482, [false, true]), baseball, 1.12, -1.14);

        const middle = new THREE.Group();
        logo.add(middle);
        add(middle, ball(.7, FOOTBALL), 0, 0, .1);

        const hover = (ray) => ray.intersectObjects(pieces.map((p) => p.group), true)[0];
        const update = (delta, time, ray, { enter }) => {
            const hit = ray.ray.origin.z > 0 && hover(ray);
            pieces.forEach((p, i) => {
                let over = false;
                if (hit) { let n = hit.object; while (n && n !== p.group) n = n.parent; over = n === p.group; }
                p.up += ((over ? .35 : 0) - p.up) * (delta ? 1 - Math.exp(-delta * 9) : 1);
                p.hop += delta;
                const jump = p.hop < .9 ? Math.sin(p.hop / .9 * Math.PI) * .9 : 0, away = 1 - enter;
                p.group.position.z = p.up * .6 + (still ? 0 : Math.sin(time * 1.2 + i * 1.3) * .05) + away * (1.5 + i * .7);
                p.group.position.x = Math.sign(p.thing.position.x) * away * 1.6; p.group.position.y = Math.sign(p.thing.position.y) * away * 1.2;
                p.thing.position.z = p.z + p.up + jump;
                p.spin += delta * (.45 + p.up * 6 + (p.hop < 1.4 ? 7 : 0));
                if (p.thing === bat) p.thing.rotation.set(Math.sin(p.spin * 1.6) * .3, Math.sin(p.spin) * .5, -.65);
                else if (p.thing === shuttleHolder) shuttle.rotation.y = p.spin;
                else p.thing.rotation.set(.35 + p.spin * .3, p.spin, 0);
            });
        };
        update.press = (ray) => {
            const hit = hover(ray);
            const piece = hit && pieces.find((p) => { let n = hit.object; while (n && n !== p.group) n = n.parent; return n === p.group; });
            if (piece) piece.hop = 0;
        };
        return update;
    }, { distance: 11, shadowAt: -2.3 });
}
