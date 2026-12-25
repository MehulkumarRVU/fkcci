// PocketCoach AI - the athlete's body.
//
// Loads the human built by ml_lab/scripts/build_athlete.py, moves its bones from the 22 joints of a pose and draws it.
// The same body exists twice: as a cloud of points, which is how it appears and disappears, and as a solid surface that
// takes over where the points have arrived. Once `birth` is 1 only the solid surface is left.
import * as THREE from '../vendor/three-0.160.0.module.min.js';

const TYPES = { position: Int16Array, normal: Int16Array, uv: Uint16Array, skinIndex: Uint8Array, skinWeight: Uint8Array };
const v3 = (a) => new THREE.Vector3(...a);

// When the surface at a height becomes solid; the points arrive just before.
const BIRTH = /* glsl */`
float birthAt(vec3 rest) {
    float n = fract(sin(dot(floor(rest * 90.), vec3(12.9898, 78.233, 37.719))) * 43758.5453);
    float w = sin(rest.x * 21. + rest.y * 9.) * sin(rest.z * 25. - rest.y * 17.) * .5 + .5;
    return .42 + clamp(rest.y / 1.95, 0., 1.) * .41 + (w * .7 + n * .3) * .16;
}`;

async function read(url) {
    const response = await fetch(url);
    if (!response.ok) throw new Error(`${url}: ${response.status}`);
    const buffer = await response.arrayBuffer();
    const length = new DataView(buffer).getUint32(0, true);
    const meta = JSON.parse(new TextDecoder().decode(new Uint8Array(buffer, 4, length)));
    const take = ([at, size], Type) => new Type(buffer, 4 + length + at, size);
    const parts = {};
    for (const [name, part] of Object.entries(meta.parts)) {
        const g = new THREE.BufferGeometry(), raw = take(part.position, TYPES.position);
        const position = new Float32Array(raw.length / 4 * 3);
        for (let i = 0; i < raw.length / 4; i++) for (let k = 0; k < 3; k++) position[i * 3 + k] = raw[i * 4 + k] / 32767 * meta.scale;
        g.setAttribute('position', new THREE.BufferAttribute(position, 3));
        g.setAttribute('aRaw', new THREE.BufferAttribute(raw, 4, true)); // rest position and ambient occlusion
        const normal = new THREE.BufferAttribute(take(part.normal, TYPES.normal), 4, true);
        g.setAttribute('normal', normal);
        g.setAttribute('aEdge', normal); // its fourth number: distance to the nearest hem, or where hair grows
        g.setAttribute('uv', new THREE.BufferAttribute(take(part.uv, TYPES.uv), 2, true));
        g.setAttribute('skinIndex', new THREE.BufferAttribute(take(part.skinIndex, TYPES.skinIndex), 4));
        g.setAttribute('skinWeight', new THREE.BufferAttribute(take(part.skinWeight, TYPES.skinWeight), 4, true));
        g.setIndex(new THREE.BufferAttribute(take(part.index, part.wide ? Uint32Array : Uint16Array), 1));
        parts[name] = g;
    }
    return { meta, parts };
}

// Small shapes drawn on the surface. Heights are metres; `bump` turns them into light and shade.
const RELIEF = /* glsl */`
float hash(vec3 p) { p = fract(p * .3183 + .1); p *= 17.; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float noise(vec3 x) {
    vec3 i = floor(x), f = fract(x); f = f * f * (3. - 2. * f);
    return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
               mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
float fold(vec3 p) { float n = noise(p) * .67 + noise(p * 2.1 + 7.) * .33; return 1. - abs(n * 2. - 1.); }
// 1 where a pattern with this period (metres) is large enough on screen to be drawn, 0 where it would only flicker.
float visible(float period) { return 1. - smoothstep(.22, .5, length(fwidth(vRest)) / period); }
float groove(float at, float width) { return 1. - smoothstep(0., width, abs(at)); }
// A line of thread: x across the seam, y along it.
float stitch(float x, float y) { return groove(x, .0011) * smoothstep(.25, .45, abs(fract(y / .0062) - .5) * 2. + .2) * visible(.004); }
vec3 bump(vec3 n, float h, float facing) {
    vec3 sx = dFdx(-vViewPosition), sy = dFdy(-vViewPosition), a = cross(sy, n), b = cross(n, sx);
    float det = dot(sx, a) * facing;
    return normalize(abs(det) * n - sign(det) * (dFdx(h) * a + dFdy(h) * b));
}`;

