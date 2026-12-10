#!/usr/bin/env node
/* Generates the 1024pt App Store icon with no image dependencies.
   Rendered at 4x and box-downsampled, which is what keeps the curves smooth. */
import { deflateSync } from "node:zlib";
import { writeFileSync, mkdirSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const out = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const SIZE = 1024;
const SS = 4;
const N = SIZE * SS;

const INK_TOP = [0x10, 0x13, 0x18];
const INK_BOT = [0x05, 0x06, 0x09];
const AMBER = [0xff, 0xb0, 0x20];
const AMBER_HOT = [0xff, 0xd8, 0x7a];

const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
const clamp01 = (v) => (v < 0 ? 0 : v > 1 ? 1 : v);
const cover = (d, edge, soft) => clamp01((edge - d) / soft);

// The arcs all sit above the lamp, so centring the lamp leaves the group
// riding high with dead space beneath. Drop it so lamp+arcs balance.
const cx = N / 2, cy = N * 0.615;
const core = N * 0.105;
const glow = N * 0.30;
const arcs = [0.195, 0.285, 0.375].map((r) => N * r);
const arcW = N * 0.026;

const buf = Buffer.alloc(N * (1 + N * 3));
let p = 0;

for (let y = 0; y < N; y++) {
  buf[p++] = 0;
  for (let x = 0; x < N; x++) {
    const dx = x - cx, dy = y - cy;
    const d = Math.hypot(dx, dy);

    let c = mix(INK_TOP, INK_BOT, y / N);

    const halo = Math.pow(clamp01(1 - d / glow), 2.2) * 0.55;
    c = mix(c, AMBER, halo);

    const angle = Math.atan2(-dy, dx);
    if (angle > 0.42 && angle < Math.PI - 0.42) {
      for (let i = 0; i < arcs.length; i++) {
        const band = cover(Math.abs(d - arcs[i]), arcW / 2, SS * 1.2);
        if (band > 0) {
          const fade = 0.85 - i * 0.22;
          const ends = Math.pow(Math.sin(angle), 0.6);
          c = mix(c, AMBER, band * fade * ends);
        }
      }
    }

    const lamp = cover(d, core, SS * 1.2);
    if (lamp > 0) c = mix(c, mix(AMBER_HOT, AMBER, clamp01(d / core)), lamp);

    buf[p++] = Math.round(c[0]);
    buf[p++] = Math.round(c[1]);
    buf[p++] = Math.round(c[2]);
  }
}

const final = Buffer.alloc(SIZE * (1 + SIZE * 3));
let q = 0;
for (let y = 0; y < SIZE; y++) {
  final[q++] = 0;
  for (let x = 0; x < SIZE; x++) {
    let r = 0, g = 0, b = 0;
    for (let sy = 0; sy < SS; sy++) {
      const row = (y * SS + sy) * (1 + N * 3) + 1;
      for (let sx = 0; sx < SS; sx++) {
        const i = row + (x * SS + sx) * 3;
        r += buf[i]; g += buf[i + 1]; b += buf[i + 2];
      }
    }
    const n = SS * SS;
    final[q++] = Math.round(r / n);
    final[q++] = Math.round(g / n);
    final[q++] = Math.round(b / n);
  }
}

const table = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
const crc32 = (b) => {
  let c = 0xffffffff;
  for (const byte of b) c = table[(c ^ byte) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
};
const chunk = (type, data) => {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type, "ascii"), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(body));
  return Buffer.concat([len, body, crc]);
};
const ihdr = Buffer.alloc(13);
ihdr.writeUInt32BE(SIZE, 0); ihdr.writeUInt32BE(SIZE, 4);
ihdr[8] = 8; ihdr[9] = 2;

const png = Buffer.concat([
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
  chunk("IHDR", ihdr),
  chunk("IDAT", deflateSync(final, { level: 9 })),
  chunk("IEND", Buffer.alloc(0)),
]);

const dir = resolve(out, "Pager/Assets.xcassets/AppIcon.appiconset");
mkdirSync(dir, { recursive: true });
writeFileSync(resolve(dir, "icon-1024.png"), png);
console.log(`wrote icon-1024.png (${(png.length / 1024).toFixed(0)} kB)`);
