// PocketCoach AI - landing page. Scroll drives one athlete (athlete3d.js)
// through the page; without WebGL or JavaScript the page is still complete.
const $ = (id) => document.getElementById(id);
const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
const smooth = (v, a, b) => { const t = clamp((v - a) / (b - a)); return t * t * (3 - 2 * t); };
const mix = (a, b, t) => a + (b - a) * t;
const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const short = matchMedia('(max-width: 899px) and (max-height: 500px) and (orientation: landscape)'); // a phone on its side
const wide = matchMedia('(min-width: 900px), (max-width: 899px) and (max-height: 500px) and (orientation: landscape)'); // he stands beside the text

// The heading's letters come out of a blur one after another.
document.querySelectorAll('.hero h1 .line').forEach((line, row) => {
    const text = line.textContent;
    line.replaceChildren(...text.split(' ').flatMap((word, w) => {
        const whole = document.createElement('span');
        whole.className = 'word';
        whole.append(...[...word].map((letter, i) => {
            const span = document.createElement('span');
            span.className = 'ch';
            span.style.setProperty('--i', row * 5 + w * 3 + i);
            span.textContent = letter;
            return span;
        }));
        return w ? [' ', whole] : [whole];
    }));
});

// Dot-matrix numerals, 5 x 7.
const DIGITS = ['01110100011001110101110011000101110', '00100011000010000100001000010001110', '01110100010000100010001000100011111',
    '11111000100010000010000011000101110', '00010001100101010010111110001000010', '11111100001111000001000011000101110',
    '00110010001000011110100011000101110', '11111000010001000100010000100001000', '01110100011000101110100011000101110', '01110100011000101111000010001001100'];
document.querySelectorAll('[data-dots]').forEach((el) => {
    const digits = [...el.dataset.dots];
    const dots = digits.flatMap((d, n) => [...DIGITS[d]].map((on, i) =>
        `<circle cx="${n * 6 + (i % 5) + .5}" cy="${Math.floor(i / 5) + .5}" r="${on === '1' ? .43 : .13}" opacity="${on === '1' ? 1 : .35}"/>`));
    el.innerHTML = `<svg viewBox="0 0 ${digits.length * 6 - 1} 7">${dots.join('')}</svg>`;
});

// The photo again as dots: brighter spots, bigger dots.
let dotField = null;
function drawDots() {
    const image = document.querySelector('#wipe img'), canvas = $('dotPhoto');
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w || !image.naturalWidth) return;
    const step = 7, cols = Math.ceil(w / step), rows = Math.ceil(h / step), ratio = Math.min(devicePixelRatio || 1, 2);
    const sample = document.createElement('canvas');
    sample.width = cols; sample.height = rows;
    const s = sample.getContext('2d', { willReadFrequently: true });
    const scale = Math.max(w / image.naturalWidth, h / image.naturalHeight) / step;
    const dw = image.naturalWidth * scale, dh = image.naturalHeight * scale;
    s.drawImage(image, (cols - dw) * .5, (rows - dh) * .3, dw, dh);
    const px = s.getImageData(0, 0, cols, rows).data;
    canvas.width = w * ratio; canvas.height = h * ratio;
    const light = new Float32Array(cols * rows);
    for (let i = 0; i < light.length; i++) light[i] = (px[i * 4] * .3 + px[i * 4 + 1] * .59 + px[i * 4 + 2] * .11) / 255;
    dotField = { c: canvas.getContext('2d'), w, h, step, cols, rows, ratio, light };
    paintDots(0);
}
// The dots breathe in slow waves, so the picture stays alive.
function paintDots(time) {
    if (!dotField) return;
    const { c, w, h, step, cols, rows, ratio, light } = dotField;
    c.setTransform(ratio, 0, 0, ratio, 0, 0);
    c.fillStyle = '#101820';
    c.fillRect(0, 0, w, h);
    [['#4987A4', -1, .3], ['#7394AC', .3, .6], ['#D3EBF9', .6, 2]].forEach(([color, low, high]) => {
        c.fillStyle = color;
        c.beginPath();
        for (let i = 0; i < light.length; i++) {
            const l = light[i];
            if (l <= low || l > high) continue;
            const x = i % cols, y = (i / cols) | 0, r = (.4 + l * step * .46) * (still ? 1 : 1 + .2 * Math.sin(time * 2.2 + x * .22 - y * .15));
            c.moveTo((x + .5) * step + r, (y + .5) * step);
            c.arc((x + .5) * step, (y + .5) * step, r, 0, 7);
        }
        c.fill();
    });
}
const photo = document.querySelector('#wipe img');
if (photo.complete) drawDots(); else photo.addEventListener('load', drawDots);

