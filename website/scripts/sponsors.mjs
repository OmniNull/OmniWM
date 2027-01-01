import { rename, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { downloadSponsors } from '../src/scripts/sponsors.js';

export async function syncSponsors(root, request = fetch) {
  const { json, picture } = await downloadSponsors(0, request);
  const files = [
    ['Sources/OmniWM/Resources/sponsors.jpg', picture],
    ['Sources/OmniWM/Resources/sponsors.json', json],
    ['website/public/credits/sponsors.jpg', picture],
    ['website/src/data/sponsors.json', json],
  ];
  const staged = [];
  try {
    for (const [path, data] of files) {
      const target = join(root, path);
      const temporary = target + '.tmp-' + process.pid;
      staged.push([temporary, target]);
      await writeFile(temporary, new Uint8Array(data));
    }
    for (const [temporary, target] of staged) await rename(temporary, target);
  } finally {
    for (const [temporary] of staged) await rm(temporary, { force: true });
  }
}

if (import.meta.main) await syncSponsors(fileURLToPath(new URL('../../', import.meta.url)));
