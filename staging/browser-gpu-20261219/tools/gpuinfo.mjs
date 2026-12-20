// gpuinfo.mjs [chromium args...]: print chrome://gpu feature status + GL/Graphite lines
import { chromium } from 'playwright';
const b = await chromium.launch({ headless: false, args: process.argv.slice(2) });
const p = await b.newPage(); await p.goto('chrome://gpu'); await p.waitForTimeout(2500);
const t = await p.evaluate(() => { const r = document.querySelector('info-view'); return (r && r.shadowRoot ? r.shadowRoot.textContent : document.body.innerText); });
console.log(t.split('\n').map(s=>s.trim()).filter(s=>/Graphite|Skia|Canvas|Rasteriz|GL_RENDERER|ANGLE|Dawn|WebGPU|Compositing|MSAA|msaa|Video Decode|BackendType|Driver/.test(s)).slice(0,60).join('\n'));
await b.close();
