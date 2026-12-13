import assert from 'node:assert/strict';
import { readFileSync, statSync } from 'node:fs';
import test from 'node:test';

const website = new URL('../../', import.meta.url);
const repo = new URL('../', website);

function isFile(base, path) {
  return statSync(new URL(path, base), { throwIfNoEntry: false })?.isFile() ?? false;
}

test('llms.txt links point to docs or published files', () => {
  const index = readFileSync(new URL('public/llms.txt', website), 'utf8');
  const links = [...index.matchAll(/\]\(([^)]+)\)/g)];
  assert.ok(links.length > 0, 'llms.txt must link to documentation');

  for (const [, href] of links) {
    const url = new URL(href);
    if (url.origin === 'https://omniwm.app') {
      const path = url.pathname.slice(1).replace(/\/$/, '');
      const docs = ['.md', '.mdx'].some((extension) =>
        isFile(website, `src/content/docs/${path}${extension}`)
          || isFile(website, `src/content/docs/${path}/index${extension}`),
      );
      assert.ok(
        docs || isFile(website, `public/${path}`),
        `Missing website page or file: ${href}`,
      );
    } else {
      const prefix = '/OmniNull/OmniWM/main/';
      assert.equal(url.origin, 'https://raw.githubusercontent.com', `Unexpected origin: ${href}`);
      assert.ok(url.pathname.startsWith(prefix), `Expected a raw OmniWM main link: ${href}`);
      assert.ok(isFile(repo, url.pathname.slice(prefix.length)), `Missing repository file: ${href}`);
    }
  }
});
