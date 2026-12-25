// PocketCoach AI - the athlete (landing page, sign-up, coaches page).
//
// Real joint positions (assets/poses.json, see ml_lab/scripts/export_web_poses.py) move a human body
// (athlete-body.js). It is born from points and is solid once `state.birth` is 1.
import * as THREE from '../vendor/three-0.160.0.module.min.js';
import { createBody } from './athlete-body.js?v=3';

// Joint numbers in poses.json, then the ones derived in complete().
export const J = {
    nose: 0, earL: 1, earR: 2, shoulderL: 3, shoulderR: 4, elbowL: 5, elbowR: 6, wristL: 7, wristR: 8,
    fingerL: 9, fingerR: 10, hipL: 11, hipR: 12, kneeL: 13, kneeR: 14, ankleL: 15, ankleR: 16, toeL: 17, toeR: 18,
    pelvis: 19, neck: 20, head: 21,
};
const JOINTS = 22;

// Bones as [parent, child], parents first: poses are blended along them so
// limbs keep their length instead of shrinking half way.
const TREE = [
    [19, 11], [19, 12], [19, 20], [20, 3], [20, 4], [20, 0], [20, 1], [20, 2], [20, 21],
    [3, 5], [5, 7], [7, 9], [4, 6], [6, 8], [8, 10], [11, 13], [13, 15], [15, 17], [12, 14], [14, 16], [16, 18],
];

// 19 measured joints -> 22 vectors, standing on the floor (y = 0).
function complete(raw, lift = 0) {
    const p = raw.map((v) => new THREE.Vector3(...v));
    const mid = (a, b) => p[a].clone().add(p[b]).multiplyScalar(.5);
    p[J.pelvis] = mid(J.hipL, J.hipR);
    p[J.neck] = mid(J.shoulderL, J.shoulderR);
    p[J.head] = mid(J.earL, J.earR);
    p[J.head].y += .03;
    const floor = Math.min(...p.map((v) => v.y)) - .03;
    p.forEach((v) => { v.y += lift - floor; });
    return p;
}

export function blendPose(a, b, t, out) {
    out[J.pelvis].lerpVectors(a[J.pelvis], b[J.pelvis], t);
    const da = new THREE.Vector3(), db = new THREE.Vector3();
    for (const [parent, child] of TREE) {
        da.subVectors(a[child], a[parent]);
        db.subVectors(b[child], b[parent]);
        const length = da.length() + (db.length() - da.length()) * t;
        da.normalize().lerp(db.normalize(), t).normalize().multiplyScalar(length);
        out[child].addVectors(out[parent], da);
    }
    return out;
}

// The angle the coach measures: at the elbow, in the camera's flat picture.
export function flatAngle(a, b, c) {
    const v = [a.x - b.x, a.y - b.y], w = [c.x - b.x, c.y - b.y];
    const cos = (v[0] * w[0] + v[1] * w[1]) / (Math.hypot(...v) * Math.hypot(...w) || 1);
    return Math.acos(Math.max(-1, Math.min(1, cos))) * 180 / Math.PI;
}

// 19 joints of a relaxed stance, in the order of poses.json.
const STANDING = [[0, .68, .13], [.07, .69, .02], [-.07, .69, .02], [.18, .5, 0], [-.18, .5, 0], [.25, .22, -.01], [-.25, .22, -.01], [.26, -.02, .08], [-.26, -.02, .08],
    [.25, -.1, .11], [-.25, -.1, .11], [.1, .01, 0], [-.1, .01, 0], [.13, -.41, .03], [-.13, -.41, .03], [.15, -.81, -.02], [-.15, -.81, -.02], [.18, -.87, .13], [-.18, -.87, .13]];
// The two ends of a push-up, head towards +x. Drawn by hand: hands and toes have to stay level on the floor.
const PLANK = [[.8, .45, 0], [.74, .55, -.07], [.74, .55, .07], [.55, .49, -.18], [.55, .49, .18], [.51, .26, -.24], [.51, .26, .24], [.55, .05, -.25], [.55, .05, .25],
    [.64, .02, -.25], [.64, .02, .25], [.06, .42, -.1], [.06, .42, .1], [-.34, .28, -.1], [-.34, .28, .1], [-.74, .14, -.1], [-.74, .14, .1], [-.7, .01, -.1], [-.7, .01, .1]];
