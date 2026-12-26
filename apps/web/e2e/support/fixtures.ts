import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import type { SeedArchiveKey } from './state';

export interface SeedArchiveSpec {
  key: SeedArchiveKey;
  title: string;
  filename: string;
  pageCount: number;
  color: [number, number, number];
}

export const SEED_CATEGORY_NAME = 'E2E Demo';
export const SEED_TANKOUBON_NAME = 'E2E Collection';

export const SEED_ARCHIVES: SeedArchiveSpec[] = [
  { key: 'moonlight', title: 'Moonlight_Test_Comic', filename: 'Moonlight_Test_Comic.cbz', pageCount: 4, color: [200, 60, 60] },
  { key: 'starAtlas', title: 'Star_Atlas_Test_Comic', filename: 'Star_Atlas_Test_Comic.cbz', pageCount: 3, color: [60, 140, 200] },
  { key: 'hiddenGarden', title: 'Hidden_Garden_Test_Comic', filename: 'Hidden_Garden_Test_Comic.cbz', pageCount: 5, color: [70, 170, 100] },
];

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n += 1) {
    let c = n;
    for (let k = 0; k < 8; k += 1) {
      c = (c & 1) !== 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(buf: Buffer): number {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i += 1) {
    c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function pngChunk(type: string, data: Buffer): Buffer {
  const typeBuf = Buffer.from(type, 'ascii');
  const length = Buffer.alloc(4);
  length.writeUInt32BE(data.length, 0);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
  return Buffer.concat([length, typeBuf, data, crc]);
}

export function makePng(width: number, height: number, color: [number, number, number], pageIndex: number): Buffer {
  const row = Buffer.alloc(width * 3 + 1);
  row[0] = 0; // filter: none
  const stripe = Math.max(40, Math.floor(width / 12));
  for (let x = 0; x < width; x += 1) {
    const band = Math.floor(x / stripe) % 2 === 0;
    const shade = band ? 1 : 0.82;
    row[1 + x * 3] = Math.min(255, Math.round(color[0] * shade));
    row[2 + x * 3] = Math.min(255, Math.round(color[1] * shade));
    row[3 + x * 3] = Math.min(255, Math.round(color[2] * shade));
  }
  const raw = Buffer.alloc((width * 3 + 1) * height);
  for (let y = 0; y < height; y += 1) {
    row.copy(raw, y * row.length);
  }
  // A solid band whose vertical position encodes the page number, so pages are visually distinct.
  const markerY = Math.floor(((pageIndex % 10) + 1) * (height / 11));
  const markerHeight = Math.floor(height / 18);
  const marker = Buffer.alloc(width * 3 + 1);
  marker[0] = 0;
  for (let x = 0; x < width; x += 1) {
    marker[1 + x * 3] = 255;
    marker[2 + x * 3] = 255;
    marker[3 + x * 3] = 255;
  }
  marker.copy(raw, Math.min(height - 1, markerY) * row.length);
  const end = Math.min(height, markerY + markerHeight);
  for (let y = Math.min(height - 1, markerY) + 1; y < end; y += 1) {
    marker.copy(raw, y * row.length);
  }

  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 2; // color type: truecolor
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;
  const idat = zlib.deflateSync(raw, { level: 6 });
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    pngChunk('IHDR', ihdr),
    pngChunk('IDAT', idat),
    pngChunk('IEND', Buffer.alloc(0)),
  ]);
}

interface ZipEntry {
  name: string;
  data: Buffer;
}

export function makeZip(entries: ZipEntry[]): Buffer {
  const locals: Buffer[] = [];
  const centrals: Buffer[] = [];
  let offset = 0;
  const dosTime = 0;
  const dosDate = 0x21; // 1980-01-01, deterministic so archive bytes are reproducible
  for (const entry of entries) {
    const nameBuf = Buffer.from(entry.name, 'utf8');
    const crc = crc32(entry.data);
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4); // version needed
    local.writeUInt16LE(0x0800, 6); // UTF-8 names
    local.writeUInt16LE(0, 8); // stored
    local.writeUInt16LE(dosTime, 10);
    local.writeUInt16LE(dosDate, 12);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(entry.data.length, 18);
    local.writeUInt32LE(entry.data.length, 22);
    local.writeUInt16LE(nameBuf.length, 26);
    local.writeUInt16LE(0, 28);
    locals.push(local, nameBuf, entry.data);

    const central = Buffer.alloc(46);
    central.writeUInt32LE(0x02014b50, 0);
    central.writeUInt16LE(20, 4); // version made by
    central.writeUInt16LE(20, 6); // version needed
    central.writeUInt16LE(0x0800, 8);
    central.writeUInt16LE(0, 10);
    central.writeUInt16LE(dosTime, 12);
    central.writeUInt16LE(dosDate, 14);
    central.writeUInt32LE(crc, 16);
    central.writeUInt32LE(entry.data.length, 20);
    central.writeUInt32LE(entry.data.length, 24);
    central.writeUInt16LE(nameBuf.length, 28);
    central.writeUInt16LE(0, 30); // extra length
    central.writeUInt16LE(0, 32); // comment length
    central.writeUInt16LE(0, 34); // disk number
    central.writeUInt16LE(0, 36); // internal attrs
    central.writeUInt32LE(0, 38); // external attrs
    central.writeUInt32LE(offset, 42);
    centrals.push(central, nameBuf);

    offset += local.length + nameBuf.length + entry.data.length;
  }
  const centralDir = Buffer.concat(centrals);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4);
  eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(centralDir.length, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20);
  return Buffer.concat([...locals, centralDir, eocd]);
}

export function generateSeedLibrary(libraryDir: string): void {
  fs.mkdirSync(libraryDir, { recursive: true });
  for (const spec of SEED_ARCHIVES) {
    const pages: ZipEntry[] = [];
    for (let index = 0; index < spec.pageCount; index += 1) {
      pages.push({
        name: `${String(index + 1).padStart(3, '0')}.png`,
        data: makePng(600, 900, spec.color, index),
      });
    }
    fs.writeFileSync(path.join(libraryDir, spec.filename), makeZip(pages));
  }
}
