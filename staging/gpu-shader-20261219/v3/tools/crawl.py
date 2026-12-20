# crawl.py BASEURL OUTDIR START...: mirror a static web demo (follow quoted relative/absolute same-site asset paths in
# html/js/css: .js .mjs .css .glb .gltf .bin .png .jpg .json .html .svg .wasm), keep the URL layout under OUTDIR.
import os, re, sys, subprocess, urllib.parse
base, out, starts = sys.argv[1], sys.argv[2], sys.argv[3:]
host = urllib.parse.urlparse(base).netloc
seen, todo = set(), [urllib.parse.urljoin(base, s) for s in starts]
pat = re.compile(r"""["'`]([^"'`\s()<>]+?\.(?:js|mjs|css|glb|gltf|bin|png|jpg|jpeg|json|html|svg|wasm|ktx2))["'`]""")
imp = re.compile(r"""["']((?:three|three/addons)(?:/[^"']*)?)["']""")
while todo:
    u = todo.pop().split('#')[0].split('?')[0]
    if u in seen or urllib.parse.urlparse(u).netloc != host: continue
    seen.add(u); p = os.path.join(out, urllib.parse.urlparse(u).path.lstrip('/'))
    try:
        data = subprocess.run(['curl', '-sfL', '-m', '60', u], capture_output=True, check=True).stdout  # urllib hangs here (IPv6)
    except Exception as e:
        print('miss', u, e); continue
    os.makedirs(os.path.dirname(p), exist_ok=True); open(p, 'wb').write(data)
    if p.endswith(('.html', '.js', '.mjs', '.css', '.gltf', '.json')) and len(data) < 8_000_000:
        t = data.decode('utf-8', 'ignore')
        for m in pat.findall(t):
            if m.startswith('three/addons/'):  # three.js examples importmap
                todo.append(urllib.parse.urljoin(base, 'examples/jsm/' + m[len('three/addons/'):])); continue
            if m.startswith(('http://', 'https://', '/', '.')) or '/' in m or p.endswith('.html'):
                todo.append(urllib.parse.urljoin(u, m))
print(len(seen), 'files')