// What each part looks like, from the position on the resting body: `paint` changes diffuseColor, `relief` changes
// `h` (height) and `rough`.
const KIT = {
    skin: {
        color: 0xffffff, roughness: .52, map: 'skin.webp', normal: 'skin-normal.webp', tint: 0x6b412c,
        relief: 'rough = mix(rough, .95, smoothstep(.1, .8, vEdge)); rough *= .9 + .25 * noise(rest * 60.);',
    },
    hands: { color: 0xffffff, roughness: .55, map: 'hand.webp', normal: 'hand-normal.webp', tint: 0x6b412c, worn: -1 },
    top: {
        color: 0x4987A4, roughness: .78, sheen: true, tint: 0x4987A4, paint: /* glsl */`
            float line = .128 + .05 * smoothstep(1.2, 1.5, rest.y), body = 1. - smoothstep(1.47, 1.474, rest.y);
            float side = smoothstep(.0, .004, abs(rest.x) - line) * body;
            float pipe = (1. - smoothstep(.0015, .003, abs(abs(rest.x) - line))) * body;
            diffuseColor.rgb = mix(diffuseColor.rgb, uDeep, side);
            diffuseColor.rgb = mix(diffuseColor.rgb, uPale, pipe * .9);
            // Breathing holes in the darker panels.
            vec2 cell = fract(vec2(rest.z + rest.x, rest.y) / .0085 + vec2(0., .5) * step(.5, fract((rest.z + rest.x) / .017))) - .5;
            float hole = side * (1. - smoothstep(.16, .26, length(cell))) * visible(.0085);
            diffuseColor.rgb *= 1. - .6 * hole;
            float rib = 1. - smoothstep(.0125, .0135, vEdge * .1);
            diffuseColor.rgb = mix(diffuseColor.rgb, uDeep, rib * step(1.5, rest.y) * step(abs(rest.x), .13));
            vec2 mark = (rest.xy - vec2(.088, 1.475)) / .066 + .5;
            float print = 0.;
            if (rest.z > 0. && all(greaterThan(mark, vec2(0.))) && all(lessThan(mark, vec2(1.)))) print = texture2D(uLogo, mark).a;
            diffuseColor.rgb = mix(diffuseColor.rgb, uPale, print);`,
        relief: /* glsl */`
            vec2 pit = vec2(abs(rest.x) - .185, rest.y - 1.4);
            float away = length(vec3(pit, rest.z * .6)), round = atan(pit.y, pit.x);
            float loose = smoothstep(.0, .05, vEdge * .1);
            h += .0042 * loose * fold(vec3(round * 2.4, away * 6., rest.z * 7.)) * smoothstep(.2, .05, away);
            h += .0038 * loose * fold(vec3(rest.x * 5., rest.y * 25. + abs(rest.x) * 9., rest.z * 5.)) * smoothstep(1.36, 1.16, rest.y);
            h += .0022 * loose * fold(rest * vec3(8., 13., 8.) + 3.);
            float knit = sin((rest.x + rest.z) * 2100.) * sin(rest.y * 2100.);
            h += .00011 * knit * visible(.0038) * (1. - print) - .0007 * hole;
            h += .0004 * print;
            h -= .0007 * groove(abs(rest.x) - line, .0025) * body + .0008 * groove(vEdge * .1 - .013, .0016);
            float thread = stitch(vEdge * .1 - .0165, rest.x + rest.z + rest.y) + stitch(abs(rest.x) - line - .005, rest.y) * body;
            h += .0006 * thread;
            diffuseColor.rgb = mix(diffuseColor.rgb, uSky, thread * .35);`,
    },
    shorts: {
        color: 0x1d2c39, roughness: .6, sheen: true, side: THREE.DoubleSide, tint: 0x354B60, paint: /* glsl */`
            float leg = abs(rest.x) - .1, band = smoothstep(1.112, 1.114, rest.y);
            float across = rest.z + .012 + .1 * (rest.y - 1.), stripe = (1. - smoothstep(.013, .0145, abs(across))) * step(.05, leg);
            diffuseColor.rgb = mix(diffuseColor.rgb, uPale, stripe);
            diffuseColor.rgb = mix(diffuseColor.rgb, uSteel, band);`,
        relief: /* glsl */`
            float drop = smoothstep(1.1, .85, rest.y), turned = atan(rest.z, abs(rest.x) - .12);
            h += .0065 * (1. - band) * fold(vec3(turned * 2.2 + step(0., rest.x) * 9., rest.y * 4.5, 1.)) * (.35 + .65 * drop);
            h += .0022 * (1. - band) * fold(vec3(rest.x * 12., rest.y * 30. - abs(rest.x) * 34., rest.z * 6.)) * smoothstep(.2, .06, length(vec2(abs(rest.x) - .05, rest.y - .95)));
            h += .0011 * band * sin(turned * 330.) * visible(.004) - .0012 * groove(rest.y - 1.113, .002);
            h += .00007 * sin((rest.y + rest.x + rest.z) * 2400.) * visible(.0034);
            float thread = stitch(rest.y - 1.108, turned * .13) + stitch(rest.y - 1.104, turned * .13) + stitch(abs(across) - .0165, rest.y) * step(.05, leg) + stitch(vEdge * .1 - .018, turned * .13) * step(rest.y, .95);
            h += .0005 * thread;
            diffuseColor.rgb = mix(diffuseColor.rgb, uSky, thread * .4);
            rough += .2 * band;`,
    },
    bands: {
        color: 0xDDE8EE, roughness: .95, tint: 0xB8D0DE, worn: -1,
        paint: 'float trim = groove(vEdge * .1 - .013, .003); diffuseColor.rgb = mix(diffuseColor.rgb, uSteel, trim);',
        relief: 'h += .0003 * sin((abs(rest.x) * .72 - rest.y * .69) * 1500.) * visible(.0042) + .0003 * noise(rest * 900.) * visible(.002);',
    },
    gloves: {
        color: 0x2f7396, roughness: .36, tint: 0x4987A4, worn: 1, coat: true, paint: /* glsl */`
            // Measured from the wrist, in metres: x to the thumb, y to the knuckles, z out of the back of the hand.
            vec3 local = vec3((vUvw.x - .5) * .2, vUvw.y * .32 - .12, vEdge * .1);
            float cuff = 1. - smoothstep(-.012, -.0105, local.y), strap = (1. - smoothstep(.0185, .0195, abs(local.y + .05))) * cuff;
            float palm = smoothstep(.004, .0055, -local.z - .012) * (1. - cuff);
            diffuseColor.rgb = mix(diffuseColor.rgb, uDeep, palm);
            diffuseColor.rgb = mix(diffuseColor.rgb, uDeep * .8, cuff);
            diffuseColor.rgb = mix(diffuseColor.rgb, uPale, strap);
            float trimmed = groove(local.y + .099, .0035);
            diffuseColor.rgb = mix(diffuseColor.rgb, uPale, trimmed);
            vec2 mark = vec2(rest.x > 0. ? local.x : -local.x, local.y - .062) / .062 + .5;
            float print = 0.;
            if (local.z > .02 && all(greaterThan(mark, vec2(0.))) && all(lessThan(mark, vec2(1.)))) print = texture2D(uLogo, mark).a;
            diffuseColor.rgb = mix(diffuseColor.rgb, uPale, print);`,
        relief: /* glsl */`
            float seam = groove(local.z + .017, .003) * (1. - cuff) + groove(local.y + .011, .003) + groove(abs(local.y + .05) - .019, .002);
            h -= .0014 * min(1., seam);
            h += .00035 * noise(rest * 480.) * visible(.003) + .0011 * fold(rest * vec3(30., 30., 30.)) * (1. - strap) * smoothstep(.09, .0, local.y);
            float thread = stitch(abs(local.z + .017) - .0052, local.y + local.x) * (1. - cuff) + stitch(abs(local.y + .05) - .0155, local.x + local.z) * cuff;
            h += .0005 * thread;
            diffuseColor.rgb = mix(diffuseColor.rgb, mix(uPale, uDeep, strap), thread * .75);
            rough = mix(rough, .8, strap); rough += .12 * noise(rest * 35.);`,
    },
    socks: {
        color: 0xE6EEF3, roughness: .95, tint: 0xB8D0DE, paint: 'diffuseColor.rgb = mix(diffuseColor.rgb, uSteel, step(abs(rest.y - .2), .006) + step(abs(rest.y - .22), .006));',
        relief: 'float ankle = atan(rest.z + .03, abs(rest.x) - .2); h += .0008 * sin(ankle * 46.) * visible(.005) + .003 * fold(vec3(ankle, rest.y * 45., 1.)) * smoothstep(.17, .11, rest.y);',
    },
    shoes: {
        color: 0x22506B, roughness: .6, tint: 0x4987A4, paint: /* glsl */`
            float sole = 1. - smoothstep(.0135, .015, rest.y + .06 * clamp(rest.z - .1, 0., .2));
            diffuseColor.rgb = mix(diffuseColor.rgb, uPale, sole);
            float across = abs(rest.x) - .207, lace = step(abs(across), .021) * step(.055, rest.z) * step(rest.z, .15) * step(.03, rest.y);
            float cord = smoothstep(.35, .75, sin((rest.z + abs(across) * .25) * 440.));
            float cap = smoothstep(.176, .178, rest.z + .5 * across * across * 20.) * (1. - sole), heel = (1. - smoothstep(-.03, -.028, rest.z)) * (1. - sole);
            diffuseColor.rgb = mix(diffuseColor.rgb, uDeep * .75, max(cap, heel) * .8);
            diffuseColor.rgb = mix(diffuseColor.rgb, uInk, lace * .55);
            diffuseColor.rgb = mix(diffuseColor.rgb, uPale, lace * cord);`,
        relief: /* glsl */`
            float mesh = sin((rest.x + rest.z) * 1050.) * sin((rest.y * 1.2 + rest.z - rest.x) * 1050.);
            h += .0004 * mesh * visible(.006) * (1. - sole) * (1. - max(cap, max(heel, lace)));
            h += .0022 * lace * cord - .001 * sole * groove(rest.y + .004, .0022) - .0008 * groove(rest.y + .06 * clamp(rest.z - .1, 0., .2) - .0142, .002);
            h += .0006 * max(cap, heel);
            rough = mix(rough, .4, max(cap, heel));`,
    },
    eyes: { color: 0xffffff, roughness: .12, map: 'eye.webp', tint: 0xF0F5F7, cut: true },
    brows: { color: 0x0c0a09, roughness: .9, map: 'brow.webp', tint: 0x101820, cut: true },
    lashes: { color: 0x0c0a09, roughness: .9, map: 'lash.webp', tint: 0x101820, cut: true },
};
export async function createBody(scene, renderer, { base, points }) {
    const loader = new THREE.TextureLoader();
    const texture = async (name, srgb = true) => {
        const t = await loader.loadAsync(base + name);
        if (srgb) t.colorSpace = THREE.SRGBColorSpace;
        t.flipY = true;
        t.anisotropy = Math.min(8, renderer.capabilities.getMaxAnisotropy());
        return t;
    };
    const pictures = Object.values(KIT).flatMap((look) => [[look.map, true], [look.normal, false]]).filter(([name]) => name);
    const [{ meta, parts }, logo, ...maps] = await Promise.all([
        read(base + 'athlete.bin'), texture('mark.webp'), ...pictures.map(([name, srgb]) => texture(name, srgb))]);
    const map = Object.fromEntries(pictures.map(([name], i) => [name, maps[i]]));

    // ---- skeleton: every bone turns around its resting head ----
    const rest = Object.fromEntries(Object.entries(meta.rest).map(([n, a]) => [n, v3(a)]));
    const tail = Object.fromEntries(Object.entries(meta.tail).map(([n, a]) => [n, v3(a)]));
    const bones = meta.bones.map((name) => { const b = new THREE.Bone(); b.name = name; b.matrixAutoUpdate = false; b.matrixWorldAutoUpdate = false; return b; });
    const skeleton = new THREE.Skeleton(bones, meta.bones.map((name) => {
        const p = rest[name.replace('_far', '')];
        return new THREE.Matrix4().makeTranslation(-p.x, -p.y, -p.z);
    }));
    skeleton.computeBoneTexture();
    const turn = Object.fromEntries(meta.bones.map((n) => [n, new THREE.Quaternion()]));
    const at = Object.fromEntries(meta.bones.map((n) => [n, new THREE.Vector3()]));

    // ---- surfaces ----
    const shared = {
        uBirth: { value: 0 }, uSkeleton: { value: 0 }, uFlag: { value: new THREE.Vector3() }, uFlagAmount: { value: 0 }, uTime: { value: 0 }, uGloves: { value: 1 },
        uDeep: { value: new THREE.Color(0x1A435A) }, uPale: { value: new THREE.Color(0xE4EFF5) }, uSteel: { value: new THREE.Color(0x4987A4) },
        uInk: { value: new THREE.Color(0x101820) }, uSky: { value: new THREE.Color(0xB8D9EC) }, uLogo: { value: logo },
    };
    const body = new THREE.Group();
    const meshes = {};
    for (const [name, look] of Object.entries(KIT)) {
        const material = new THREE.MeshPhysicalMaterial({
            color: look.color, roughness: look.roughness, map: look.map ? map[look.map] : null, side: look.side || THREE.FrontSide,
            normalMap: look.normal ? map[look.normal] : null, transparent: false, alphaTest: look.cut && name !== 'eyes' ? .35 : 0,
        });
        if (look.sheen) { material.sheen = .6; material.sheenRoughness = .5; material.sheenColor = new THREE.Color(0x7394AC); }
        if (look.coat) { material.clearcoat = .45; material.clearcoatRoughness = .3; }
        if (name === 'skin' || name === 'hands') { material.specularIntensity = .75; material.sheen = .35; material.sheenRoughness = .4; material.sheenColor = new THREE.Color(0x9c5a3c); }
        material.onBeforeCompile = (shader) => {
            Object.assign(shader.uniforms, shared);
            shader.vertexShader = shader.vertexShader
                .replace('#include <common>', '#include <common>\nattribute vec4 aRaw, aEdge; varying vec3 vRest, vPlace; varying float vAo, vEdge; varying vec2 vUvw;')
                .replace('#include <project_vertex>', '#include <project_vertex>\nvRest = aRaw.xyz * 2.; vAo = aRaw.w; vEdge = aEdge.w; vUvw = uv; vPlace = (modelMatrix * vec4(transformed, 1.)).xyz;');
            shader.fragmentShader = shader.fragmentShader
                .replace('#include <common>', `#include <common>
                    uniform float uBirth, uSkeleton, uFlagAmount, uTime, uGloves; uniform vec3 uFlag, uDeep, uPale, uSteel, uInk, uSky; uniform sampler2D uLogo;
                    varying vec3 vRest, vPlace; varying float vAo, vEdge; varying vec2 vUvw;
                    ${BIRTH}`)
                .replace('#include <normal_pars_fragment>', `#include <normal_pars_fragment>\n${RELIEF}`)
                .replace('#include <map_fragment>', `#include <map_fragment>
                    vec3 rest = vRest;
                    float solid = uBirth - birthAt(rest);
                    if (solid < 0.) discard;
                    float h = 0., rough = 1.;
                    ${look.worn === 1 ? 'if (vUvw.y > uGloves * 1.02) discard;' : ''}
                    ${look.paint || ''}
                    ${look.relief || ''}`)
                .replace('#include <roughnessmap_fragment>', '#include <roughnessmap_fragment>\nroughnessFactor = clamp(roughnessFactor * rough, .05, 1.);')
                .replace('#include <normal_fragment_maps>', `#include <normal_fragment_maps>
                    ${look.relief ? 'normal = bump(normal, h, faceDirection);' : ''}`)
                .replace('#include <aomap_fragment>', `
                    float ao = clamp(vAo * 1.15, 0., 1.);
                    reflectedLight.indirectDiffuse *= ao;
                    reflectedLight.indirectSpecular *= ao * ao;
                    reflectedLight.directDiffuse *= mix(.45, 1., ao);
                    reflectedLight.directSpecular *= mix(.2, 1., ao);`)
                .replace('#include <opaque_fragment>', `
                    float facing = clamp(dot(normal, normalize(vViewPosition)), 0., 1.);
                    float flagged = uFlagAmount * exp(-pow(distance(vPlace, uFlag) / .17, 2.));
                    outgoingLight = mix(outgoingLight, vec3(.9, .16, .1) * (.35 + .65 * facing), clamp(flagged, 0., 1.) * .75);
                    outgoingLight = mix(outgoingLight, uDeep * (.1 + .22 * facing) + uSky * pow(1. - facing, 2.6) * .8, uSkeleton * .72 * (1. - clamp(flagged, 0., 1.)));
                    outgoingLight += uSky * (1. - smoothstep(0., .035, solid)) * step(uBirth, .999) * .7;
                    #include <opaque_fragment>`);
        };
        material.customProgramCacheKey = () => `athlete-${name}`;
        const mesh = new THREE.SkinnedMesh(parts[name], material);
        mesh.bind(skeleton, new THREE.Matrix4());
        mesh.frustumCulled = false;
        mesh.castShadow = !look.cut;
        mesh.receiveShadow = true;
        meshes[name] = mesh;
        body.add(mesh);
    }
    scene.add(body);

    const cloud = createCloud(parts, skeleton, shared, points);
    scene.add(cloud);

    // ---- pose ----
    const L = {}; // the resting landmarks, named like the pose's joints
    for (const [s, k] of [['l', 'L'], ['r', 'R']]) {
        L[`shoulder${k}`] = rest[`upperarm_${s}`]; L[`elbow${k}`] = rest[`lowerarm_${s}`]; L[`wrist${k}`] = rest[`hand_${s}`];
        L[`finger${k}`] = tail[`index_01_${s}`]; L[`hip${k}`] = rest[`thigh_${s}`]; L[`knee${k}`] = rest[`calf_${s}`];
        L[`ankle${k}`] = rest[`foot_${s}`]; L[`toe${k}`] = tail[`ball_${s}`];
    }
    const mid = (a, b) => a.clone().add(b).multiplyScalar(.5);
    L.pelvis = mid(L.hipL, L.hipR); L.neck = mid(L.shoulderL, L.shoulderR);
    const ear = v3(meta.landmarks.ear), nose = v3(meta.landmarks.nose), ears = new THREE.Vector3(0, ear.y, ear.z);

    const m = new THREE.Matrix4(), X = new THREE.Vector3(), Y = new THREE.Vector3(), Z = new THREE.Vector3();
    const basis = (right, up, out) => { // right is kept, up is made square to it
        X.copy(right).normalize(); Z.crossVectors(X, up).normalize(); Y.crossVectors(Z, X);
        return out.setFromRotationMatrix(m.makeBasis(X, Y, Z));
    };
    const back = (right, up) => basis(right, up, new THREE.Quaternion()).invert();
    const torsoBack = back(new THREE.Vector3(1, 0, 0), L.neck.clone().sub(L.pelvis));
    const headBack = back(new THREE.Vector3(1, 0, 0), new THREE.Vector3(1, 0, 0).cross(nose.clone().sub(ears)).negate());

    const a = new THREE.Vector3(), b = new THREE.Vector3(), c = new THREE.Vector3(), d = new THREE.Vector3();
    const q = new THREE.Quaternion(), pelvisTurn = new THREE.Quaternion(), chestTurn = new THREE.Quaternion(), headTurn = new THREE.Quaternion();
    const smooth = (e0, e1, x) => { const t = Math.min(1, Math.max(0, (x - e0) / (e1 - e0))); return t * t * (3 - 2 * t); };
    const place = (name, parent) => at[name].copy(rest[name]).sub(rest[parent]).applyQuaternion(turn[parent]).add(at[parent]);

    // Turns `name` so that its resting direction points along `wanted`, by the shortest way from its parent.
    function aim(name, parentTurn, from, wanted, amount = 1) {
        a.copy(from).normalize().applyQuaternion(parentTurn);
        b.copy(wanted).normalize();
        q.setFromUnitVectors(a, b);
        if (amount < 1) q.slerp(new THREE.Quaternion(), 1 - amount);
        return turn[name].copy(q).multiply(parentTurn);
    }
    // Upper arm or thigh, with the turn along its length that lets the elbow or knee bend the right way.
    function limb(upper, lower, parent, r, p) {
        const [r0, r1, r2] = r, [p0, p1, p2] = p, u = c.subVectors(p1, p0).normalize().clone(), f = d.subVectors(p2, p1).normalize().clone();
        aim(upper, turn[parent], r1.clone().sub(r0), u);
        const hinge = r1.clone().sub(r0).cross(r2.clone().sub(r1)).normalize().applyQuaternion(turn[upper]);
        const wanted = u.clone().cross(f), bend = wanted.length();
        wanted.normalize();
        let angle = Math.atan2(hinge.clone().cross(wanted).dot(u), hinge.dot(wanted));
        angle = Math.max(-1.7, Math.min(1.7, angle)) * smooth(.12, .55, bend);
        turn[`${upper}_far`].setFromAxisAngle(u, angle).multiply(turn[upper]);
        aim(lower, turn[`${upper}_far`], r2.clone().sub(r1), f);
    }
    const FINGERS = ['index', 'middle', 'ring', 'pinky'];
    const curlAxis = {}, handBack = { l: v3(meta.backOfHand.l), r: v3(meta.backOfHand.r) };
    for (const s of 'lr') {
        const across = rest[`pinky_01_${s}`].clone().sub(rest[`index_01_${s}`]).normalize();
        const first = tail[`middle_01_${s}`].clone().sub(rest[`middle_01_${s}`]).normalize(), last = tail[`middle_03_${s}`].clone().sub(rest[`middle_03_${s}`]).normalize();
        if (across.clone().cross(first).dot(last.sub(first)) < 0) across.negate();
        curlAxis[s] = across;
        const t1 = tail[`thumb_01_${s}`].clone().sub(rest[`thumb_01_${s}`]), t3 = tail[`thumb_03_${s}`].clone().sub(rest[`thumb_03_${s}`]);
        curlAxis[`thumb${s}`] = t1.cross(t3).normalize();
    }

    // Measured feet hover and tilt a little. On an upright body, feet near the floor are set flat on it: the hips find
    // the height that suits both legs, and each knee bends or straightens to reach.
    const legs = { L: { leg: [], foot: new THREE.Vector3() }, R: { leg: [], foot: new THREE.Vector3() } };
    function plant(p, J, ground, upright) {
        const sum = [0, 0];
        for (const k of 'LR') {
            const g = legs[k], P = (n) => p[J[n + k]];
            g.hip = L[`hip${k}`].clone().sub(rest.pelvis).applyQuaternion(pelvisTurn).add(at.pelvis);
            g.thigh = P('knee').clone().sub(P('hip')).normalize();
            g.shin = P('ankle').clone().sub(P('knee')).normalize();
            g.l1 = L[`knee${k}`].distanceTo(L[`hip${k}`]); g.l2 = L[`ankle${k}`].distanceTo(L[`knee${k}`]);
            g.ankle = g.hip.clone().addScaledVector(g.thigh, g.l1).addScaledVector(g.shin, g.l2);
            g.down = smooth(.35, .7, upright) * (1 - smooth(.17, .34, P('ankle').y - ground));
            g.foot.subVectors(P('toe'), P('ankle'));
            const flat = Math.hypot(g.foot.x, g.foot.z);
            g.foot.y += (-.3 * flat - g.foot.y) * g.down;
            sum[0] += g.down * (L[`ankle${k}`].y + ground - g.ankle.y); sum[1] += g.down;
        }
        const shift = sum[1] > .01 ? sum[0] / sum[1] : 0;
        for (const n of ['pelvis', 'spine_01', 'spine_02', 'spine_03', 'neck_01', 'head']) at[n].y += shift;
        for (const k of 'LR') {
            const g = legs[k];
            g.hip.y += shift; g.ankle.y += shift;
            g.ankle.y += (L[`ankle${k}`].y + ground - g.ankle.y) * g.down;
            const reach = g.ankle.clone().sub(g.hip), far = Math.min(reach.length(), (g.l1 + g.l2) * .998);
            reach.normalize();
            const knee = g.thigh.clone().sub(g.shin), out = (g.l1 * g.l1 - g.l2 * g.l2 + far * far) / (2 * far);
            knee.addScaledVector(reach, -knee.dot(reach));
            if (knee.lengthSq() < 1e-4) knee.set(0, 0, 1).applyQuaternion(pelvisTurn).addScaledVector(reach, -reach.z);
            knee.normalize();
            g.leg = [g.hip, g.hip.clone().addScaledVector(reach, out).addScaledVector(knee, Math.sqrt(Math.max(0, g.l1 * g.l1 - out * out))), g.hip.clone().addScaledVector(reach, far)];
        }
        return legs;
    }

    /** p: the pose's 22 joints; J: their numbers; fist 0..1; out: receives the body's own joints. */
    function pose(p, J, { fist = 0, breath = 0, gloves = 0 }, out) {
        shared.uGloves.value = gloves;
        meshes.gloves.visible = gloves > .01;
        meshes.hands.visible = gloves < .97;
        meshes.bands.visible = gloves < .5;
        const up = p[J.neck].clone().sub(p[J.pelvis]);
        basis(a.subVectors(p[J.hipL], p[J.hipR]), up, pelvisTurn).multiply(torsoBack);
        basis(a.subVectors(p[J.shoulderL], p[J.shoulderR]), up, chestTurn).multiply(torsoBack);
        chestTurn.multiply(q.setFromAxisAngle(a.set(1, 0, 0), -breath));
        turn.pelvis.copy(pelvisTurn);
        // The hips, not the bone's head, stay where the pose has them.
        at.pelvis.copy(rest.pelvis).sub(L.pelvis).applyQuaternion(pelvisTurn).add(p[J.pelvis]);
        let parent = 'pelvis';
        [['spine_01', .3], ['spine_02', .65], ['spine_03', 1]].forEach(([n, t]) => {
            turn[n].slerpQuaternions(pelvisTurn, chestTurn, t);
            place(n, parent);
            parent = n;
        });
        const earMid = mid(p[J.earL], p[J.earR]);
        a.subVectors(p[J.earL], p[J.earR]);
        b.subVectors(p[J.nose], earMid);
        basis(a, new THREE.Vector3().crossVectors(b, a), headTurn).multiply(headBack);
        turn.neck_01.slerpQuaternions(chestTurn, headTurn, .45);
        place('neck_01', 'spine_03');
        turn.head.copy(headTurn);
        place('head', 'neck_01');

        const ground = Math.min(...p.map((v) => v.y)) - .03, planted = plant(p, J, ground, up.normalize().y);
        for (const [s, k] of [['l', 'L'], ['r', 'R']]) {
            const P = (n) => p[J[n + k]], R = (n) => L[n + k];
            // The collarbone follows a raised arm part of the way.
            const lift = c.subVectors(P('elbow'), P('shoulder')).normalize().applyQuaternion(chestTurn.clone().invert()).y;
            turn[`clavicle_${s}`].copy(chestTurn).multiply(q.setFromAxisAngle(a.set(0, 0, 1), (s === 'l' ? 1 : -1) * .5 * smooth(-.1, 1, lift)));
            place(`clavicle_${s}`, 'spine_03');
            place(`upperarm_${s}`, `clavicle_${s}`);
            limb(`upperarm_${s}`, `lowerarm_${s}`, `clavicle_${s}`, [R('shoulder'), R('elbow'), R('wrist')], [P('shoulder'), P('elbow'), P('wrist')]);
            place(`lowerarm_${s}`, `upperarm_${s}`);
            c.subVectors(P('finger'), P('wrist'));
            const floored = 1 - smooth(.1, .22, P('wrist').y - ground); // a hand on the floor lies flat, palm down
            c.y += (-.12 * Math.hypot(c.x, c.z) - c.y) * floored;
            aim(`hand_${s}`, turn[`lowerarm_${s}`], R('finger').clone().sub(R('wrist')), c, Math.max(floored, .9 * (1 - fist * .85)));
            turn[`lowerarm_${s}_far`].copy(turn[`lowerarm_${s}`]);
            if (floored > 0) {
                c.normalize();
                a.copy(handBack[s]).applyQuaternion(turn[`hand_${s}`]); // the back of the hand
                a.addScaledVector(c, -a.dot(c)).normalize();
                b.set(0, 1, 0).addScaledVector(c, -c.y).normalize();
                const roll = Math.atan2(d.crossVectors(a, b).dot(c), a.dot(b)) * floored;
                turn[`hand_${s}`].premultiply(q.setFromAxisAngle(c, roll));
                // The forearm turns along: the part of the hand's turn that runs along it.
                d.subVectors(P('wrist'), P('elbow')).normalize();
                const twist = turn[`hand_${s}`].clone().multiply(turn[`lowerarm_${s}`].clone().invert()), run = twist.x * d.x + twist.y * d.y + twist.z * d.z;
                turn[`lowerarm_${s}_far`].premultiply(q.set(d.x * run, d.y * run, d.z * run, twist.w).normalize());
            }
            place(`hand_${s}`, `lowerarm_${s}`);
            for (const finger of [...FINGERS, 'thumb']) {
                const thumb = finger === 'thumb', axis = curlAxis[thumb ? `thumb${s}` : s];
                let from = `hand_${s}`;
                for (let i = 1; i <= 3; i++) {
                    const n = `${finger}_0${i}_${s}`;
                    const angle = thumb ? [.4, .7, .7][i - 1] * fist : (i === 1 ? .12 : .16) + fist * [1.3, 1.6, 1.1][i - 1];
                    turn[n].copy(turn[from]).multiply(q.setFromAxisAngle(axis, angle));
                    place(n, from);
                    from = n;
                }
            }
            limb(`thigh_${s}`, `calf_${s}`, 'pelvis', [R('hip'), R('knee'), R('ankle')], planted[k].leg);
            place(`thigh_${s}`, 'pelvis');
            place(`calf_${s}`, `thigh_${s}`);
            aim(`foot_${s}`, turn[`calf_${s}`], R('toe').clone().sub(R('ankle')), planted[k].foot, .9);
            place(`foot_${s}`, `calf_${s}`);
            turn[`ball_${s}`].copy(turn[`foot_${s}`]);
            place(`ball_${s}`, `foot_${s}`);
        }

        // Back onto the floor the pose stands on.
        const wanted = ground;
        let low = Infinity;
        for (const s of 'lr') {
            for (const [bone, x, y, z] of [['foot', 0, -.075, -.05], ['ball', 0, -.012, .1], ['ball', 0, -.012, .02], ['calf', 0, 0, .06], ['hand', 0, 0, 0]]) {
                const n = `${bone}_${s}`;
                a.copy(rest[n]).add(b.set(x, bone === 'foot' || bone === 'ball' ? -rest[n].y : y, z)).sub(rest[n]).applyQuaternion(turn[n]).add(at[n]);
                low = Math.min(low, a.y - (bone === 'hand' ? .045 : 0));
            }
        }
        low = Math.min(low, at.pelvis.y - .13);
        const shift = wanted - low;
        meta.bones.forEach((name, i) => {
            const near = name.replace('_far', '');
            if (near === name) at[name].y += shift;
            bones[i].matrixWorld.makeRotationFromQuaternion(turn[name]).setPosition(at[near]);
        });

        for (const [s, k] of [['l', 'L'], ['r', 'R']]) {
            out[J[`shoulder${k}`]].copy(at[`upperarm_${s}`]); out[J[`elbow${k}`]].copy(at[`lowerarm_${s}`]); out[J[`wrist${k}`]].copy(at[`hand_${s}`]);
            out[J[`finger${k}`]].copy(at[`index_02_${s}`]); out[J[`hip${k}`]].copy(at[`thigh_${s}`]); out[J[`knee${k}`]].copy(at[`calf_${s}`]);
            out[J[`ankle${k}`]].copy(at[`foot_${s}`]);
            out[J[`toe${k}`]].copy(L[`toe${k}`]).sub(rest[`ball_${s}`]).applyQuaternion(turn[`ball_${s}`]).add(at[`ball_${s}`]);
            out[J[`ear${k}`]].copy(ear).setX(ear.x * (s === 'l' ? 1 : -1)).sub(rest.head).applyQuaternion(headTurn).add(at.head);
        }
        out[J.nose].copy(nose).sub(rest.head).applyQuaternion(headTurn).add(at.head);
        out[J.pelvis].copy(mid(out[J.hipL], out[J.hipR]));
        out[J.neck].copy(mid(out[J.shoulderL], out[J.shoulderR]));
        out[J.head].copy(mid(out[J.earL], out[J.earR]));
    }

    return { pose, shared, body, cloud, meshes };
}

