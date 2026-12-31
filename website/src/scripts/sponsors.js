const index = 'https://raw.githubusercontent.com/OmniNull/OmniWM-Community/index/';
const isDigest = value => typeof value === 'string' && /^[a-f0-9]{64}$/.test(value);
const isLogin = value => typeof value === 'string' && value.length <= 39 && /^[a-z0-9]+(?:-[a-z0-9]+)*$/i.test(value);
const maxSponsors = 5000;
export const columns = 10;
const cellPixels = 128;

export function sponsorCards(list) {
  if (list?.format !== 1 || !Number.isSafeInteger(list.revision) || list.revision < 1 ||
      !Number.isSafeInteger(list.hidden) || list.hidden < 0 || !isDigest(list.faces) ||
      !Array.isArray(list.sponsors) || !list.sponsors.length || list.sponsors.length > maxSponsors) {
    throw new Error('Invalid sponsors.json');
  }

  const cells = new Set();
  return Array.from(list.sponsors, (person, i) => {
    if (!person || typeof person !== 'object' || Array.isArray(person) ||
        (person.name != null && (typeof person.name !== 'string' || !person.name.trim())) ||
        (person.id != null && (!Number.isSafeInteger(person.id) || person.id < 1 || !person.login)) ||
        (person.login != null && !isLogin(person.login)) ||
        (person.placeIsUnsure != null && typeof person.placeIsUnsure !== 'boolean') ||
        (person.name == null && (person.login != null || person.face != null))) {
      throw new Error('Invalid sponsor #' + (i + 1));
    }
    const name = person.name ?? 'Private Sponsor';
    const cell = person.face?.cell;
    if (person.face != null) {
      if (!Number.isInteger(cell) || cell < 0 || cell >= maxSponsors || cells.has(cell) ||
          !isDigest(person.face.source)) {
        throw new Error('Invalid face for sponsor #' + (i + 1));
      }
      cells.add(cell);
    }
    return {
      name,
      href: person.login ? `https://github.com/${person.login}` : undefined,
      note: person.name == null ? 'Make it public on GitHub to be named' : person.placeIsUnsure ? 'Thank you!' : `#${i + 1}`,
      initial: cell == null ? String.fromCodePoint(name.codePointAt(0)) : '',
      position: cell == null ? undefined : `--col: ${-(cell % columns)}; --row: ${-Math.floor(cell / columns)}`,
    };
  });
}

export function checkSheet(list, width, height) {
  const rows = height / cellPixels;
  if (width !== columns * cellPixels || !Number.isInteger(rows) || rows < 1 ||
      list.sponsors.some(person => person.face && person.face.cell >= rows * columns)) {
    throw new Error('Unexpected sponsor picture dimensions');
  }
}

export async function downloadSponsors(revision, request = fetch) {
  async function download(file, limit) {
    const response = await request(index + file, { referrerPolicy: 'no-referrer' });
    if (!response.ok) throw new Error(`${file} returned HTTP ${response.status}`);
    const bytes = await response.arrayBuffer();
    if (!bytes.byteLength || bytes.byteLength > limit) throw new Error('Unexpected size for ' + file);
    return bytes;
  }

  const json = await download('sponsors.json', 2 << 20);
  const list = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(json));
  if (revision > 0 && list.revision <= revision) return;
  const cards = sponsorCards(list);
  const picture = await download('sponsors.jpg', 32 << 20);
  const hash = await crypto.subtle.digest('SHA-256', picture);
  const hex = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, '0')).join('');
  if (hex !== list.faces) throw new Error('sponsors.jpg does not match sponsors.json');
  return { json, picture, cards, list };
}