// Cards lean towards the pointer.
$('rail').addEventListener('pointermove', (event) => {
    const card = event.target.closest('a');
    if (!card || still || event.pointerType === 'touch') return;
    const box = card.getBoundingClientRect();
    card.style.setProperty('--ry', `${((event.clientX - box.left) / box.width - .5) * 14}deg`);
    card.style.setProperty('--rx', `${(.5 - (event.clientY - box.top) / box.height) * 10}deg`);
});
$('rail').addEventListener('pointerout', (event) => {
    const card = event.target.closest('a');
    if (card && !card.contains(event.relatedTarget)) { card.style.removeProperty('--ry'); card.style.removeProperty('--rx'); }
});

const sections = { hero: $('hero'), story: $('how'), sports: $('sports'), result: $('result'), private: $('private'), coaches: $('coaches'), finale: $('finale') };
const drifting = document.querySelectorAll('.result-copy, .private-copy, .coaches-copy');
let card = null, logo = null;
const steps = [...document.querySelectorAll('.step')];
const bar = document.querySelector('.bar'), rail = $('rail'), stage = document.querySelector('.stage');
let athlete = null, born = still ? 1 : 0, scroll = window.scrollY;

// 0 when a pinned section reaches the top, 1 when it lets go.
function through(section, y) {
    const room = section.offsetHeight - innerHeight;
    return room > 0 ? clamp((y - section.offsetTop) / room) : 0;
}

function layout(y) {
    const h = innerHeight;
    const story = through(sections.story, y);
    const arriving = clamp((y - sections.story.offsetTop + h) / h);

    // Steps: each fades in, holds, and gives way to the next.
    const edges = [[-.2, -.1, .26, .315], [.295, .35, .59, .645], [.625, .68, 2, 3]];
    steps.forEach((step, i) => {
        const [a, b, c, d] = edges[i];
        const enter = i ? smooth(story, a, b) : smooth(arriving, .6, .92);
        const on = enter * (1 - smooth(story, c, d));
        step.style.setProperty('--on', on.toFixed(3));
        step.style.setProperty('--from', on && story > c ? '-40px' : '40px');
        step.style.visibility = on < .01 ? 'hidden' : 'visible';
    });

    const pinned = getComputedStyle(rail.closest('.sports-pin')).position === 'sticky';
    const sports = through(sections.sports, y);
    rail.style.transform = pinned ? `translateX(${-(rail.scrollWidth - innerWidth) * sports}px)` : '';
    if (pinned) for (const card of rail.children) {
        const box = card.getBoundingClientRect();
        if (box.right > 0 && box.left < innerWidth) card.firstElementChild.style.setProperty('--shift', `${((box.left + box.width / 2) / innerWidth - .5) * -9}%`);
    }

    if (!still) {
        const result = sections.result, turning = result.offsetHeight > h * 1.5
            ? through(result, y) : clamp((y - result.offsetTop + h) / (result.offsetHeight + h));
        const pin = result.offsetHeight > h * 1.5, turn = mix(-38, pin ? 205 : 26, turning * .3 + smooth(turning, .08, .92) * .7);
        $('slab').style.setProperty('--turn', `${turn.toFixed(2)}deg`);
        if (card) {
            card.turn = turn * Math.PI / 180;
            card.tilt = mix(.16, -.05, turning);
            card.enter = smooth((h - $('card3d').getBoundingClientRect().top) / (h * .75), 0, 1);
        }
        drifting.forEach((el) => {
            const box = el.parentElement.getBoundingClientRect(), move = pin && el.closest('.result') ? turning - .5 : (box.top + box.height / 2) / h - .5;
            el.style.transform = `translateY(${(clamp(move, -1, 1) * (pin && el.closest('.result') ? -70 : 50)).toFixed(1)}px)`;
        });
        if (logo) {
            const box = $('logo3d').getBoundingClientRect(), into = clamp((h - box.top) / (h + box.height));
            logo.turn = mix(-1.1, .75, into);
            logo.tilt = mix(.45, -.12, into);
            logo.enter = smooth(into, .02, .5);
        }
        const wipe = $('wipe').getBoundingClientRect();
        const held = sections.private.offsetHeight > h * 1.5, hold = through(sections.private, y);
        const passing = clamp((h - wipe.top) / (h + wipe.height)) * (held ? .5 : 1) + (held ? hold * .5 : 0);
        // Whole photo first, then dots from side to side, then all dots for a moment before the page moves on.
        $('wipe').style.setProperty('--cut', `${(held ? 100 - clamp((hold - .1) / .72) * 100 : mix(100, 0, smooth(passing, .25, .6))).toFixed(1)}%`);
        $('wipe').style.setProperty('--lean', `${mix(-16, 12, passing).toFixed(2)}deg`);
    }

    return { story, arriving, h };
}

