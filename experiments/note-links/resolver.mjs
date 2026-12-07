import { parseTarget } from './target.mjs';

const noteExt = /\.(md|markdown)$/iu;
const explicitExt = /\.[^./]+$/u;
const badSegment = /[\u0000-\u001f\u007f\\:*?"<>|#]/u;
const byCodepoint = (a, b) => a.path < b.path ? -1 : a.path > b.path ? 1 : 0;
const basename = path => path.slice(path.lastIndexOf('/') + 1);

function validIndexPath(path) {
  return typeof path === 'string' && path.length <= 8192 &&
    path.split('/').every(part => !!part.trim() && part !== '.' && part !== '..' && !badSegment.test(part));
}

function add(index, key, item) {
  if (!index.has(key)) index.set(key, new Set());
  index.get(key).add(item);
}

function relativePath(source, target) {
  const segments = source.split('/').slice(0, -1);
  for (const part of target.split('/')) {
    if (part === '..') {
      if (!segments.length) return null;
      segments.pop();
    } else if (part !== '.') segments.push(part);
  }
  return segments.join('/');
}

function finish(matches, via, path, { anchor, label }) {
  const candidates = [...matches].sort(byCodepoint);
  if (!candidates.length) return { kind: 'missing', via, path, anchor, label };
  if (candidates.length > 1) return { kind: 'ambiguous', via, candidates, anchor, label };
  return { kind: 'resolved', via, target: candidates[0], anchor, label };
}

/**
 * Build a deterministic lookup from a single vault snapshot. No filesystem
 * calls, implicit path rewrites or selection among ambiguous matches.
 * File access, casing semantics and anchor existence remain host concerns.
 */
export function createResolver(entries) {
  const paths = new Map(), names = new Map(), aliases = new Map(), ids = new Set();
  for (const entry of entries) {
    if (!entry || typeof entry.id !== 'string' || !entry.id ||
        !validIndexPath(entry.path) || (entry.aliases !== undefined &&
        (!Array.isArray(entry.aliases) || entry.aliases.some(a => typeof a !== 'string' || !a.trim()))))
      throw new TypeError('invalid note index entry');
    if (paths.has(entry.path) || ids.has(entry.id)) throw new TypeError('duplicate note path or ID');
    const item = Object.freeze({ id: entry.id, path: entry.path });
    paths.set(item.path, item);
    ids.add(item.id);
    const name = basename(item.path);
    add(names, name, item);
    if (noteExt.test(name)) add(names, name.replace(noteExt, ''), item);
    for (const key of entry.aliases ?? []) add(aliases, key, item);
  }

  function lookupPath(path, via, target) {
    const direct = paths.get(path);
    if (direct || explicitExt.test(basename(path))) return finish(direct ? [direct] : [], via, path, target);
    return finish(['.md', '.markdown'].map(ext => paths.get(path + ext)).filter(Boolean), via, path, target);
  }

  return function resolve(format, token, sourcePath) {
    const target = parseTarget(format, token);
    if (target.kind === 'same-note' || target.kind === 'source-relative') {
      if (!paths.has(sourcePath)) return { kind:'invalid', reason:'source-unavailable' };
      if (target.kind === 'same-note') return finish([paths.get(sourcePath)], 'self', sourcePath, target);
      const path = relativePath(sourcePath, target.path);
      return path === null ? { kind:'invalid', reason:'outside-vault' } : lookupPath(path, 'relative', target);
    }
    if (target.kind === 'vault-path') return lookupPath(target.path, 'path', target);
    if (target.kind === 'wiki-name') {
      const byName = names.get(target.path);
      if (byName) return finish(byName, 'name', target.path, target);
      const byAlias = aliases.get(target.path);
      return finish(byAlias ?? [], byAlias ? 'alias' : 'name', target.path, target);
    }
    return target;
  };
}
