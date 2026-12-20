// aq.mjs [secs] [numFish] [extra chromium args...]: WebGL Aquarium (webglsamples.org) headed in Playwright Chromium,
// reports requestAnimationFrame fps per second. Env passes through to the GPU process (XEMTL_ICD_LIB etc.).
import { chromium } from 'playwright';
const secs = +(process.argv[2]||15), fish = +(process.argv[3]||30000), extra = process.argv.slice(4);
const b = await chromium.launch({ headless: false, args: ['--disable-gpu-sandbox', ...extra], env: process.env });
const p = await b.newPage({ viewport: { width: 1600, height: 900 } });
await p.goto(`https://webglsamples.org/aquarium/aquarium.html?numFish=${fish}`, { waitUntil: 'load', timeout: 60000 });
await p.waitForTimeout(4000);
const r = await p.evaluate(async () => { const gl = document.querySelector('canvas').getContext('webgl');
  const d = gl && gl.getExtension('WEBGL_debug_renderer_info'); return d ? gl.getParameter(d.UNMASKED_RENDERER_WEBGL) : '?'; });
console.log('renderer', r);
await p.evaluate(() => { window.__n = 0; const f = () => { window.__n++; requestAnimationFrame(f); }; requestAnimationFrame(f); });
const v = [];
for (let s = 0; s < secs; s++) { await p.waitForTimeout(1000); v.push(await p.evaluate(() => { const n = window.__n; window.__n = 0; return n; })); }
const fc = await p.evaluate(() => (document.body.innerText.match(/(\d+)\s*$/m)||[])[0] || '');
v.sort((a,b)=>a-b); console.log(`numFish ${fish} fps per s: median ${v[v.length>>1]} min ${v[0]} max ${v[v.length-1]} all ${v.join(',')}`);
if (process.env.SHOT) await p.screenshot({ path: process.env.SHOT });
await b.close();
