const links = [...document.querySelectorAll('.side li a')], parts = links.map(a => document.querySelector(a.hash)), side = document.querySelector('.side');
let on;

// The topic you're in is the last one whose top has passed a third of the way down the window.
function mark() {
  const end = innerHeight + scrollY >= document.documentElement.scrollHeight - 2;
  const at = end ? parts.length - 1 : Math.max(0, parts.findLastIndex(p => p.getBoundingClientRect().top < innerHeight / 3));
  if (links[at] === on) return;
  on?.removeAttribute('aria-current');
  on = links[at];
  on.setAttribute('aria-current', 'true');
  // On a narrow window the topics are one row that scrolls sideways.
  if (side.scrollWidth > side.clientWidth) side.scrollLeft = on.offsetLeft - side.clientWidth / 2 + on.offsetWidth / 2;
}
addEventListener('scroll', mark, { passive: true });
addEventListener('resize', mark);
mark();
