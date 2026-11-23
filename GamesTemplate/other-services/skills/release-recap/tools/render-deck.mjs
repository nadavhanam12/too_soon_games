// Render a Slides deck the way the Slides renderer does (it drops `direction: rtl`), so RTL mistakes show up.
// Usage (from any folder): node GamesTemplate/other-services/skills/release-recap/tools/render-deck.mjs <deckDir> [--pdf <out.pdf>]
//   <deckDir> holds project/deck.json, project/deck.css, project/slides/*.html and img/<file> for each image.
//   Image map: <deckDir>/img/map.json = { "<blob id>": "<file in img/>" } (the /_blob/<id> URLs of the artifact).
// Writes <deckDir>/preview.html (all slides, one under another) and <deckDir>/shots/sNN.png (1920x1080 each);
// with --pdf also a 1600x900-per-page PDF (through Python + Pillow, which must be installed).
// Playwright comes from the bug check's install (GamesTemplate/other-services/bugcheck/node_modules).
import { createRequire } from 'module';
import { readFileSync, writeFileSync, mkdirSync, readdirSync, existsSync } from 'fs';
import { join, dirname, resolve } from 'path';
import { fileURLToPath } from 'url';
import { execFileSync } from 'child_process';

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(resolve(here, '../../../bugcheck/package.json'));
const { chromium } = require('playwright');

const D = resolve(process.argv[2] || '.');
const pdfAt = process.argv.indexOf('--pdf');
const pdfOut = pdfAt > 0 ? resolve(process.argv[pdfAt + 1]) : null;

const deck = JSON.parse(readFileSync(join(D, 'project/deck.json'), 'utf8'));
const map = existsSync(join(D, 'img/map.json')) ? JSON.parse(readFileSync(join(D, 'img/map.json'), 'utf8')) : {};
// The real renderer ignores `direction`; strip it so this preview cannot hide an RTL problem.
const css = readFileSync(join(D, 'project/deck.css'), 'utf8').replace(/direction\s*:\s*rtl\s*;?/g, '');
const fonts = Object.values(deck.faces || {}).filter((f) => f.href).map((f) => `<link rel="stylesheet" href="${f.href}">`).join('');
const base = `* { margin: 0 } body { font: 32px/1.2 sans-serif; background:#555 }
body > section { width: 1920px !important; height: 1080px !important; overflow: hidden !important; box-sizing: border-box !important; position: relative; isolation: isolate; margin-bottom:40px !important }
aside { display: none !important } h1{font-size:96px;font-weight:600} h2{font-size:64px;font-weight:600} h3{font-size:44px;font-weight:600}
table { width: 100%; border-collapse: separate; border-spacing: 0; border: solid #fff3; border-width: 2px 0 0 2px }
th, td { padding: .35em .6em; text-align: left; border: solid #fff3; border-width: 0 2px 2px 0 } x-shape, x-icon { display:block }`;
let slides = '';
for (const id of deck.order) {
  let s = readFileSync(join(D, 'project/slides', `${id}.html`), 'utf8');
  for (const [blob, file] of Object.entries(map)) s = s.split(`/_blob/${blob}`).join(`img/${file}`);
  slides += s + '\n';
}
writeFileSync(join(D, 'preview.html'), `<!doctype html><html><head><meta charset="utf-8">${fonts}<style>${base}</style><style>${css}</style></head><body>${slides}</body></html>`);

const shots = join(D, 'shots');
mkdirSync(shots, { recursive: true });
const b = await chromium.launch();
const page = await (await b.newContext({ viewport: { width: 1920, height: 1080 }, javaScriptEnabled: false })).newPage();
await page.goto('file:///' + join(D, 'preview.html').replace(/\\/g, '/'));
await page.waitForTimeout(1500); // web fonts
const n = await page.locator('body > section').count();
for (let i = 0; i < n; i++) {
  const s = page.locator('body > section').nth(i);
  await s.scrollIntoViewIfNeeded();
  await page.waitForTimeout(250);
  await s.screenshot({ path: join(shots, `s${String(i + 1).padStart(2, '0')}.png`), animations: 'disabled' });
}
await b.close();
console.log(`${n} slides → ${shots}`);

if (pdfOut) {
  const py = `import sys,glob\nfrom PIL import Image\nfs=sorted(glob.glob(sys.argv[1]+'/s*.png'))\nims=[Image.open(f).convert('RGB').resize((1600,900),Image.LANCZOS) for f in fs]\nims[0].save(sys.argv[2],save_all=True,append_images=ims[1:],resolution=150)`;
  execFileSync('python', ['-I', '-c', py, shots, pdfOut], { stdio: 'inherit' });
  console.log(`PDF → ${pdfOut}`);
}
console.log(readdirSync(shots).length ? 'Look at the shots before telling anyone it is fixed.' : '');
