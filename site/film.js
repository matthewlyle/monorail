const film = document.querySelector('video'), [play, time, sound] = ['play', 'time', 'sound'].map(id => document.getElementById(id));
const shapes = { play: document.getElementById('shape').getAttribute('d'), pause: 'M7.500 4h2A1.500 1.500 0 0 1 11 5.500v13A1.500 1.500 0 0 1 9.500 20h-2A1.500 1.500 0 0 1 6 18.500v-13A1.500 1.500 0 0 1 7.500 4zM14.500 4h2A1.500 1.500 0 0 1 18 5.500v13a1.500 1.500 0 0 1-1.500 1.500h-2a1.500 1.500 0 0 1-1.500-1.500v-13A1.500 1.500 0 0 1 14.500 4z' };
const toggle = () => film.paused ? film.play().catch(() => {}) : film.pause();
let heard = false;

film.controls = false;
for (const x of [play, time, sound]) x.hidden = false;

function show() {
  play.setAttribute('aria-label', film.paused ? 'Play' : 'Pause');
  document.getElementById('shape').setAttribute('d', film.paused ? shapes.play : shapes.pause);
  sound.setAttribute('aria-pressed', !film.muted);
}
function tick() {
  const at = film.currentTime / (film.duration || 1);
  time.value = at * 1000;
  time.style.setProperty('--at', at * 100 + '%');
  time.setAttribute('aria-valuetext', `${Math.round(film.currentTime)} of ${Math.round(film.duration || 0)} seconds`);
}
function turnSound() {
  film.muted = !film.muted;
  // It's cut to its music, so the first time it's heard it starts again.
  if (!film.muted && !heard) { heard = true; film.currentTime = 0; film.play().catch(() => {}); }
}

play.onclick = film.onclick = toggle;
sound.onclick = turnSound;
time.oninput = () => { film.currentTime = time.value / 1000 * (film.duration || 0); tick(); };
for (const e of ['play', 'pause', 'ended', 'volumechange']) film.addEventListener(e, show);
for (const e of ['timeupdate', 'seeked', 'loadedmetadata']) film.addEventListener(e, tick);
addEventListener('keydown', e => {
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  if (e.key === ' ' && !e.target.closest('button, a')) { e.preventDefault(); toggle(); }
  if (e.key === 'm') turnSound();
});

if (!matchMedia('(prefers-reduced-motion: reduce)').matches) film.play().catch(() => {});
show();

const get = document.querySelector('.get');
get.querySelector('.pill').onclick = () => {
  get.classList.remove('got');
  get.offsetWidth; // Without this a second click doesn't start it again.
  get.classList.add('got');
};
// The ring is the last to finish.
get.addEventListener('animationend', e => { if (e.animationName === 'ring') get.classList.remove('got'); });
