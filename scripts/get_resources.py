"""Extract OpenCanopy Resources from OcBinaryData master zip. Usage: get_resources.py zip outdir"""
import sys, zipfile, os
z = zipfile.ZipFile(sys.argv[1]); out = sys.argv[2]; n = 0
for name in z.namelist():
    if '/Resources/' in name and not name.endswith('/'):
        rel = name.split('/Resources/', 1)[1]
        dst = os.path.join(out, rel); os.makedirs(os.path.dirname(dst), exist_ok=True)
        open(dst, 'wb').write(z.read(name)); n += 1
print(n, 'files ->', out)
