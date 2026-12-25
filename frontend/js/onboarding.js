// PocketCoach AI - sign-up, one question at a time.
//
// The page is a plain form that works on its own (auth.js reads it). This
// script shows one section at a time, turns three selects into cards and lets
// the 3D athlete take the pose of the chosen sport.
const $ = (id) => document.getElementById(id);
const form = $('signupFormElement'), signup = $('signupForm');
const steps = [...form.querySelectorAll('.onboard-step')];
const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const phone = matchMedia('(max-width: 899px)');
let current = 0, athlete = null;

for (const group of form.querySelectorAll('[data-cards]')) {
    const select = group.querySelector('select');
    const cards = document.createElement('fieldset');
    cards.className = `cards ${group.dataset.cards}`;
    const legend = document.createElement('legend');
    legend.textContent = group.querySelector('label').textContent;
    cards.append(legend);
    for (const option of select.options) {
        if (!option.value) continue;
        const label = document.createElement('label'), input = document.createElement('input'), text = document.createElement('span');
        input.type = 'radio';
        input.name = `${select.id}Card`;
        input.value = option.value;
        input.required = select.required;
        input.checked = option.value === select.value;
        text.textContent = option.text;
        if (group.dataset.cards === 'photo') {
            const image = new Image();
            image.src = `../assets/photos/${option.value}.webp`;
            image.alt = '';
            label.append(image);
        }
        label.append(input, text);
        if (option.dataset.note) {
            const note = document.createElement('small');
            note.textContent = option.dataset.note;
            label.append(note);
        }
        input.addEventListener('change', () => {
            select.value = input.value;
            select.dispatchEvent(new Event('change', { bubbles: true }));
        });
        cards.append(label);
    }
    group.hidden = true;
    group.after(cards);
}

const isCoach = () => $('accountType').value === 'coach';
const path = () => steps.filter((step) => !(isCoach() && step.hasAttribute('data-athlete')));

function show(index, focus = true) {
    const list = path();
    current = Math.max(0, Math.min(index, list.length - 1));
    const step = list[current], last = current === list.length - 1;
    steps.forEach((other) => other.classList.toggle('current', other === step));
    // Required cards on hidden steps must not block the final submit.
    for (const other of steps) for (const card of other.querySelectorAll('.cards')) card.disabled = other !== step;
    $('onboardBack').hidden = current === 0;
    $('onboardNext').hidden = last;
    $('onboardSubmit').hidden = !last;
    const progress = $('onboardProgress');
    progress.style.setProperty('--done', (current + 1) / list.length);
    progress.lastElementChild.textContent = `Step ${current + 1} of ${list.length}`;
    if (focus) {
        const heading = step.querySelector('h1');
        heading.tabIndex = -1;
        heading.focus({ preventScroll: true });
        window.scrollTo({ top: 0, behavior: still ? 'auto' : 'smooth' });
    }
    pose();
}

function next() {
    const invalid = [...path()[current].querySelectorAll('input, select')].find((field) => !field.disabled && !field.closest('[hidden]') && !field.checkValidity());
    if (invalid) invalid.reportValidity(); else show(current + 1);
}

$('onboardNext').addEventListener('click', next);
$('onboardBack').addEventListener('click', () => show(current - 1));
form.addEventListener('keydown', (event) => {
    if (event.key !== 'Enter' || event.target.matches('button, a') || current === path().length - 1) return;
    event.preventDefault();
    next();
});
$('accountType').addEventListener('change', () => show(current, false));
$('sportType').addEventListener('change', () => pose());

form.classList.add('onboard-steps');
$('onboardProgress').hidden = false;

const [view, sport] = location.hash.slice(1).split('=');
const wanted = [...form.querySelectorAll('input[name="sportTypeCard"]')].find((input) => input.value === sport);
if (wanted) { wanted.checked = true; $('sportType').value = sport; }
if (sport === 'coach') form.querySelector('input[value="coach"]').click();
if (view === 'signup') $('showSignupLink').click();
show(0, false);

// ---- the athlete ----
function pose() {
    if (!athlete) return;
    const open = !signup.classList.contains('hidden'), step = path()[current], sport = $('sportType').value;
    athlete.state.pose = !open || sport === 'boxing' || isCoach() || (!sport && current > 0) ? 'boxer' : sport && current > 0 ? sport : 'placement';
    skeleton = open && step.hasAttribute('data-skeleton') ? 1 : 0;
    if (still) requestAnimationFrame(frame);
}
new MutationObserver(pose).observe(signup, { attributes: true, attributeFilter: ['class'] });

let skeleton = 0, last = 0, hold = { active: false };
function frame(time) {
    const delta = Math.min(.05, (time - last) / 1000 || 0), s = athlete.state;
    last = time;
    const towards = (a, b) => (still ? b : a + (b - a) * (1 - Math.exp(-delta * 4)));
    s.birth = still ? 1 : Math.min(1, s.birth + delta / 2.4);
    s.skeleton = towards(s.skeleton, skeleton);
    // He stands below the header, whatever the pose needs of the space.
    const canvas = $('athlete').getBoundingClientRect(), bar = document.querySelector('.onboard-bar').getBoundingClientRect();
    const space = { left: 16, right: canvas.width - 16, top: Math.max(0, bar.bottom - canvas.top) + 8, bottom: canvas.height - (phone.matches ? 16 : 28) };
    const wanted = athlete.fit(space, athlete.extent());
    for (const key of ['x', 'y', 'distance']) s[key] = towards(s[key], wanted[key]);
    s.height = s.y + .15;
    if (!hold.active) athlete.settle(delta * .4);
    if (scrollY < innerHeight || !phone.matches) athlete.render(still ? 0 : delta);
    if (!still) requestAnimationFrame(frame);
}

import('./athlete3d.js?v=4')
    .then(async (module) => [module, await module.createAthlete($('athlete'), { poses: '../assets/poses.json', points: phone.matches ? 11000 : 26000 })])
    .then(([module, created]) => {
        athlete = created;
        athlete.state.yaw = -.42;
        pose();
        requestAnimationFrame(frame);
        hold = module.holdable(created, { still, redraw: () => requestAnimationFrame(frame) });
    })
    .catch((error) => { console.warn('The 3D athlete is unavailable:', error); $('athlete').remove(); });