const markBar = () => bar.classList.toggle('scrolled', window.scrollY > 24);
addEventListener('scroll', markBar, { passive: true });
markBar();

// Where he may stand. Measured from the page itself, so he never covers the header, text or a button.
let kit = null, spaces = null;
const finaleWords = document.querySelectorAll('.finale h2 span'), finaleCopy = document.querySelector('.finale-copy');
function measureSpaces() {
    if (!kit) return;
    const wideNow = wide.matches, w = document.documentElement.clientWidth, barBottom = bar.getBoundingClientRect().bottom;
    const boxes = steps.map((step) => ({ left: step.offsetLeft, right: step.offsetLeft + step.offsetWidth, top: step.offsetTop }));
    spaces = {
        hero: kit.spaceBeside(document.querySelector('.hero h1'), document.querySelector('.hero-copy'), bar, wideNow),
        story: wideNow
            ? { left: Math.max(...boxes.map((box) => box.right)) + 16, right: w - 24, top: barBottom + 12, bottom: innerHeight - 20 }
            : { left: 10, right: w - 10, top: barBottom + 10, bottom: Math.min(...boxes.map((box) => box.top)) - 14 },
    };
    const hint = document.querySelector('.drag').getBoundingClientRect();
    if (hint.height) spaces.hero.bottom = Math.min(spaces.hero.bottom, hint.top + scrollY - 4);
    spaces.close = wideNow ? { ...spaces.story, bottom: innerHeight } : spaces.story;
}
function finaleSpace() {
    const [a, b] = [...finaleWords].map((word) => word.getBoundingClientRect()), text = finaleCopy.getBoundingClientRect();
    const barBottom = bar.getBoundingClientRect().bottom, w = document.documentElement.clientWidth;
    if (short.matches) return { left: Math.max(b.right, text.right) + 16, right: w - 24, top: Math.max(barBottom, sections.finale.getBoundingClientRect().top) + 10, bottom: sections.finale.getBoundingClientRect().bottom - 10 };
    return wide.matches
        ? { left: a.right - 12, right: b.left - 14, top: Math.max(barBottom, sections.finale.getBoundingClientRect().top) + 12, bottom: sections.finale.getBoundingClientRect().bottom - 16 }
        : { left: 10, right: w - 10, top: Math.max(barBottom, a.bottom) + 12, bottom: text.top - 14 };
}
const GUARD = { left: -.62, right: .74, low: -.05, high: 1.93 }, FULL = { left: -.52, right: 1.06, low: -.05, high: 1.93 }, CLOSE = { left: -.52, right: 1.06, low: .72, high: 1.93 };
function put(space, world) { Object.assign(athlete.state, athlete.fit(space, world)); athlete.state.height = athlete.state.y + .12; }

