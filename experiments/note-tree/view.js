const files = document.getElementById('files');
const note = document.getElementById('note');
const toggle = document.getElementById('browse');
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
  visibleTree(open);
  if (open) (current ?? files.querySelector('summary, button'))?.focus();
});
function renderReading(entry, button) {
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
  note.scrollTop = 0;
  if (narrow.matches) {
    visibleTree(false);
    heading.focus();
  }
}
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
      button.addEventListener('click', () => renderReading(entry, button));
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
