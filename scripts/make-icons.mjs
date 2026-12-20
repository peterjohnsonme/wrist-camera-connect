// Draws the app icon and writes every file the two apps need:
//   assets/AppIcon.icns   the Mac app's icon (scripts/build-macos-app.sh copies it into the .app)
//   assets/AppIcon.ico    the Windows icon (the installer's uninstall entry uses it)
//   assets/AppIcon.res    the same icon as a Windows resource, linked into the .exe (Package.swift)
//   assets/AppIcon.svg    the Mac artwork, AppIcon-windows.svg the Windows one, for reference
// The artwork is defined here, in code, so it can be changed and regenerated in one step:
//   node scripts/make-icons.mjs [--preview DIR]
// Needs Node and Playwright's Chromium (npm install -g playwright && npx playwright install chromium).

import { createRequire } from 'node:module';
import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const { chromium } = createRequire(import.meta.url)('playwright');   // a local or global install
const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const assets = join(root, 'assets');

// ---- Artwork --------------------------------------------------------------------------------

// The photo on the watch's screen: a 12 x 12 picture in the LCD's four shades
// (0 = background ... 3 = darkest): a sun over a near hill and a far one.
const PHOTO = [
  '000000000000',
  '000000012210',
  '000000122221',
  '000000122221',
  '000000122221',
  '000000012210',
  '000300000000',
  '003330000110',
  '033333001111',
  '333333311111',
  '333333333311',
  '333333333333',
];
const LCD = ['#B4B9A3', '#8F9480', '#5D6153', '#2C2F28'];

/**
 * The WQV-1 from the front, drawn from a photo of the watch: a gunmetal case with cut
 * corners and two buttons each side, the black lens hood on top, the LCD in a black bezel,
 * and the silver shutter bar below it. No maker's marks.
 *
 * plate:  on the macOS rounded-square background (the Mac icon), or alone (Windows).
 * simple: fewer details, for 16 to 32 pixel Windows icons.
 */
function svg({ plate, simple }) {
  const cx = 512;
  // Without the plate the watch is drawn larger, to fill the square as Windows icons do.
  const zoom = plate ? 1 : 1.22;

  let photo = '';
  const lx = 367, ly = 383, lcd = 290, cell = lcd / PHOTO.length;
  if (!simple) {
    PHOTO.forEach((row, y) => [...row].forEach((v, x) => {
      if (v !== '0') photo += `<rect x="${lx + x * cell}" y="${ly + y * cell}" width="${cell + 2}" height="${cell + 2}" fill="${LCD[+v]}"/>`;
    }));
  } else {
    // A big sun and one hill still read at 16 pixels.
    photo = `<circle cx="${lx + lcd * 0.7}" cy="${ly + lcd * 0.3}" r="${lcd * 0.17}" fill="${LCD[2]}"/>
      <path d="M${lx} ${ly + lcd} V${ly + lcd * 0.7} L${lx + lcd * 0.33} ${ly + lcd * 0.46} L${lx + lcd} ${ly + lcd * 0.84} V${ly + lcd} Z" fill="${LCD[3]}"/>`;
  }

  const strap = plate
    ? `<rect x="${cx - 165}" y="60" width="330" height="904" fill="url(#strap)"/>`
    : `<rect x="${cx - 165}" y="150" width="330" height="724" rx="44" fill="url(#strap)"/>`;

  const buttons = simple ? '' : [430, 600].map((y) =>
    `<rect x="232" y="${y}" width="30" height="74" rx="8" fill="#555B64"/>
     <rect x="762" y="${y}" width="30" height="74" rx="8" fill="#555B64"/>`).join('');

  const plateEl = plate ? `
      <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="#9CCBF6"/><stop offset="1" stop-color="#4C86D9"/>
      </linearGradient>
      <filter id="shadow" x="-10%" y="-10%" width="120%" height="130%">
        <feDropShadow dx="0" dy="12" stdDeviation="14" flood-opacity="0.28"/>
      </filter>
      <filter id="lift" x="-20%" y="-20%" width="140%" height="140%">
        <feDropShadow dx="0" dy="10" stdDeviation="12" flood-opacity="0.35"/>
      </filter>
      <clipPath id="plate"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>` : '';

  return `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <defs>${plateEl}
    <linearGradient id="case" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#7A808A"/><stop offset="0.5" stop-color="#5A6069"/><stop offset="1" stop-color="#3C4148"/>
    </linearGradient>
    <linearGradient id="strap" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#17181B"/><stop offset="0.5" stop-color="#2B2D32"/><stop offset="1" stop-color="#17181B"/>
    </linearGradient>
    <linearGradient id="silver" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#F7F8FA"/><stop offset="0.5" stop-color="#B7BDC5"/><stop offset="1" stop-color="#E4E7EB"/>
    </linearGradient>
    <linearGradient id="lcd" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#BEC3AD"/><stop offset="1" stop-color="#A9AE98"/>
    </linearGradient>
  </defs>
  ${plate ? '<rect x="100" y="100" width="824" height="824" rx="185" fill="url(#bg)" filter="url(#shadow)"/>' : ''}
  <g ${plate ? 'clip-path="url(#plate)"' : ''}>
   <g transform="translate(512 512) scale(${zoom}) translate(-512 -512)">
    ${strap}
    <g ${plate ? 'filter="url(#lift)"' : ''}>
      ${buttons}
      <!-- case, its corners cut -->
      <path d="M318 278 H706 L772 344 V744 L716 800 H308 L252 744 V344 Z" fill="url(#case)"
            stroke="#33373D" stroke-width="${simple ? 16 : 6}" stroke-linejoin="round"/>
      <!-- lens hood -->
      <path d="M318 226 Q318 206 340 206 H684 Q706 206 706 226 V318 Q512 282 318 318 Z" fill="#141518"/>
      ${simple ? '' : '<path d="M512 222 L530 252 H494 Z" fill="#7D97D4"/>'}
      <!-- bezel and screen -->
      <path d="M330 350 H694 L686 712 H338 Z" fill="#0E0F11" stroke="#2A2D32" stroke-width="4"/>
      <rect x="${lx}" y="${ly}" width="${lcd}" height="${lcd}" rx="6" fill="url(#lcd)"/>
      <clipPath id="screen"><rect x="${lx}" y="${ly}" width="${lcd}" height="${lcd}" rx="6"/></clipPath>
      <g clip-path="url(#screen)">${photo}</g>
      <!-- shutter bar -->
      <rect x="414" y="728" width="196" height="54" rx="12" fill="#2C3036"/>
      <rect x="426" y="738" width="172" height="34" rx="8" fill="url(#silver)"/>
    </g>
   </g>
  </g>
</svg>`;
}