// The body as points: spread evenly over the surface, coloured like the part they lie on.
function createCloud(parts, skeleton, shared, count) {
    let s = 7; // fixed random numbers: the same cloud on every visit
    const random = () => { s = (s * 16807) % 2147483647; return s / 2147483647; };
    const names = ['skin', 'hands', 'top', 'shorts', 'bands', 'gloves', 'socks', 'shoes'];
    const triangles = [], a = new THREE.Vector3(), b = new THREE.Vector3(), c = new THREE.Vector3();
    let total = 0;
    for (const name of names) {
        const g = parts[name], index = g.index.array, p = g.attributes.position;
        for (let i = 0; i < index.length; i += 3) {
            a.fromBufferAttribute(p, index[i]); b.fromBufferAttribute(p, index[i + 1]).sub(a); c.fromBufferAttribute(p, index[i + 2]).sub(a);
            total += b.cross(c).length();
            triangles.push([total, name, i]);
        }
    }
    const g = new THREE.BufferGeometry();
    const arrays = { position: [3, Float32Array], aNormal: [3, Float32Array], aIndex: [4, Float32Array], aWeight: [4, Float32Array], aColor: [3, Float32Array], aSeed: [4, Float32Array], aWorn: [1, Float32Array] };
    for (const [n, [size, Type]] of Object.entries(arrays)) g.setAttribute(n, new THREE.BufferAttribute(new Type(count * size), size));
    const at = g.attributes, colors = Object.fromEntries(names.map((n) => [n, new THREE.Color().setHex(KIT[n].tint, THREE.LinearSRGBColorSpace)]));
    const n = new THREE.Vector3(), p = new THREE.Vector3(), t = new THREE.Vector3();
    for (let i = 0; i < count; i++) {
        const pick = random() * total;
        let low = 0, high = triangles.length - 1;
        while (low < high) { const m = (low + high) >> 1; if (triangles[m][0] < pick) low = m + 1; else high = m; }
        const [, name, first] = triangles[low], from = parts[name], index = from.index.array;
        let u = random(), v = random();
        if (u + v > 1) { u = 1 - u; v = 1 - v; }
        p.set(0, 0, 0); n.set(0, 0, 0);
        [1 - u - v, u, v].forEach((w, k) => {
            p.addScaledVector(t.fromBufferAttribute(from.attributes.position, index[first + k]), w);
            n.addScaledVector(t.fromBufferAttribute(from.attributes.normal, index[first + k]), w);
        });
        at.position.setXYZ(i, p.x, p.y, p.z);
        at.aNormal.setXYZ(i, n.x, n.y, n.z);
        const near = index[first], si = from.attributes.skinIndex, sw = from.attributes.skinWeight;
        at.aIndex.setXYZW(i, si.getX(near), si.getY(near), si.getZ(near), si.getW(near));
        at.aWeight.setXYZW(i, sw.getX(near), sw.getY(near), sw.getZ(near), sw.getW(near));
        at.aWorn.setX(i, KIT[name].worn || 0);
        colors[name].toArray(at.aColor.array, i * 3);
        at.aSeed.setXYZW(i, random(), random(), random(), random());
    }
    const material = new THREE.ShaderMaterial({
        uniforms: { ...shared, uBones: { value: skeleton.boneTexture }, uSize: { value: 10 } },
        transparent: true, depthWrite: false,
        blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneMinusSrcAlphaFactor,
        vertexShader: /* glsl */`
            uniform sampler2D uBones; uniform float uBirth, uTime, uSize, uGloves;
            attribute vec3 aNormal, aColor; attribute vec4 aIndex, aWeight, aSeed; attribute float aWorn;
            varying vec3 vColor; varying float vAlpha;
            ${BIRTH}
            mat4 bone(float i) {
                int size = textureSize(uBones, 0).x, j = int(i + .5) * 4;
                ivec2 at = ivec2(j % size, j / size);
                return mat4(texelFetch(uBones, at, 0), texelFetch(uBones, at + ivec2(1, 0), 0), texelFetch(uBones, at + ivec2(2, 0), 0), texelFetch(uBones, at + ivec2(3, 0), 0));
            }
            void main() {
                mat4 skin = bone(aIndex.x) * aWeight.x + bone(aIndex.y) * aWeight.y + bone(aIndex.z) * aWeight.z + bone(aIndex.w) * aWeight.w;
                vec3 p = (skin * vec4(position, 1.)).xyz, normal = normalize(mat3(skin) * aNormal);
                float due = birthAt(position);
                float here = smoothstep(due - .46 - aSeed.x * .1, due - .13, uBirth);
                here = here * here * (3. - 2. * here);
                float turn = aSeed.y * 6.283 + uTime * .08 + (1. - here) * 2.4, reach = 1.1 + aSeed.z * 2.6;
                vec3 cloud = vec3(cos(turn) * reach, .1 + aSeed.x * 2.3 + .1 * sin(uTime * .5 + aSeed.y * 20.), sin(turn) * reach);
                p = mix(cloud, p + normal * .002, here);
                vec4 view = viewMatrix * vec4(p, 1.);
                gl_Position = projectionMatrix * view;
                vec3 n = normalize(mat3(viewMatrix) * normal);
                float facing = dot(n, normalize(-view.xyz)), key = max(0., dot(n, normalize(vec3(-.75, .55, .45))));
                vColor = mix(vec3(.45, .58, .675), mix(vec3(.29, .53, .64), aColor, .35) * (.45 + .9 * key) + vec3(.83, .92, .98) * (pow(1. - clamp(facing, 0., 1.), 2.2) * .6 + pow(key, 3.) * .5), here);
                vAlpha = mix(.35, mix(.04, 1., smoothstep(-.15, .3, facing)), here) * (1. - smoothstep(due, due + .05, uBirth));
                if (aWorn * (uGloves - .5) < 0.) vAlpha = 0.;
                gl_PointSize = uSize * (.5 + aSeed.w * .7) * mix(1.5, 1., here) / -view.z;
                if (vAlpha < .01) gl_Position = vec4(2., 2., 2., 1.);
            }`,
        fragmentShader: /* glsl */`
            varying vec3 vColor; varying float vAlpha;
            void main() {
                float a = smoothstep(.5, .15, length(gl_PointCoord - .5)) * vAlpha;
                if (a < .02) discard;
                gl_FragColor = vec4(vColor * a, a);
            }`,
    });
    const cloud = new THREE.Points(g, material);
    cloud.frustumCulled = false;
    cloud.renderOrder = 2;
    return cloud;
}
