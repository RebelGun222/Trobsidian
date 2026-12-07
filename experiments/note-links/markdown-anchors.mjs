import { fromMarkdown } from 'mdast-util-from-markdown';
import { frontmatterFromMarkdown } from 'mdast-util-frontmatter';
import { frontmatter } from 'micromark-extension-frontmatter';
import { createAnchorIndex } from './anchors.mjs';

const syntax = {
  extensions: [frontmatter('yaml')],
  mdastExtensions: [frontmatterFromMarkdown('yaml')],
};
const eligible = new Set(['paragraph', 'list', 'blockquote', 'code']);
const blankGap = /^[ \t]*\n[ \t]*\n[ \t\n]*$/u;

function headingText(node) {
  switch (node.type) {
    case 'text':
    case 'inlineCode': return node.value ?? '';
    case 'image':
    case 'imageReference': return node.alt ?? '';
    case 'break': return ' ';
    case 'html': return '';
    default: return (node.children ?? []).map(headingText).join('');
  }
}

function collect(source, root, offset) {
  const anchors = [];
  const start = node => node.position.start.offset + offset;
  const end = node => node.position.end.offset + offset;
  const range = node => [start(node), end(node)];
  const raw = node => source.slice(start(node), end(node));
  const gap = (prev, next) => blankGap.test(source.slice(end(prev), start(next)).replace(/\r\n?/gu, '\n'));

  function inlineId(paragraph) {
    const tail = paragraph.children.at(-1);
    // Inspect the raw text token so escaped carets and entity-encoded carets
    // are not identifiers merely because the display text decodes to "^".
    if (tail?.type !== 'text') return null;
    return /[ \t]+\^([A-Za-z0-9-]+)[ \t]*$/u.exec(raw(tail))?.[1] ?? null;
  }

  function addInline(paragraph, block) {
    const id = inlineId(paragraph);
    if (id) anchors.push({ kind:'block', id, range:range(block) });
  }

  function listItems(list) {
    for (const item of list.children) {
      for (const child of item.children) {
        if (child.type === 'paragraph') addInline(child, item);
        else if (child.type === 'list') listItems(child);
      }
    }
  }

  for (const [i, node] of root.children.entries()) {
    if (node.type === 'heading') {
      anchors.push({kind:'heading',level:node.depth,text:headingText(node),range:range(node)});
    } else if (node.type === 'list') {
      listItems(node);
    } else if (node.type === 'paragraph') {
      const standalone = /^\^([A-Za-z0-9-]+)[ \t]*$/u.exec(raw(node));
      if (!standalone) {
        addInline(node, node);
      } else {
        const previous = root.children[i-1], next = root.children[i+1];
        const precedingMarker = previous?.type === 'paragraph' && /^\^([A-Za-z0-9-]+)[ \t]*$/u.test(raw(previous));
        if (previous && eligible.has(previous.type) && !precedingMarker &&
            gap(previous, node) && (!next || gap(node, next))) {
          anchors.push({kind:'block',id:standalone[1],range:range(previous)});
        }
      }
    }
  }
  return anchors;
}

/** Parse UTF-16 Markdown and adapt the parser's structural positions for navigation. */
export function indexMarkdown(source, revision) {
  if (typeof source !== 'string' || source.length > 1_000_000)
    throw new TypeError('unsupported Markdown snapshot');
  const offset = source.charCodeAt(0) === 0xfeff ? 1 : 0;
  const ast = fromMarkdown(source.slice(offset), syntax);
  return createAnchorIndex({source, revision}, collect(source, ast, offset));
}
