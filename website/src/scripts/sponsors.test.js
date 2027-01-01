import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdir, mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import test from 'node:test';
import sharp from 'sharp';
import { syncSponsors } from '../../scripts/sponsors.mjs';
import { checkSheet, columns, downloadSponsors, sponsorCards } from './sponsors.js';

const lists = ['Sources/OmniWM/Resources/sponsors.json', 'website/src/data/sponsors.json'];
const pictures = ['Sources/OmniWM/Resources/sponsors.jpg', 'website/public/credits/sponsors.jpg'];
const root = new URL('../../../', import.meta.url);
const picture = await readFile(new URL(pictures[1], root));
const hash = createHash('sha256').update(picture).digest('hex');
const sponsor = { name: 'Ada', login: 'ada-l', face: { cell: columns + 2, source: hash } };
const list = { format: 1, revision: 2, hidden: 1, faces: hash, sponsors: [sponsor, { name: 'Lin' }, {}] };

function published(data = list, sheet = picture) {
  return async url => {
    switch (url) {
      case 'https://raw.githubusercontent.com/OmniNull/OmniWM-Community/index/sponsors.json':
        return Response.json(data);
      case 'https://raw.githubusercontent.com/OmniNull/OmniWM-Community/index/sponsors.jpg':
        return new Response(sheet);
      default:
        assert.fail(url);
    }
  };
}

test('the site and app ship the same list and matching photo sheet', async () => {
  const json = await readFile(new URL(lists[1], root));
  assert.deepEqual(await readFile(new URL(lists[0], root)), json);
  assert.deepEqual(await readFile(new URL(pictures[0], root)), picture);
  const shipped = JSON.parse(json);
  assert.equal(shipped.faces, hash);
  const { width, height } = await sharp(picture).metadata();
  checkSheet(shipped, width, height);
  assert.throws(() => checkSheet(shipped, width / 2, height), /dimensions/);
  assert.equal(sponsorCards(shipped).length, shipped.sponsors.length);
});

test('names are plain text, places follow the list and pictures follow the cell', () => {
  const name = '<b>Ada & Co</b>';
  const cards = sponsorCards({ ...list, sponsors: [{ ...sponsor, name }, ...list.sponsors.slice(1)] });
  assert.equal(cards[0].name, name);
  assert.equal(cards[0].href, 'https://github.com/ada-l');
  assert.equal(cards[0].note, '#1');
  assert.equal(cards[0].position, '--col: -2; --row: -1');
  assert.equal(cards[1].initial, 'L');
  assert.equal(cards[1].note, '#2');
  assert.equal(cards[2].name, 'Private Sponsor');
  assert.equal(cards[2].href, undefined);
  assert.equal(cards[2].position, undefined);
  const unsure = sponsorCards({ ...list, sponsors: [{ ...sponsor, placeIsUnsure: true }] });
  assert.doesNotMatch(unsure[0].note, /#/);
});

test('a bad login, duplicate cell or private portrait invalidates the update', () => {
  for (const sponsors of [[{ ...sponsor, login: '../other' }], [sponsor, sponsor], [{ face: sponsor.face }]]) {
    assert.throws(() => sponsorCards({ ...list, sponsors }), /Invalid/);
  }
});

test('only a newer revision needs a picture', async () => {
  const request = published();
  for (const revision of [list.revision, list.revision + 1]) {
    const result = await downloadSponsors(revision, url => {
      assert.ok(url.endsWith('sponsors.json'));
      return request(url);
    });
    assert.equal(result, undefined);
  }
  const newer = await downloadSponsors(list.revision - 1, request);
  assert.equal(newer.cards[0].name, sponsor.name);
  await assert.rejects(downloadSponsors(0, () => new Response(null, { status: 404 })), /404/);
});

test('make sponsors writes the published bytes to both destinations only after verification', async t => {
  const folder = await mkdtemp(join(tmpdir(), 'omniwm-sponsors-'));
  t.after(() => rm(folder, { recursive: true, force: true }));
  for (const path of [...lists, ...pictures]) await mkdir(join(folder, dirname(path)), { recursive: true });
  await syncSponsors(folder, published());
  const newer = { ...list, revision: list.revision + 1 };
  await assert.rejects(syncSponsors(folder, published(newer, 'other picture')), /does not match/);
  for (const path of lists) assert.equal(await readFile(join(folder, path), 'utf8'), JSON.stringify(list));
  for (const path of pictures) assert.deepEqual(await readFile(join(folder, path)), picture);
});
