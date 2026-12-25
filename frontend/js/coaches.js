// PocketCoach AI - coaches page: one athlete who moves from sport to sport.
import { createAthlete, holdable, spaceBeside } from './athlete3d.js?v=4';

const canvas = document.getElementById('athlete'), hero = document.getElementById('hero');
const still = matchMedia('(prefers-reduced-motion: reduce)').matches, wide = matchMedia('(min-width: 900px)');
const POSES = ['boxer', 'badminton', 'gym', 'table_tennis', 'mobility_training', 'rehabilitation'];

const markBar = () => document.querySelector('.bar').classList.toggle('scrolled', scrollY > 24);
addEventListener('scroll', markBar, { passive: true });
markBar();

try {
    const athlete = await createAthlete(canvas, { poses: '../assets/poses.json' });
    const s = athlete.state;
    await document.fonts.ready;
    let space, placed = false;
    const measure = () => { space = spaceBeside(hero.querySelector('h1'), hero.querySelector('.hero-copy'), document.querySelector('.bar'), wide.matches); };
    measure();
    addEventListener('resize', measure);
    athlete.render(0);
    let last = 0, shownFor = 0, index = 0;
    s.yaw = -.45;
    s.birth = still ? 1 : 0;
    const frame = (time) => {
        const delta = Math.min(.05, (time - last) / 1000 || 0);
        last = time;
        const visible = scrollY < hero.offsetHeight;
        canvas.style.visibility = visible ? 'visible' : 'hidden';
        if (visible) {
            s.birth = Math.min(1, s.birth + delta / 2.6);
            if (!still && s.birth === 1 && (shownFor += delta) > 3) { shownFor = 0; index = (index + 1) % POSES.length; s.pose = POSES[index]; }
            const wanted = athlete.fit(space, athlete.extent()), t = still ? 1 : Math.min(1, delta * 4);
            if (!placed) { Object.assign(s, wanted); placed = true; }
            for (const key of ['x', 'y', 'distance']) s[key] += (wanted[key] - s[key]) * t;
            s.height = s.y + .15;
            if (!hold.active) athlete.settle(delta * .4);
            athlete.render(still ? 0 : delta);
        }
        if (!still) requestAnimationFrame(frame);
    };
    if (still) for (const type of ['scroll', 'resize']) addEventListener(type, () => requestAnimationFrame(frame), { passive: true });
    const hold = holdable(athlete, { still, redraw: () => requestAnimationFrame(frame) });
    requestAnimationFrame(frame);
} catch (error) {
    console.warn('The 3D athlete is unavailable:', error);
    canvas.remove();
}