// ---- Rendering ------------------------------------------------------------------------------

const browser = await chromium.launch();
const page = await browser.newPage({ deviceScaleFactor: 1 });
async function png(markup, size) {
  await page.setViewportSize({ width: size, height: size });
  await page.setContent(`<html><body style="margin:0;background:transparent">
    <img src="data:image/svg+xml;base64,${Buffer.from(markup).toString('base64')}" width="${size}" height="${size}" style="display:block"></body></html>`);
  await page.waitForFunction(() => document.images[0].complete);
  return page.screenshot({ omitBackground: true, clip: { x: 0, y: 0, width: size, height: size } });
}

const mac = svg({ plate: true, simple: false });
const win = svg({ plate: false, simple: false });
const winSmall = svg({ plate: false, simple: true });

// ---- File formats ---------------------------------------------------------------------------

// .icns: 'icns', total length, then (type, length, PNG) entries. PNG data works for every size.
async function icns() {
  const entries = [['icp4', 16], ['icp5', 32], ['icp6', 64], ['ic07', 128], ['ic08', 256], ['ic09', 512],
                   ['ic10', 1024], ['ic11', 32], ['ic12', 64], ['ic13', 256], ['ic14', 512]];
  const parts = [];
  for (const [type, size] of entries) {
    const data = await png(mac, size);
    const head = Buffer.alloc(8);
    head.write(type, 0, 'ascii');
    head.writeUInt32BE(data.length + 8, 4);
    parts.push(head, data);
  }
  const body = Buffer.concat(parts);
  const head = Buffer.alloc(8);
  head.write('icns', 0, 'ascii');
  head.writeUInt32BE(body.length + 8, 4);
  return Buffer.concat([head, body]);
}

// Windows icon images, PNG-compressed (supported since Vista); small sizes use the simple artwork.
const WIN_SIZES = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256];
async function windowsImages() {
  const images = [];
  for (const size of WIN_SIZES) images.push({ size, data: await png(size <= 32 ? winSmall : win, size) });
  return images;
}

