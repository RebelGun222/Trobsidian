const blockId = /^[A-Za-z0-9-]+$/u;

function add(index, key, item) {
  let matches = index.get(key);
  if (!matches) index.set(key, matches = []);
  matches.push(item);
}

function splitsPair(source, pos) {
  if (pos <= 0 || pos >= source.length) return false;
  const before = source.charCodeAt(pos - 1), after = source.charCodeAt(pos);
  return before >= 0xd800 && before <= 0xdbff && after >= 0xdc00 && after <= 0xdfff;
}

function readNode(source, n) {
  if (!n || !Array.isArray(n.range) || n.range.length !== 2) throw new TypeError('invalid anchor node');
  const [start, end] = n.range;
  if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) ||
      start < 0 || end <= start || end > source.length ||
      splitsPair(source, start) || splitsPair(source, end)) throw new TypeError('invalid anchor node');
  const range = Object.freeze([start, end]);
  if (n.kind === 'heading' && Number.isInteger(n.level) && n.level >= 1 && n.level <= 6 &&
      typeof n.text === 'string') return { kind:n.kind, level:n.level, text:n.text, range };
  if (n.kind === 'block' && typeof n.id === 'string' && blockId.test(n.id))
    return { kind:n.kind, id:n.id, range };
  throw new TypeError('invalid anchor node');
}

function result(matches) {
  if (!matches) return { kind:'missing' };
  return matches.length === 1 ? { kind:'resolved', target:matches[0] } :
    { kind:'ambiguous', candidates:[...matches] };
}

/**
 * Index records emitted by a Markdown parser, not raw heading-shaped lines.
 * Ranges use UTF-16 indices into the exact source associated with revision.
 */
export function createAnchorIndex({ source, revision }, nodes) {
  if (typeof source !== 'string' || typeof revision !== 'string' || !revision)
    throw new TypeError('invalid anchor index snapshot');
  const headings = new Map(), blocks = new Map(), levels = [], seenBlocks = new Set();
  const ordered = Array.from(nodes, n => readNode(source, n))
    .sort((a, b) => a.range[0] - b.range[0] || a.range[1] - b.range[1]);
  let lastHeading = -1;
  for (const n of ordered) {
    if (n.kind === 'block') {
      const key = JSON.stringify([n.id, n.range[0], n.range[1]]);
      if (seenBlocks.has(key)) continue;
      seenBlocks.add(key);
      add(blocks, n.id, Object.freeze(n));
      continue;
    }
    if (n.range[0] === lastHeading) throw new TypeError('duplicate heading position');
    lastHeading = n.range[0];
    while (levels.length && levels.at(-1).level >= n.level) levels.pop();
    levels.push(n);
    const titlePath = Object.freeze(levels.map(x => x.text));
    const item = Object.freeze({ ...n, titlePath });
    if (n.text.trim()) {
      // The shortest match is the leaf alone; longer ones must be a contiguous suffix.
      for (let i = 0; i < titlePath.length; i++) {
        const path = titlePath.slice(i);
        if (path.every(part => part.trim())) add(headings, JSON.stringify(path), item);
      }
    }
  }

  return function locate(anchor, currentRevision) {
    if (currentRevision !== revision) return { kind:'stale' };
    if (anchor?.kind === 'block' && typeof anchor.id === 'string' && blockId.test(anchor.id))
      return result(blocks.get(anchor.id));
    if (anchor?.kind === 'headings' && Array.isArray(anchor.parts) &&
        anchor.parts.length > 0 && anchor.parts.length <= 6 &&
        Array.from(anchor.parts).every(part => typeof part === 'string' && part.trim()))
      return result(headings.get(JSON.stringify(anchor.parts)));
    return { kind:'invalid' };
  };
}
