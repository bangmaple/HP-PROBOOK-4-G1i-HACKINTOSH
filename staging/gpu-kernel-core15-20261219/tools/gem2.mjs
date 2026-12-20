// gem2.mjs [secs] [extra chromium args...]: open gemini.google.com/app headed, measure rAF frame times per second.
import { chromium } from 'playwright';
const secs = +(process.argv[2]||20); const extra = process.argv.slice(3);
const b = await chromium.launch({ headless: false, args: extra });
const p = await b.newPage({ viewport: { width: 1280, height: 800 } });
const ts = () => new Date().toISOString().slice(11,19);
console.log('nav', ts());
await p.goto(process.env.URL||'https://gemini.google.com/app', { waitUntil: 'domcontentloaded', timeout: 30000 }).catch(e=>console.log('goto err', e.message));
console.log('loaded', ts(), await p.title().catch(()=>'?'));
await p.evaluate(() => { window.__ft = []; let last = performance.now();
  const f = (t) => { window.__ft.push(t - last); last = t; requestAnimationFrame(f); }; requestAnimationFrame(f); });
const box = p.locator('rich-textarea, [contenteditable="true"], textarea').first();
for (let s = 0; s < secs; s++) {
  if (s === Math.floor(secs/2)) { try { await box.click({ timeout: 2000 }); await p.keyboard.type('hello animation test', { delay: 40 }); console.log('typed', ts()); } catch (e) { console.log('no box', e.message.slice(0,80)); } }
  else await p.waitForTimeout(1000);
  const ft = await p.evaluate(() => { const a = window.__ft; window.__ft = []; return a; });
  ft.sort((x,y)=>x-y); const n = ft.length, med = ft[n>>1]||0, p95 = ft[Math.floor(n*0.95)]||0, max = ft[n-1]||0;
  console.log(ts(), `frames ${n} med ${med.toFixed(1)} p95 ${p95.toFixed(1)} max ${max.toFixed(1)} >33ms ${ft.filter(x=>x>33).length}`);
}
await b.close(); console.log('closed', ts());
