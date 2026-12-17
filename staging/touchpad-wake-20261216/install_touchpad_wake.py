#!/usr/bin/env python3 -I
"""Install / roll back the VoodooI2CHID wake contact-release fix (HP 1.0.2) on one OpenCore profile.

  python3 -I install_touchpad_wake.py /Volumes/OCBOOT --variant OCXE          # install
  python3 -I install_touchpad_wake.py /Volumes/OCBOOT --variant OCXE --off    # put back 1ba930b0
  add --dry-run to only show what would happen.

Only EFI/<variant>/Kexts/VoodooI2CHID.kext changes. config.plist is not edited (same BundlePath,
ExecutablePath, PlistPath); it is still backed up and checked with ocvalidate.
Refuses to run on an unexpected installed VoodooI2CHID binary.
"""
import argparse, hashlib, os, shutil, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
NEW = os.path.join(HERE, 'kexts', 'VoodooI2CHID.kext')
OLD = os.path.join(HERE, 'installed-backup', 'VoodooI2CHID.kext-1ba930b0')
SHA_NEW = 'df7d30919c6a13965080214f5e0022a7432940324ff59bd6924f01ddd157397e'
SHA_OLD = '1ba930b05d5c786b97353a63767fab090125d8d3e665443db4e07e46ab8b2e53'
OCVALIDATE = os.path.expanduser('~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate')


def sha(kext):
    p = os.path.join(kext, 'Contents', 'MacOS', 'VoodooI2CHID')
    return hashlib.sha256(open(p, 'rb').read()).hexdigest() if os.path.isfile(p) else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('root')
    ap.add_argument('--variant', default='OCXE')
    ap.add_argument('--off', action='store_true')
    ap.add_argument('--backup-dir', default=os.path.expanduser('~/hackintosh/backups'))
    ap.add_argument('--dry-run', action='store_true')
    a = ap.parse_args()

    if a.variant not in ('OC', 'OCXE'):
        sys.exit('only OC or OCXE (recovery profiles are never touched)')
    efi = os.path.join(a.root, 'EFI', a.variant)
    cfg = os.path.join(efi, 'config.plist')
    dst = os.path.join(efi, 'Kexts', 'VoodooI2CHID.kext')
    if not os.path.isfile(cfg) or not os.path.isdir(dst):
        sys.exit(f'{efi}: config.plist or Kexts/VoodooI2CHID.kext missing')
    if sha(NEW) != SHA_NEW or sha(OLD) != SHA_OLD:
        sys.exit('staged kexts do not match SHA256SUMS; not touching anything')

    cur = sha(dst)
    src, want = (OLD, SHA_OLD) if a.off else (NEW, SHA_NEW)
    if cur == want:
        print(f'{a.variant}: VoodooI2CHID already {want[:8]}, nothing to do')
        return
    if cur not in (SHA_OLD, SHA_NEW):
        sys.exit(f'{dst}: unexpected VoodooI2CHID sha256 {cur}; not touching it')

    ts = time.strftime('%Y%m%d-%H%M%S')
    bk_cfg = os.path.join(a.backup_dir, f'config-{a.variant}-pre-touchpad-wake-{ts}.plist')
    bk_kext = os.path.join(a.backup_dir, f'VoodooI2CHID.kext-{a.variant}-{cur[:8]}-{ts}')
    print(f'{a.variant}: VoodooI2CHID {cur[:8]} -> {want[:8]}')
    print(f'  backup: {bk_cfg}\n          {bk_kext}')
    if a.dry_run:
        print('  dry run: nothing written')
        return
    os.makedirs(a.backup_dir, exist_ok=True)
    shutil.copy2(cfg, bk_cfg)
    shutil.copytree(dst, bk_kext, symlinks=True)
    tmp = dst + '.new'
    shutil.rmtree(tmp, ignore_errors=True)
    shutil.copytree(src, tmp, symlinks=True)
    shutil.rmtree(dst)
    os.rename(tmp, dst)
    if sha(dst) != want:
        sys.exit('copy verification failed: restore the backup above by hand')
    if os.path.exists(OCVALIDATE):
        r = subprocess.run([OCVALIDATE, cfg], capture_output=True, text=True)
        print('  ocvalidate:', (r.stdout.strip().splitlines() or ['?'])[-1])
    print('  done. Reboot into this profile.')


if __name__ == '__main__':
    main()
