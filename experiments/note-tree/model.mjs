const order = new Intl.Collator('ru', { numeric: true, sensitivity: 'base' });
const hidden = new Set(['.obsidian', '.git', '.trash']);
export function noteParts(path) {
  if (typeof path !== 'string' || path.length > 4096) return null;
  const parts = path.split('/');
  if (parts.length > 32 || parts.some(p => !p || p === '.' || p === '..' || hidden.has(p.toLowerCase()) ||
      /[<>:"\\|?*\p{Cc}]/u.test(p) || /[. ]$|^ /.test(p))) return null;
  return /\.(?:md|markdown)$/i.test(parts.at(-1)) && !/^\.(?:md|markdown)$/i.test(parts.at(-1)) ? parts : null;
}
export function organize(notes) {
  const root = { folders: new Map(), notes: new Map() };
  for (const [path, content] of notes) {
    const parts = noteParts(path);
    if (!parts) continue;
    let branch = root;
    for (const name of parts.slice(0, -1)) {
      if (!branch.folders.has(name)) branch.folders.set(name, { folders: new Map(), notes: new Map() });
      branch = branch.folders.get(name);
    }
    const filename = parts.at(-1);
    if (branch.notes.has(filename)) throw new Error('Duplicate full path');
    branch.notes.set(filename, { path, title: filename.replace(/\.(?:md|markdown)$/i, ''), content });
  }
  const sorted = entries => [...entries].sort(([a],[b]) => order.compare(a,b) || (a < b ? -1 : a > b ? 1 : 0));
  const emit = n => [
    ...sorted(n.folders).map(([name, value]) => ({ name, children: emit(value) })),
    ...sorted(n.notes).map(([, note]) => note),
  ];
  return emit(root);
}