// .ico: ICONDIR, then one 16-byte ICONDIRENTRY per image, then the images.
function ico(images) {
  const dir = Buffer.alloc(6 + 16 * images.length);
  dir.writeUInt16LE(0, 0); dir.writeUInt16LE(1, 2); dir.writeUInt16LE(images.length, 4);
  let offset = dir.length;
  images.forEach(({ size, data }, i) => {
    const e = 6 + 16 * i;
    dir.writeUInt8(size >= 256 ? 0 : size, e);
    dir.writeUInt8(size >= 256 ? 0 : size, e + 1);
    dir.writeUInt16LE(1, e + 4);            // planes
    dir.writeUInt16LE(32, e + 6);           // bits per pixel
    dir.writeUInt32LE(data.length, e + 8);
    dir.writeUInt32LE(offset, e + 12);
    offset += data.length;
  });
  return Buffer.concat([dir, ...images.map((i) => i.data)]);
}

// .res (what rc.exe makes): an empty first entry, then one RT_ICON per image and an
// RT_GROUP_ICON with ID 1, the ID the window class loads and Explorer shows.
function res(images) {
  const entry = (type, name, data) => {
    const header = Buffer.alloc(32);
    header.writeUInt32LE(data.length, 0);   // DataSize
    header.writeUInt32LE(32, 4);            // HeaderSize
    header.writeUInt16LE(0xFFFF, 8); header.writeUInt16LE(type, 10);
    header.writeUInt16LE(0xFFFF, 12); header.writeUInt16LE(name, 14);
    header.writeUInt32LE(0, 16);            // DataVersion
    header.writeUInt16LE(type === 14 ? 0x1030 : 0x1010, 20);   // MOVEABLE | PURE (| DISCARDABLE)
    header.writeUInt16LE(0x0409, 22);       // LANG_ENGLISH, SUBLANG_ENGLISH_US
    header.writeUInt32LE(0, 24); header.writeUInt32LE(0, 28);
    const pad = Buffer.alloc((4 - (data.length % 4)) % 4);
    return Buffer.concat([header, data, pad]);
  };
  const empty = Buffer.alloc(32);
  empty.writeUInt32LE(0, 0); empty.writeUInt32LE(32, 4);
  empty.writeUInt16LE(0xFFFF, 8); empty.writeUInt16LE(0, 10);
  empty.writeUInt16LE(0xFFFF, 12); empty.writeUInt16LE(0, 14);
  const icons = images.map(({ data }, i) => entry(3, i + 1, data));          // RT_ICON
  const group = Buffer.alloc(6 + 14 * images.length);
  group.writeUInt16LE(0, 0); group.writeUInt16LE(1, 2); group.writeUInt16LE(images.length, 4);
  images.forEach(({ size, data }, i) => {
    const e = 6 + 14 * i;
    group.writeUInt8(size >= 256 ? 0 : size, e);
    group.writeUInt8(size >= 256 ? 0 : size, e + 1);
    group.writeUInt16LE(1, e + 4);
    group.writeUInt16LE(32, e + 6);
    group.writeUInt32LE(data.length, e + 8);
    group.writeUInt16LE(i + 1, e + 12);      // the RT_ICON's ID
  });
  return Buffer.concat([empty, ...icons, entry(14, 1, group)]);   // RT_GROUP_ICON
}

// ---- Main -----------------------------------------------------------------------------------

const previewArg = process.argv.indexOf('--preview');
if (previewArg > 0) {
  const dir = process.argv[previewArg + 1];
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, 'mac-1024.png'), await png(mac, 1024));
  writeFileSync(join(dir, 'windows-256.png'), await png(win, 256));
  for (const size of [16, 24, 32, 48]) writeFileSync(join(dir, `windows-${size}.png`), await png(size <= 32 ? winSmall : win, size));
  for (const size of [16, 32, 64, 128]) writeFileSync(join(dir, `mac-${size}.png`), await png(mac, size));
} else {
  mkdirSync(assets, { recursive: true });
  const images = await windowsImages();
  writeFileSync(join(assets, 'AppIcon.svg'), mac);
  writeFileSync(join(assets, 'AppIcon-windows.svg'), win);
  writeFileSync(join(assets, 'AppIcon.icns'), await icns());
  writeFileSync(join(assets, 'AppIcon.ico'), ico(images));
  writeFileSync(join(assets, 'AppIcon.res'), res(images));
  console.log('wrote assets/AppIcon.{svg,icns,ico,res} and AppIcon-windows.svg');
}
await browser.close();
