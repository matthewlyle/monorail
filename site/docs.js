const links = [...document.querySelectorAll('.side li a')], parts = links.map(a => document.querySelector(a.hash)), side = document.querySelector('.side'), here = document.querySelector('.here');
let on;

// The topic you're in is the last one whose top has passed a third of the way down the window.
function mark() {
  const end = innerHeight + scrollY >= document.documentElement.scrollHeight - 2;
  const at = end ? parts.length - 1 : Math.max(0, parts.findLastIndex(p => p.getBoundingClientRect().top < innerHeight / 3));
  if (links[at] === on) return;
  on?.removeAttribute('aria-current');
  on = links[at];
  on.setAttribute('aria-current', 'true');
  here.textContent = on.textContent;
}
// On a narrow window the topics are a menu that grows out of its button, and the topic's name travels between the two.
// One number, 0 closed to 1 open, moves everything, so it can turn round part way and keep its speed.
const narrow = matchMedia('(max-width: 900px)'), still = matchMedia('(prefers-reduced-motion: reduce)');
const button = side.querySelector('.menu'), all = side.querySelector('.all'), list = side.querySelector('ul'), scrim = document.querySelector('.scrim'), lines = button.querySelectorAll('path');
const moved = [side, all, here, list, scrim, ...lines, ...links], mix = (a, b, t) => a + (b - a) * t, held = t => Math.min(1, Math.max(0, t));
let open = false, at = 0, speed = 0, then = 0, size;

function measure() {
  const room = document.querySelector('.top nav').offsetLeft - side.offsetLeft - here.offsetLeft - 22;
  here.style.maxWidth = room + 'px';
  const row = on.offsetTop - list.scrollTop + parseFloat(getComputedStyle(on).paddingTop);
  size = { room, width: side.offsetWidth, height: side.offsetHeight, small: here.offsetLeft + here.offsetWidth + 14, low: button.offsetHeight, x: on.offsetLeft + 14 - here.offsetLeft, y: row - here.offsetTop, grow: 19 / 17, rows: links.map(a => a.offsetTop - on.offsetTop) };
}
function draw() {
  if (!narrow.matches) return;
  const t = held(at), s = size, resting = at === 1;
  side.style.clipPath = `inset(0 ${mix(s.width - s.small, 0, t)}px ${mix(s.height - s.low, 0, t)}px 0 round ${mix(14, 22, t)}px)`;
  side.style.transform = `scale(${1 + Math.max(0, at - 1)})`;
  here.style.transform = `translate(${s.x * at}px, ${s.y * at}px) scale(${mix(1, s.grow, at)})`;
  here.style.maxWidth = mix(s.room, s.width - 60, t) + 'px';
  here.style.opacity = resting ? 0 : 1;
  for (const a of links) a.style.webkitTextFillColor = a === on && !resting ? 'transparent' : '';
  // The topics it passes make way for it.
  const way = i => links[i] === on ? 1 : held(Math.abs(s.rows[i] + s.y * (1 - at)) / 26 - .5);
  links.forEach((a, i) => { a.style.opacity = held(t * 2.2 - .5 - i * .05) * way(i); a.style.transform = `translateY(${(1 - t) * -(6 + i * 2)}px)`; });
  all.style.opacity = held(t * 2 - 1);
  scrim.style.opacity = t * .6;
  lines[0].style.transform = `translateY(${5 * t}px) rotate(${45 * at}deg)`;
  lines[1].style.opacity = 1 - held(t * 2);
  lines[2].style.transform = `translateY(${-5 * t}px) rotate(${-45 * at}deg)`;
  list.style.visibility = at || open ? 'visible' : 'hidden';
}
// The app's own springs: Snappy to open, Smooth to close.
function step(now) {
  const [time, bounce] = open ? [.46, .16] : [.42, 0], goal = open ? 1 : 0, w = 2 * Math.PI / time;
  for (let left = Math.min(.05, (now - then) / 1000); left > 0; left -= .002) {
    const d = Math.min(left, .002);
    speed += (w * w * (goal - at) - 2 * (1 - bounce) * w * speed) * d;
    at += speed * d;
  }
  then = now;
  const done = Math.abs(goal - at) < .001 && Math.abs(speed) < .03;
  if (done) [at, speed, then] = [goal, 0, 0];
  draw();
  if (!done) requestAnimationFrame(step);
}
function show(yes) {
  if (yes === open) return;
  open = yes;
  button.setAttribute('aria-expanded', open);
  scrim.classList.toggle('on', open);
  if (open && !at) list.scrollTop = on.offsetTop - list.offsetTop - (list.clientHeight - on.offsetHeight) / 2;
  if (!open && list.contains(document.activeElement)) button.focus({ preventScroll: true });
  measure();
  if (still.matches) { at = open ? 1 : 0; speed = 0; draw(); side.animate({ opacity: [0, 1] }, 150); return; }
  draw();
  if (!then) { then = performance.now(); requestAnimationFrame(step); }
}
function settle() {
  if (narrow.matches) { measure(); draw(); return; }
  show(false);
  [at, speed] = [0, 0];
  for (const e of moved) e.removeAttribute('style');
}
button.onclick = () => show(!open);
scrim.onclick = () => show(false);
addEventListener('keydown', e => { if (e.key === 'Escape') show(false); });
list.addEventListener('click', e => {
  const a = e.target.closest('a');
  if (!a || !narrow.matches) return;
  // Jumping, not scrolling: a smooth scroll would run the name through every topic on the way.
  e.preventDefault();
  history.pushState(null, '', a.hash);
  document.querySelector(a.hash).scrollIntoView({ behavior: 'instant' });
  mark();
  show(false);
});
addEventListener('scroll', () => { const was = on; mark(); if (on !== was && !open && !at) settle(); }, { passive: true });
addEventListener('resize', () => { mark(); settle(); });
mark();
settle();

// A clip plays while most of it is on screen, until you pause it. With less motion on, it waits for you to press play.
const calm = matchMedia('(prefers-reduced-motion: reduce)');
for (const clip of document.querySelectorAll('.clip')) {
  const film = clip.querySelector('video'), button = clip.querySelector('button');
  let wanted = !calm.matches, seen = false;
  const run = () => seen && wanted ? film.play().catch(() => {}) : film.pause();
  film.controls = false;
  button.hidden = false;
  button.onclick = film.onclick = () => { wanted = film.paused; run(); };
  for (const e of ['play', 'pause']) film.addEventListener(e, () => button.setAttribute('aria-label', film.paused ? 'Play' : 'Pause'));
  calm.addEventListener('change', () => { if (calm.matches) { wanted = false; run(); } });
  new IntersectionObserver(l => { seen = l.at(-1).isIntersecting; run(); }, { threshold: .6 }).observe(clip);
}
