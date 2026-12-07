const controls = /[\u0000-\u001f\u007f]/u;
const unsafeSegment = /[\\/:*?"<>|#]/u;
const result = (kind, path, anchor, label) => ({ kind, path, anchor, label });
const invalid = () => ({ kind: 'invalid' });
const unsupported = () => ({ kind: 'unsupported' });

function decode(value, format) {
  return format === 'markdown' ? decodeURIComponent(value) : value;
}

function readAnchor(raw, format) {
  if (raw === null) return null;
  const parts = raw.split('#').map(part => decode(part, format));
  if (parts.some(part => !part.trim() || controls.test(part))) throw new Error('invalid anchor');
  if (parts[0].startsWith('^')) {
    if (parts.length !== 1 || !/^\^[A-Za-z0-9-]+$/u.test(parts[0])) throw new Error('invalid block id');
    return { kind: 'block', id: parts[0].slice(1) };
  }
  return { kind: 'headings', parts };
}

function readPath(raw, format) {
  const segments = raw.split('/');
  const relative = format === 'markdown' && (segments[0] === '.' || segments[0] === '..');
  let i = relative && segments[0] === '.' ? 1 : 0;
  if (relative && i === 0) while (segments[i] === '..') ++i;
  if (i === segments.length) throw new Error('missing target');
  const path = [...segments.slice(0, i)];
  for (; i < segments.length; i++) {
    const part = decode(segments[i], format);
    if (!part.trim() || part === '.' || part === '..' || controls.test(part) || unsafeSegment.test(part))
      throw new Error('invalid path segment');
    path.push(part);
  }
  return {
    kind: relative ? 'source-relative' : format === 'wiki' && path.length === 1 ? 'wiki-name' : 'vault-path',
    path: path.join('/'),
  };
}

/**
 * Classify a destination token already extracted by a Markdown parser.
 * This intentionally does not resolve files, follow URLs or grant filesystem access.
 */
export function parseTarget(format, token) {
  if (!['wiki', 'markdown'].includes(format) || typeof token !== 'string' ||
      !token.length || token.length > 8192 || controls.test(token)) return invalid();

  if (format === 'markdown' && /^https?:\/\//iu.test(token)) {
    try {
      const url = new URL(token);
      if (url.hostname && !url.username && !url.password) return { kind: 'external' };
    } catch { /* malformed URL */ }
    return invalid();
  }

  let label = null;
  let destination = token;
  if (format === 'wiki') {
    const fields = destination.split('|');
    if (fields.length > 2 || (fields.length === 2 && !fields[1].trim())) return invalid();
    [destination, label = null] = fields;
    if (destination.startsWith('##') || destination.startsWith('^^')) return unsupported();
  }
  const split = destination.indexOf('#');
  const rawPath = split < 0 ? destination : destination.slice(0, split);
  try {
    const anchor = readAnchor(split < 0 ? null : destination.slice(split + 1), format);
    if (!rawPath) return anchor ? result('same-note', null, anchor, label) : invalid();
    const target = readPath(rawPath, format);
    return result(target.kind, target.path, anchor, label);
  } catch {
    return invalid();
  }
}