function direct({ story, arriving, h }, y) {
    const s = athlete.state, end = sections.finale.offsetTop;
    const finale = clamp((y - end + h) / sections.finale.offsetHeight);
    const covered = sections.sports.offsetTop <= y && end >= y + h;
    stage.style.visibility = covered ? 'hidden' : 'visible';
    if (covered) return false;

    const big = wide.matches;
    if (finale > 0) {
        s.pose = 'boxer';
        s.birth = still ? 1 : smooth(finale, .15, .9);
        s.skeleton = 0; s.flag = 0; s.reach = 0;
        s.yaw = mix(-1.1, -.15, finale);
        put(finaleSpace(), GUARD);
        measured = 0;
        document.body.style.setProperty('--glow', 1);
        return true;
    }
    const reading = smooth(arriving, .3, 1), measure = smooth(story, .28, .42), punch = smooth(story, .3, .56);
    // He falls apart into points as the light half of the page comes up over him.
    const leaving = clamp((y + h - sections.sports.offsetTop) / h);
    s.birth = still ? 1 : Math.min(born, 1 - smooth(leaving, .05, .8) * .75);
    s.pose = arriving > .55 ? 'punch' : 'boxer';
    s.reach = punch * .62 + smooth(story, .74, .92) * .38;
    const whole = smooth(s.birth, .72, .98); // lines and numbers go before the body does
    s.skeleton = reading * (1 - smooth(story, .66, .8) * .6) * whole;
    s.yaw = mix(mix(-.5, -.75, arriving), 0, Math.max(measure, smooth(arriving, .8, 1) * .6)) + (story - .5) * .3;
    const blend = (a, b, t) => Object.fromEntries(Object.keys(a).map((key) => [key, mix(a[key], b[key], t)]));
    const moving = smooth(arriving, .1, .9);
    put(blend(blend(spaces.hero, spaces.story, moving), spaces.close, measure), blend(blend(GUARD, FULL, moving), big ? CLOSE : FULL, measure));
    sections.hero.style.setProperty('--hint', (1 - smooth(y / h, .0, .1)).toFixed(3));
    // On a phone the hero's text passes him on its way up, so it fades out first.
    sections.hero.style.setProperty('--gone', big ? 0 : smooth(y / h, .02, .3).toFixed(3));
    measured = measure * whole;
    document.body.style.setProperty('--glow', mix(1, .55, reading).toFixed(2));
    return true;
}

let good = null, measured = 0;
function overlay(amount) {
    $('arc').style.opacity = $('angle').style.opacity = amount;
    if (amount <= 0) { athlete.state.flag = 0; return; }
    const degrees = athlete.elbowAngle(), extended = degrees > 160;
    athlete.state.flag = extended ? 0 : amount * .9;
    const [a, b, c] = [3, 5, 7].map((id) => athlete.project(id));
    const r = Math.min(70, Math.hypot(a.x - b.x, a.y - b.y) * .45);
    const to = (p) => { const d = Math.hypot(p.x - b.x, p.y - b.y) || 1; return [b.x + (p.x - b.x) / d * r, b.y + (p.y - b.y) / d * r]; };
    const [ax, ay] = to(a), [cx, cy] = to(c);
    const sweep = (ax - b.x) * (cy - b.y) - (ay - b.y) * (cx - b.x) > 0 ? 1 : 0;
    $('arcLimbs').setAttribute('d', `M${a.x} ${a.y}L${b.x} ${b.y}L${c.x} ${c.y}`);
    $('arcSweep').setAttribute('d', `M${ax} ${ay}A${r} ${r} 0 0 ${sweep} ${cx} ${cy}`);
    $('angle').firstElementChild.textContent = `${Math.round(degrees)}°`;
    $('angle').style.transform = `translate(${Math.min(b.x, innerWidth - $('angle').offsetWidth / 2 - 14)}px, ${b.y + r + 14}px) translateX(-50%)`;
    if (extended !== good) {
        good = extended;
        stage.classList.toggle('good', extended);
        $('cue').dataset.good = extended;
        $('cueText').textContent = extended ? 'Full punch extension.' : 'Punch not fully extended.';
    }
}