const PLANK_LOW = [[.81, .1, 0], [.75, .2, -.07], [.75, .2, .07], [.55, .16, -.18], [.55, .16, .18], [.33, .19, -.36], [.33, .19, .36], [.55, -.04, -.25], [.55, -.04, .25],
    [.64, -.07, -.25], [.64, -.07, .25], [.07, .17, -.1], [.07, .17, .1], [-.33, .15, -.1], [-.33, .15, .1], [-.74, .13, -.1], [-.74, .13, .1], [-.7, .01, -.1], [-.7, .01, .1]];
// Seconds for one repetition, how far it goes towards the other position, and which that is (standing unless named).
const MOVES = {
    gym: [3.4, .95], rehabilitation: [4.4, .9], stretching: [6, .55], badminton: [3, .5, 'guard'], table_tennis: [2.2, .8, 'guard'],
    placement: [5, .7], mobility_training: [6.5, .16], home_workouts: [3.6, .92], calisthenics: [4, .05],
};

const ease = (t) => t * t * (3 - 2 * t);

export async function createAthlete(canvas, { poses: url, points } = {}) {
    const data = await (await fetch(url)).json();
    const poses = Object.fromEntries(Object.entries(data.stills)
        .map(([name, raw]) => [name, complete(raw, name === 'calisthenics' ? .35 : 0)]));
    poses.home_workouts = complete(PLANK);
    const bottom = complete(PLANK_LOW);
    { // The pull-up was filmed at an angle: both sides get the average of left and right, so the hands meet a level bar.
        const p = poses.calisthenics, middle = p[J.pelvis].x;
        p.forEach((v) => { v.x -= middle; });
        for (const name of ['ear', 'shoulder', 'elbow', 'wrist', 'finger', 'hip', 'knee', 'ankle', 'toe']) {
            const l = p[J[`${name}L`]], r = p[J[`${name}R`]];
            l.set(Math.max(.05, (l.x - r.x) / 2), (l.y + r.y) / 2, (l.z + r.z) / 2);
            r.copy(l).setX(-l.x);
        }
        for (const id of [J.nose, J.pelvis, J.neck, J.head]) p[id].x = 0;
    }
    const clip = data.boxing_clip.map((raw) => complete(raw));

    const small = Math.min(window.innerWidth, window.innerHeight) < 700;
    const renderer = new THREE.WebGLRenderer({ canvas, alpha: true, antialias: true, powerPreference: 'high-performance' });
    renderer.setClearColor(0, 0);
    const scene = new THREE.Scene();
    const camera = new THREE.PerspectiveCamera(30, 1, .1, 50);

    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.3;
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = THREE.PCFShadowMap;

    // A dark studio with soft lamps, only seen as reflections on skin and cloth.
    const studio = new THREE.Scene();
    for (const [x, y, z, w, h, color, power] of [
        [-4, 3, 3, 3, 4, 0xDDEFFB, 5], [4.5, 2, -2, 1.4, 6, 0x9CC8E4, 9], [-4.5, 2, -3, 1.2, 6, 0x9CC8E4, 7], [0, 6, 0, 5, 5, 0xB8D0DE, 1.6], [3, 1, 5, 3, 3, 0x354B60, 2],
    ]) {
        const lamp = new THREE.Mesh(new THREE.PlaneGeometry(w, h), new THREE.MeshBasicMaterial({ color: new THREE.Color(color).multiplyScalar(power), side: THREE.DoubleSide }));
        lamp.position.set(x, y, z);
        lamp.lookAt(0, 1, 0);
        studio.add(lamp);
    }
    studio.background = new THREE.Color(0x14202b);
    const pmrem = new THREE.PMREMGenerator(renderer);
    scene.environment = pmrem.fromScene(studio, .03).texture;
    pmrem.dispose();

    const lights = new THREE.Group(); // turns with the camera, so he is lit well from every side
    const key = new THREE.DirectionalLight(0xF3F8FC, 1.9), fill = new THREE.DirectionalLight(0xD3EBF9, .9), rimR = new THREE.DirectionalLight(0x8FC6E8, 4.2), rimL = new THREE.DirectionalLight(0x8FC6E8, 2.6);
    key.position.set(-2.2, 3.6, 3.2); rimR.position.set(3, 2.4, -2.6); rimL.position.set(-3.2, 1.8, -2.4);
    fill.position.set(.6, 1.6, 4);
    key.castShadow = true;
    key.shadow.mapSize.setScalar(small ? 1024 : 2048);
    Object.assign(key.shadow.camera, { left: -1.3, right: 1.3, top: 1.5, bottom: -1.3, near: 1, far: 9 });
    key.shadow.bias = -.0004;
    key.shadow.normalBias = .012;
    key.shadow.radius = small ? 4 : 7;
    for (const light of [key, fill, rimR, rimL]) { light.target.position.set(0, .95, 0); lights.add(light, light.target); }
    scene.add(lights);

    const vectors = () => Array.from({ length: JOINTS }, () => new THREE.Vector3());
    const now = vectors(), shownJoints = vectors(), from = vectors(), target = vectors(), guard = vectors();
    const human = await createBody(scene, renderer, { base: new URL('../assets/athlete/', import.meta.url).href, points: points || (small ? 16000 : 34000) });
    const uniforms = human.shared;

    // Rings on the floor, so the athlete stands somewhere.
    const ring = [];
    for (let r = 1; r <= 6; r++) {
        for (let i = 0; i < r * 44; i++) {
            const a = i / (r * 44) * Math.PI * 2;
            ring.push(Math.cos(a) * r * .32, 0, Math.sin(a) * r * .32);
        }
    }
    const floorGeometry = new THREE.BufferGeometry();
    floorGeometry.setAttribute('position', new THREE.Float32BufferAttribute(ring, 3));
    const floorMaterial = new THREE.PointsMaterial({ color: 0x4987A4, size: .011, transparent: true, opacity: 0, depthWrite: false });
    scene.add(new THREE.Points(floorGeometry, floorMaterial));

    const shade = new THREE.Mesh(new THREE.CircleGeometry(2.2, 48).rotateX(-Math.PI / 2), new THREE.ShadowMaterial({ opacity: .45 }));
    shade.material.onBeforeCompile = (shader) => { // only close to the feet
        shader.vertexShader = shader.vertexShader.replace('void main() {', 'varying vec2 vFloor;\nvoid main() {\nvFloor = position.xz;');
        shader.fragmentShader = shader.fragmentShader.replace('void main() {', 'varying vec2 vFloor;\nvoid main() {').replace('#include <tonemapping_fragment>', 'gl_FragColor.a *= 1. - smoothstep(.3, 1.1, length(vFloor));\n#include <tonemapping_fragment>');
    };
    shade.receiveShadow = true;
    scene.add(shade);

    // Something to hang from.
    const pullUpBar = new THREE.Mesh(new THREE.CylinderGeometry(.017, .017, 1.3, 20).rotateZ(Math.PI / 2), new THREE.MeshStandardMaterial({ color: 0xB8D0DE, metalness: .9, roughness: .28 }));
    pullUpBar.visible = false;
    scene.add(pullUpBar);

    // The joints the coach reads and the lines between them, drawn over the body.
    const boneMaterial = new THREE.MeshBasicMaterial({ color: 0xF0F5F7, transparent: true, opacity: 0, depthTest: false, toneMapped: false });
    const LINES = [[3, 4], [3, 5], [5, 7], [4, 6], [6, 8], [3, 11], [4, 12], [11, 12], [11, 13], [13, 15], [12, 14], [14, 16]];
    const lines = new THREE.InstancedMesh(new THREE.CylinderGeometry(.0045, .0045, 1, 6), boneMaterial, LINES.length);
    lines.frustumCulled = false;
    lines.renderOrder = 3;
    scene.add(lines);
    const along = new THREE.Vector3(), upright = new THREE.Vector3(0, 1, 0), stretch = new THREE.Matrix4(), lean = new THREE.Quaternion(), size3 = new THREE.Vector3(), centre = new THREE.Vector3();
    const jointGeometry = new THREE.BufferGeometry();
    const jointIds = [3, 4, 5, 6, 7, 8, 11, 12, 13, 14, 15, 16];
    const jointPositions = new THREE.Float32BufferAttribute(new Float32Array(jointIds.length * 3), 3);
    jointGeometry.setAttribute('position', jointPositions);
    const jointMaterial = new THREE.ShaderMaterial({
        uniforms: { uAmount: { value: 0 }, uSize: { value: 40 } }, transparent: true, depthTest: false,
        vertexShader: 'uniform float uSize, uAmount; void main() { vec4 v = modelViewMatrix * vec4(position, 1.); gl_Position = projectionMatrix * v; gl_PointSize = uSize * uAmount / -v.z; }',
        fragmentShader: 'uniform float uAmount; void main() { float d = length(gl_PointCoord - .5); float a = max(smoothstep(.2, .16, d), smoothstep(.06, .02, abs(d - .4)) * .7) * uAmount; if (a < .02) discard; gl_FragColor = vec4(vec3(.94, .96, .97) * a, a); }',
        blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneMinusSrcAlphaFactor,
    });
    const jointPoints = new THREE.Points(jointGeometry, jointMaterial);
    jointPoints.renderOrder = 4;
    jointPoints.frustumCulled = false;
    scene.add(jointPoints);

    const point = new THREE.Vector3();
    const state = {
        birth: 0, skeleton: 0, flag: 0, flagJoint: J.elbowL,
        yaw: 0, height: 1, distance: 5.2, x: 0, y: .95, // camera
        pose: 'boxer', // 'boxer' = recorded guard with jabs; 'punch' = jab at `reach`; or a still
        reach: 0,
        floor: 1, // how clearly the rings on the floor show
    };
    let seconds = 0, shown = null, changedAt = 0, width = 0, height = 0;
    let limit = small ? 1.75 : 2, slow = 0, fist = 1, gloves = null;
    let pointerX = 0, pointerY = 0, lookX = 0, lookY = 0, spin = 0, spinSpeed = 0;

    // The recorded guard, played forwards and backwards so it never jumps.
    function guardAt(time) {
        const f = (time * data.fps) % (2 * (clip.length - 1));
        const g = f < clip.length - 1 ? f : 2 * (clip.length - 1) - f;
        const i = Math.min(Math.floor(g), clip.length - 2);
        return blendPose(clip[i], clip[i + 1], g - i, guard);
    }

    // Every sport is a movement between two positions, never a statue.
    const standing = complete(STANDING), low = vectors(), moved = vectors();
    function exercise(name, time) {
        const to = poses[name];
        if (!to) return guardAt(time);
        const [seconds, depth, other] = MOVES[name] || [5, .12];
        const t = (.5 - .5 * Math.cos(time / seconds * Math.PI * 2)) * depth;
        if (name === 'home_workouts') for (let i = 0; i < JOINTS; i++) low[i].lerpVectors(to[i], bottom[i], ease(t)); // hands and feet stay where they are
        else blendPose(to, other === 'guard' ? clip[0] : standing, ease(t), low);
        return sway(low, time);
    }
    // Small shifts of weight on top, stronger the higher the joint. Hands and feet on the floor stay put.
    function sway(low, time) {
        for (let i = 0; i < JOINTS; i++) {
            const y = low[i].y, w = Math.min(1, Math.max(0, (y - .25) / 1.1));
            moved[i].copy(low[i]);
            moved[i].x += w * (.022 * Math.sin(time * 1.15) + .008 * Math.sin(time * 2.3 + i));
            moved[i].y += w * .008 * Math.sin(time * 1.7);
            moved[i].z += w * (.018 * Math.sin(time * .9 + 1) + .008 * Math.sin(time * 1.9 + i * 2));
        }
        return moved;
    }

    function pose(time) {
        if (state.pose === 'punch') return sway(blendPose(clip[0], poses.boxing, state.reach, target), time);
        if (state.pose !== 'boxer') return exercise(state.pose, time - changedAt);
        const base = guardAt(time), beat = (time % 4.2) - 2.6;
        if (beat < 0 || beat > .95) return base;
        const out = beat < .22 ? ease(beat / .22) : 1 - ease((beat - .22) / .73);
        return blendPose(base, poses.boxing, out, target);
    }

    function resize() {
        const w = canvas.clientWidth, h = canvas.clientHeight;
        if (!w || !h || (w === width && h === height)) return;
        width = w; height = h;
        const ratio = Math.min(window.devicePixelRatio || 1, limit);
        renderer.setPixelRatio(ratio);
        renderer.setSize(w, h, false);
        camera.aspect = w / h;
        human.cloud.material.uniforms.uSize.value = h * ratio * .0145;
        jointMaterial.uniforms.uSize.value = h * ratio * .105;
        floorMaterial.size = .011;
    }

    function render(delta) {
        resize();
        if (!width) return;
        seconds += delta;
        if (state.pose !== shown) {
            for (let i = 0; i < JOINTS; i++) from[i].copy(now[i]);
            changedAt = shown === null ? -9 : seconds;
            shown = state.pose;
        }
        const wanted = pose(seconds), change = delta ? Math.min(1, (seconds - changedAt) / .9) : 1; // no time passing: no blend
        if (change < 1) blendPose(from, wanted, 1 - Math.pow(1 - change, 3), now);
        else for (let i = 0; i < JOINTS; i++) now[i].copy(wanted[i]);
        const boxing = ['boxer', 'punch', 'boxing'].includes(state.pose);
        fist += ((boxing ? 1 : ['gym', 'table_tennis', 'badminton'].includes(state.pose) ? .75 : state.pose === 'calisthenics' ? .8 : .1) - fist) * (delta ? 1 - Math.exp(-delta * 5) : 1);
        if (gloves === null) gloves = boxing ? 1 : 0;
        gloves = Math.max(0, Math.min(1, gloves + (boxing ? 1 : -1) * (delta ? delta / .7 : 1)));
        human.pose(now, J, { fist, gloves, breath: Math.sin(seconds * 1.7) * .02 }, shownJoints);
        pullUpBar.visible = state.pose === 'calisthenics' && change > .55 && state.birth > .8;
        if (pullUpBar.visible) {
            const [l, r] = [shownJoints[J.fingerL], shownJoints[J.fingerR]];
            pullUpBar.position.addVectors(l, r).multiplyScalar(.5);
            pullUpBar.quaternion.setFromUnitVectors(point.set(1, 0, 0), along.subVectors(l, r).setY(0).normalize());
            pullUpBar.scale.setScalar(Math.min(1, (change - .55) * 4));
        }
        // A device that cannot keep up gets fewer pixels, not fewer frames.
        slow = delta > .024 ? slow + 1 : Math.max(0, slow - .5);
        if (slow > 45 && limit > 1) { limit = Math.max(1, limit - .35); slow = 0; width = 0; resize(); }

        lookX += (pointerX - lookX) * Math.min(1, delta * 4 || 1);
        lookY += (pointerY - lookY) * Math.min(1, delta * 4 || 1);
        spin += spinSpeed * delta;
        spinSpeed *= Math.exp(-delta * 2.5);
        const yaw = state.yaw + spin + lookX * .22, d = state.distance;
        camera.position.set(Math.sin(yaw) * d, state.height + lookY * .25, Math.cos(yaw) * d);
        camera.lookAt(0, state.y, 0);
        // Slide the picture, not the athlete, so turning keeps him in place.
        camera.setViewOffset(width, height, -state.x * width, 0, width, height);
        camera.updateProjectionMatrix();

        lights.rotation.y = yaw;
        uniforms.uTime.value = seconds;
        uniforms.uBirth.value = state.birth;
        uniforms.uSkeleton.value = state.skeleton;
        uniforms.uFlag.value.copy(shownJoints[state.flagJoint]);
        uniforms.uFlagAmount.value = state.flag;
        human.cloud.visible = state.birth < 1;
        human.body.visible = state.birth > .25;
        shade.material.opacity = .45 * Math.max(0, state.birth * 2 - 1);
        floorMaterial.opacity = .55 * state.floor * Math.max(0, Math.min(1, state.birth * 2));
        lines.visible = jointPoints.visible = state.skeleton > .01;
        if (lines.visible) {
            boneMaterial.opacity = state.skeleton * .9;
            jointMaterial.uniforms.uAmount.value = state.skeleton;
            jointIds.forEach((id, i) => jointPositions.setXYZ(i, shownJoints[id].x, shownJoints[id].y, shownJoints[id].z));
            jointPositions.needsUpdate = true;
            LINES.forEach(([a, b], i) => {
                along.subVectors(shownJoints[b], shownJoints[a]);
                centre.addVectors(shownJoints[a], shownJoints[b]).multiplyScalar(.5);
                size3.set(1, along.length(), 1);
                lines.setMatrixAt(i, stretch.compose(centre, lean.setFromUnitVectors(upright, along.normalize()), size3));
            });
            lines.instanceMatrix.needsUpdate = true;
        }
        renderer.render(scene, camera);
    }

    const api = {
        state, render, joints: shownJoints, poses,
        // Where a joint is on the canvas, in CSS pixels.
        project(id) {
            point.copy(shownJoints[id]).project(camera);
            return { x: (point.x + 1) / 2 * width, y: (1 - point.y) / 2 * height };
        },
        // Camera settings that put a part of the world (metres; left and right as seen) into a box on the canvas (pixels).
        fit(box, world) {
            const w = canvas.clientWidth, h = canvas.clientHeight;
            const scale = Math.max(40, Math.min((box.bottom - box.top) / (world.high - world.low), (box.right - box.left) / (world.right - world.left)));
            return {
                distance: h / (2 * Math.tan(camera.fov * Math.PI / 360) * scale),
                x: ((box.left + box.right) / 2 - (world.left + world.right) / 2 * scale - w / 2) / w,
                y: (world.low + world.high) / 2 + ((box.top + box.bottom) / 2 - h / 2) / scale,
            };
        },
        // How much room the present pose takes, in metres as seen from the camera.
        extent() {
            const c = Math.cos(state.yaw), s = Math.sin(state.yaw), e = { left: 0, right: 0, low: -.04, high: 0 };
            shownJoints.forEach((j) => {
                const across = j.x * c - j.z * s, near = 1 + Math.max(0, j.x * s + j.z * c) / state.distance;
                e.left = Math.min(e.left, (across - .13) * near); e.right = Math.max(e.right, (across + .13) * near);
                // Seen from the camera's height, what is nearer reaches further up and down.
                e.high = Math.max(e.high, state.height + (j.y + .17 - state.height) * near); e.low = Math.min(e.low, state.height + (j.y - .09 - state.height) * near);
            });
            return e;
        },
        // Is this spot (CSS pixels on the page) on his body?
        hit(clientX, clientY) {
            if (state.birth < .8 || !canvas.checkVisibility({ visibilityProperty: true })) return false;
            const box = canvas.getBoundingClientRect(), x = clientX - box.left, y = clientY - box.top;
            const scale = height / (2 * Math.tan(camera.fov * Math.PI / 360) * state.distance);
            return FLESH.some(([a, b, r]) => {
                const p = this.project(a), q = this.project(b), dx = q.x - p.x, dy = q.y - p.y;
                const t = Math.max(0, Math.min(1, ((x - p.x) * dx + (y - p.y) * dy) / (dx * dx + dy * dy || 1)));
                return Math.hypot(p.x + dx * t - x, p.y + dy * t - y) < r * scale;
            });
        },
        // The box around him on the canvas, in CSS pixels: joints plus the flesh around them.
        bounds() {
            const box = { left: Infinity, top: Infinity, right: -Infinity, bottom: -Infinity };
            shownJoints.forEach((joint, id) => {
                const r = id === J.head ? .15 : id === J.nose || id === J.earL || id === J.earR ? 0 : .085;
                const scale = height / (2 * Math.tan(camera.fov * Math.PI / 360) * camera.position.distanceTo(joint));
                const { x, y } = this.project(id);
                box.left = Math.min(box.left, x - r * scale); box.right = Math.max(box.right, x + r * scale);
                box.top = Math.min(box.top, y - r * scale); box.bottom = Math.max(box.bottom, y + r * scale);
            });
            return box;
        },
        elbowAngle: () => flatAngle(shownJoints[J.shoulderL], shownJoints[J.elbowL], shownJoints[J.wristL]),
        look(x, y) { pointerX = x; pointerY = y; },
        push(pixels) { const turn = pixels * .008; spin -= turn; spinSpeed = -turn * 18; },
        settle(delta) { spin += (Math.round(spin / (Math.PI * 2)) * Math.PI * 2 - spin) * Math.min(1, delta * 3); },
    };
    canvas.athlete = api; // for checks from the console
    return api;
}

