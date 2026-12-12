#!/usr/bin/env node
/* App icon — "07 Signal lamp" from the design system, paper colourway.
   A red lamp with two pairs of opposing arcs, drawn flat with butt ends.

   Paper ground with ink arcs, so the icon matches the app it opens: every
   screen inside is paper, and a near-black tile was the only dark surface
   anywhere in the product. Pass --ink for the old dark colourway.

   The artwork is pure geometry: both ring pairs are concentric with the
   lamp (r=160 and r=260 about 512,512), each a 90° arc on the left and
   right, stroked 64 wide. That makes an exact rasteriser simpler and
   sharper than tracing SVG paths. Rendered at 4x and downsampled. */
import { deflateSync } from "node:zlib";
import { writeFileSync, mkdirSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const out = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const SIZE = 1024;
const SS = 4;
const N = SIZE * SS;

const INK = [0x20, 0x1e, 0x1d];
const PAPER = [0xf3, 0xf2, 0xf2];
const ACCENT = [0xec, 0x30, 0x13];

/* cw-paper by default; cw-ink behind --ink. Only the ground and the arcs
   swap — the lamp is the accent in both, because that is the signal. */
const inkColourway = process.argv.includes("--ink");
const BG = inkColourway ? INK : PAPER;
const FG = inkColourway ? PAPER : INK;
const AC = ACCENT;

const C = 512;          // centre, in design units
const LAMP = 92;
const STROKE = 64;
const RINGS = [
  { r: 160, alpha: 0.85 },
  { r: 260, alpha: 0.40 },
];

const unit = N / 1024;  // design units -> supersampled pixels
const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
const clamp01 = (v) => (v < 0 ? 0 : v > 1 ? 1 : v);
/** Soft coverage across roughly one supersampled pixel. */
const edge = (d, limit) => clamp01((limit - d) / (SS * 0.75));

/** Each ring is drawn only on the left and right quadrants. */
function inArcSpan(degrees) {
  const a = Math.abs(degrees);
  return a <= 45 || a >= 135;
}

const buf = Buffer.alloc(N * (1 + N * 3));
let p = 0;

for (let y = 0; y < N; y++) {
  buf[p++] = 0; // PNG filter: none
  for (let x = 0; x < N; x++) {
    const dx = x + 0.5 - C * unit;
    const dy = y + 0.5 - C * unit;
    const d = Math.hypot(dx, dy);

    let c = BG;

    for (const ring of RINGS) {
      const band = edge(Math.abs(d - ring.r * unit), (STROKE / 2) * unit);
      if (band <= 0) continue;
      const degrees = (Math.atan2(dy, dx) * 180) / Math.PI;
      if (!inArcSpan(degrees)) continue;
      c = mix(c, FG, band * ring.alpha);
    }

    const lamp = edge(d, LAMP * unit);
    if (lamp > 0) c = mix(c, AC, lamp);

    buf[p++] = Math.round(c[0]);
    buf[p++] = Math.round(c[1]);
    buf[p++] = Math.round(c[2]);
  }
}

/* Box-downsample to final size. */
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
