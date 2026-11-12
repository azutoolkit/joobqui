// A remark plugin for the Markdown in src/legal/: replaces {{token}} with the value of the same name in legalConfig, in
// text, inline code, link addresses, link titles and image alt text. An unknown token stops the build (a typo must not
// be published), and so does a {{token}} in raw HTML or a code block, where it would be left as written.
import { legalConfig } from '../legal/legal-config.mjs';

const TOKEN = /\{\{\s*([A-Za-z][A-Za-z0-9]*)\s*\}\}/g;

function replace(text, file) {
  return text.replace(TOKEN, (_, name) => {
    if (!Object.hasOwn(legalConfig, name)) throw new Error(`${file}: unknown legal token {{${name}}}; known: ${Object.keys(legalConfig).join(', ')}`);
    return String(legalConfig[name]);
  });
}

function walk(node, file) {
  if (node.type === 'html' || node.type === 'code') {
    if (typeof node.value === 'string' && TOKEN.test(node.value)) throw new Error(`${file}: a {{token}} in ${node.type === 'html' ? 'raw HTML' : 'a code block'} is not replaced; use a Markdown link or text`);
    TOKEN.lastIndex = 0;
  } else {
    for (const key of ['value', 'url', 'title', 'alt']) if (typeof node[key] === 'string') node[key] = replace(node[key], file);
  }
  for (const child of node.children ?? []) walk(child, file);
}

export function remarkLegalTokens() {
  return (tree, file) => {
    if (String(file.path ?? '').replaceAll('\\', '/').includes('/src/legal/')) walk(tree, file.path);
  };
}
