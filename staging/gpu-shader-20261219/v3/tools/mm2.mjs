// mm.mjs URL SECS [chromium args...]: open URL headed at native DPR (window 1600x1000 pt), log rAF frames/s of the
// top document and of the first same-origin iframe (MotionMark stage), one line per second.
// env EVAL_AT=<sec> EVAL_JS=<js> runs JS in the page at that second (e.g. to trigger an animation).
import { chromium } from 'playwright';
const url = process.argv[2]; const secs = +(process.argv[3] || 20); const extra = process.argv.slice(4);
const b = await chromium.launch({ headless: false, executablePath: process.env.EXE || undefined, chromiumSandbox: !!process.env.SANDBOX, args: ['--window-size=' + (process.env.WIN || '1600,1000'), ...extra] });
const ctx = await b.newContext({ viewport: null });
if (process.env.INIT_JS) await ctx.addInitScript(process.env.INIT_JS);
const p = await ctx.newPage();
const ts = () => new Date().toISOString().slice(11, 23);
const inst = () => { if (window.__ft) return; window.__ft = []; let last = performance.now();
  const f = (t) => { window.__ft.push(t - last); last = t; requestAnimationFrame(f); }; requestAnimationFrame(f); };
await p.goto(url, { waitUntil: 'domcontentloaded', timeout: 30000 }).catch(e => console.log('goto err', e.message));
console.log('loaded', ts(), 'dpr', await p.evaluate(() => devicePixelRatio + ' ' + innerWidth + 'x' + innerHeight));
await p.evaluate(inst);
const stat = (ft) => { ft.sort((x, y) => x - y); const n = ft.length;
  return `${n} med ${(ft[n >> 1] || 0).toFixed(1)} p95 ${(ft[Math.floor(n * 0.95)] || 0).toFixed(1)} max ${(ft[n - 1] || 0).toFixed(1)}`; };
for (let s = 0; s < secs; s++) {
  if (process.env.EVAL_AT && s === +process.env.EVAL_AT) { console.log('eval', ts(), await p.evaluate(process.env.EVAL_JS).catch(e => 'err ' + e.message)); }
  if (process.env.TYPE_AT && s === +process.env.TYPE_AT) { try { const box = p.locator('rich-textarea [contenteditable="true"], [contenteditable="true"], textarea').first();
    await box.click({ timeout: 3000 }); await p.keyboard.type(process.env.TYPE_TEXT || 'hello', { delay: 10 }); await p.keyboard.press('Enter'); console.log('sent', ts()); } catch (e) { console.log('type err', e.message.slice(0, 100)); } }
  await p.waitForTimeout(1000);
  const top = await p.evaluate(() => { const a = window.__ft || []; window.__ft = []; return a; }).catch(() => []);
  let fr = '';
  const f = p.frames()[1];
  if (f) { try { await f.evaluate(inst); fr = ' | iframe ' + stat(await f.evaluate(() => { const a = window.__ft; window.__ft = []; return a; })); } catch (e) {} }
  console.log(ts(), 'top', stat(top) + fr);
}
if (process.env.RESULT) console.log('RESULT', (await p.evaluate(() => document.body.innerText).catch(e => e.message)).replace(/\s+/g, ' ').slice(0, 1500));
if (process.env.SHOT) await p.screenshot({ path: process.env.SHOT }).catch(() => {});
await b.close(); console.log('closed', ts());
