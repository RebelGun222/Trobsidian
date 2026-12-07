const files = document.getElementById('files');
const note = document.getElementById('note');
const toggle = document.getElementById('browse');
const back = document.getElementById('back');
const forward = document.getElementById('forward');
const visits = [];
const MAX_HISTORY = 64;
let visit = -1;
const layout = document.querySelector('.workspace');
const narrow = matchMedia('(max-width: 650px)');
let current = null;
const el = (type, text) => {
  const node = document.createElement(type);
  if (text !== undefined) node.textContent = text;
  return node;
};
function visibleTree(visible) {
  layout.classList.toggle('show-files', visible);
  toggle.setAttribute('aria-expanded', String(visible));
}
toggle.addEventListener('click', () => {
  const open = toggle.getAttribute('aria-expanded') !== 'true';
  if (open) rememberScroll();
  visibleTree(open);
  if (open) (current ?? files.querySelector('summary, button'))?.focus();
  else if (visit >= 0) drawVisit(true);
});
function renderReading(entry, button, scroll = 0, focus = false) {
  current?.removeAttribute('aria-current');
  current = button;
  button.setAttribute('aria-current', 'page');
  const crumbs = el('p', entry.path);
  crumbs.className = 'breadcrumbs';
  const heading = el('h1', entry.title);
  heading.tabIndex = -1;
  const rendered = [crumbs, heading];
  for (const [tag, text] of entry.content) rendered.push(el(tag === 'h2' ? 'h2' : 'p', text));
  note.replaceChildren(...rendered);
  if (narrow.matches) visibleTree(false);
  if (focus || narrow.matches) heading.focus({ preventScroll: true });
  note.scrollTop = scroll;
}
function rememberScroll() {
  if (visit >= 0 && note.getClientRects().length > 0) visits[visit].scroll = note.scrollTop;
}
function drawVisit(focus) {
  back.disabled = visit <= 0;
  forward.disabled = visit >= visits.length - 1;
  const { entry, button, scroll } = visits[visit];
  renderReading(entry, button, scroll, focus);
}
function openNote(entry, button) {
  rememberScroll();
  if (visits[visit]?.entry.path !== entry.path) {
    visits.splice(visit + 1);
    visits.push({ entry, button, scroll: 0 });
    if (visits.length > MAX_HISTORY) visits.shift();
    visit = visits.length - 1;
  }
  drawVisit(false);
}
function go(delta) {
  const next = visit + delta;
  if (next < 0 || next >= visits.length) return;
  rememberScroll();
  visit = next;
  drawVisit(true);
}
back.addEventListener('click', () => go(-1));
forward.addEventListener('click', () => go(1));

function makeList(entries) {
  const list = el('ul');
  for (const entry of entries) {
    const li = el('li');
    if ('children' in entry) {
      const details = el('details');
      details.append(el('summary', entry.name), makeList(entry.children));
      li.append(details);
    } else {
      const button = el('button', entry.title);
      button.type = 'button';
      button.title = entry.path;
      button.addEventListener('click', () => openNote(entry, button));
      li.append(button);
    }
    list.append(li);
  }
  return list;
}
narrow.addEventListener('change', ({ matches }) => {
  if (matches) visibleTree(!current);
});
files.append(makeList(notes));
visibleTree(true);
