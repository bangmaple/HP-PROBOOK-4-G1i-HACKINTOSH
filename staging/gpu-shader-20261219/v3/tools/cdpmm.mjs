// cdpmm.mjs SECS: attach to the first page target of a Chrome started with --remote-debugging-port=$CDP_PORT (raw CDP,
// no Playwright: Playwright's attach hangs on three.js pages and its page.goto breaks Chrome 159's network), log rAF
// frames/s of the top document once per second. RESULT=1 prints the page text at the end (MotionMark score),
// SHOT=<png> saves a screenshot. Env EVAL_AT/EVAL_JS as in mm2.mjs.
const port = process.env.CDP_PORT || 9333, secs = +(process.argv[2] || 20);
const ts = () => new Date().toISOString().slice(11, 23);
let tgt;
for (let i = 0; i < 120 && !tgt; i++) {
  try { tgt = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(t => t.type === 'page' && !t.url.startsWith('chrome') && !t.url.startsWith('devtools')); } catch (e) {}
  if (!tgt) await new Promise(r => setTimeout(r, 500));
}
if (!tgt) { console.log('no page target'); process.exit(1); }
const ws = new WebSocket(tgt.webSocketDebuggerUrl); let id = 0; const pend = new Map();
ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id && pend.has(d.id)) { pend.get(d.id)(d); pend.delete(d.id); } };
await new Promise(r => ws.onopen = r);
const send = (method, params = {}) => new Promise(r => { const i = ++id; pend.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); });
const ev = async (expr) => { const r = await send('Runtime.evaluate', { expression: expr, returnByValue: true, awaitPromise: true }); return r.result && r.result.result ? r.result.result.value : undefined; };
for (let i = 0; i < 60; i++) { if ((await ev('document.readyState')) !== 'loading') break; await new Promise(r => setTimeout(r, 500)); }
console.log('loaded', ts(), 'dpr', await ev('devicePixelRatio + " " + innerWidth + "x" + innerHeight'), tgt.url);
const inst = `(() => { if (window.__ft) return; window.__ft = []; let last = performance.now();
  const f = (t) => { window.__ft.push(t - last); last = t; requestAnimationFrame(f); }; requestAnimationFrame(f); })()`;
await ev(inst);
for (let s = 0; s < secs; s++) {
  if (process.env.EVAL_AT && s === +process.env.EVAL_AT) console.log('eval', ts(), await ev(process.env.EVAL_JS));
  await new Promise(r => setTimeout(r, 1000));
  const ft = (await ev('(() => { const a = window.__ft || []; window.__ft = []; return a; })()')) || [];
  ft.sort((x, y) => x - y); const n = ft.length;
  console.log(ts(), 'top', `${n} med ${(ft[n >> 1] || 0).toFixed(1)} p95 ${(ft[Math.floor(n * 0.95)] || 0).toFixed(1)} max ${(ft[n - 1] || 0).toFixed(1)}`);
}
if (process.env.RESULT) console.log('RESULT', String(await ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 1500));
if (process.env.SHOT) { const r = await send('Page.captureScreenshot', { format: 'png' }); if (r.result) (await import('fs')).writeFileSync(process.env.SHOT, Buffer.from(r.result.data, 'base64')); }
console.log('closed', ts()); process.exit(0);