// [joint, joint, radius in metres]: the parts a pointer can take hold of.
const FLESH = [[19, 20, .2], [20, 21, .13], [21, 0, .13], [3, 5, .09], [5, 7, .08], [7, 9, .09], [4, 6, .09], [6, 8, .08], [8, 10, .09],
    [11, 13, .13], [13, 15, .1], [15, 17, .09], [12, 14, .13], [14, 16, .1], [16, 18, .09]];

/** Lets the visitor take hold of him: a hand while the pointer is on him, and no text gets selected while turning. */
export function holdable(athlete, { still = false, redraw = () => {} } = {}) {
    const root = document.documentElement, hold = { active: false };
    let x = 0;
    const free = (event) => !event.target.closest?.('a, button, input, select, textarea, label, .sports, .result, .private, .coaches, .coach-list') && athlete.hit(event.clientX, event.clientY);
    addEventListener('pointerdown', (event) => {
        if (event.button || !free(event)) return;
        hold.active = true;
        x = event.clientX;
        root.classList.add('holding');
        getSelection()?.removeAllRanges();
    });
    // Selecting starts with the mouse press, so that is what has to be stopped.
    addEventListener('mousedown', (event) => { if (hold.active) event.preventDefault(); });
    addEventListener('selectstart', (event) => { if (hold.active) event.preventDefault(); });
    addEventListener('pointermove', (event) => {
        if (hold.active) {
            athlete.push(event.clientX - x);
            x = event.clientX;
            if (still) redraw();
        } else if (event.pointerType !== 'touch') {
            root.classList.toggle('can-hold', free(event));
            if (!still) athlete.look(event.clientX / innerWidth * 2 - 1, event.clientY / innerHeight * 2 - 1);
        }
    });
    for (const type of ['pointerup', 'pointercancel', 'blur']) addEventListener(type, () => { hold.active = false; root.classList.remove('holding'); });
    addEventListener('scroll', () => root.classList.remove('can-hold'), { passive: true });
    return hold;
}

/** The free space next to a heading (wide screens) or between it and the text below (phones), at the top of the page. */
export function spaceBeside(heading, copy, bar, wide) {
    const lines = [...heading.children].map((line) => line.getBoundingClientRect()), text = copy.getBoundingClientRect();
    const top = bar.getBoundingClientRect().bottom, y = scrollY, w = document.documentElement.clientWidth;
    if (wide) return { left: Math.max(text.right, ...lines.map((line) => line.right)) + 24, right: w - 24, top: top + 14, bottom: innerHeight - 20 };
    return { left: 12, right: w - 12, top: Math.max(top, lines[lines.length - 1].bottom + y) + 10, bottom: text.top + y - 14 };
}