let last = 0, tick = 0;
function frame(time) {
    const delta = Math.min(.05, (time - last) / 1000 || 0);
    last = time;
    // The scenes trail the scrollbar a little, which takes the steps out of a mouse wheel.
    const target = window.scrollY;
    scroll = still || Math.abs(target - scroll) < .5 ? target : mix(scroll, target, 1 - Math.exp(-delta * 11));
    const view = layout(scroll);
    if (athlete) {
        born = clamp(born + delta / 2.6);
        if (!hold.active) athlete.settle(scroll > innerHeight * .2 ? delta * 2 : 0);
        if (direct(view, scroll)) {
            athlete.render(still ? 0 : delta);
            overlay(measured); // after the render: it needs this frame's joints and camera
            if (still) athlete.render(0);
        }
    }
    if (still) return;
    if (++tick % 2 && $('wipe').getBoundingClientRect().top < innerHeight && $('wipe').getBoundingClientRect().bottom > 0) paintDots(time / 1000);
    requestAnimationFrame(frame);
}

let hold = { active: false };

if (still) for (const type of ['scroll', 'resize']) addEventListener(type, () => requestAnimationFrame(frame), { passive: true });
let resizeTimer;
addEventListener('resize', () => { clearTimeout(resizeTimer); resizeTimer = setTimeout(() => { drawDots(); measureSpaces(); }, 200); });
requestAnimationFrame(frame);

import('./athlete3d.js?v=4')
    .then(async (module) => {
        kit = module;
        const created = await module.createAthlete($('athlete'), { poses: 'assets/poses.json' });
        await document.fonts.ready;
        measureSpaces();
        hold = module.holdable(created, { still, redraw: () => requestAnimationFrame(frame) });
        athlete = created;
        if (still) requestAnimationFrame(frame);
    })
    .catch((error) => { console.warn('The 3D athlete is unavailable:', error); stage.remove(); document.querySelector('.drag').remove(); });

// The card and the logo are loaded shortly before they come into view.
new IntersectionObserver((entries, watcher) => {
    if (!entries.some((entry) => entry.isIntersecting)) return;
    watcher.disconnect();
    import('./objects3d.js?v=2').then(async ({ scoreCard, emblem }) => {
        const show = async (canvas, flat, make) => {
            canvas.hidden = false;
            try {
                const control = await make(canvas);
                flat.hidden = true;
                canvas.tabIndex = 0;
                canvas.setAttribute('role', 'img');
                return control;
            } catch (error) {
                canvas.hidden = true;
                console.warn('A 3D object is unavailable:', error);
                return null;
            }
        };
        $('card3d').setAttribute('aria-label', `${$('slab').getAttribute('aria-label')} Turn it with the arrow keys.`);
        $('logo3d').setAttribute('aria-label', 'PocketCoach logo with a volleyball, shuttlecock, table tennis bat, baseball and football. Turn it with the arrow keys.');
        card = await show($('card3d'), $('slab'), scoreCard);
        logo = await show($('logo3d'), $('logo3d').nextElementSibling, emblem);
        if (still) requestAnimationFrame(frame);
    });
}, { rootMargin: '120% 0px' }).observe(sections.result);
