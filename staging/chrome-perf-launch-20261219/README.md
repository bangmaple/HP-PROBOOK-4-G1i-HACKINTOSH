# Chrome always on the perf ANV (XEMTL_ICD_LIB) - "Google Chrome (GPU)" launcher

Staged 2026-12-19. Nothing is installed until you run `./install.sh`. No reboot needed.

## What it does
`Google Chrome (GPU).app` is a tiny ad-hoc-signed agent app (bundle id `local.xemtl.chrome-gpu`,
`LSUIElement`, no Dock icon of its own). On every launch, URL or file it calls
`NSWorkspace.open…(configuration.environment = Info.plist XEMTLEnv)` on `com.google.Chrome` and quits.
That is the same LaunchServices path `open -a "Google Chrome" --env …` uses. Chrome's browser
process gets `XEMTL_ICD_LIB=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib`; the GPU helper
inherits it; XeMTL (`nvmtl_icd_lib_path()`, getenv per process) loads the perf ANV.
If Chrome is already running, the URL/file goes to it (env only matters at cold start).

Chrome.app is not modified: its signature, Keystone auto-update and profile are untouched.
Only Chrome sees the variable. WindowServer, Finder, Dock and other apps are not affected.

## Proven on this machine (26.7.3)
- Real Chrome 159 started through `NSWorkspace` + `configuration.environment` (separate test
  instance, temp profile): gpu-process loaded `libvulkan_intel_perf.dylib` (your running Chrome:
  `libvulkan_intel.dylib`).
- `chrome://restart` of that instance: new browser pid, gpu-process still loaded the perf lib.
  On Tahoe, LaunchServices passes the caller's environment to the launched app, and Chrome's
  relauncher is a child of the browser. So "Relaunch to update" and chrome://restart keep the env.
  (The update relaunch uses the same relauncher; only chrome://restart was run.)
- This launcher binary (target switched to a probe app): plain launch, cold URL, URL to a
  running instance and an .html file were all forwarded with the env (HOME etc. kept), and the
  launcher quit each time.
- build.sh is reproducible: same `chrome-gpu` sha256 on two builds.

Not tested (they would change your settings): the default-browser dialog, the login item,
the Dock item.

## Launch paths covered
| How Chrome starts | Gets the env? |
|---|---|
| Dock item "Google Chrome (GPU)" | yes |
| Link from any app (default browser = launcher) | yes |
| .html file double-click | yes (launcher = default html handler) |
| Spotlight / Launchpad, picking "Google Chrome (GPU)" | yes |
| chrome://restart, "Relaunch to update" | yes (env inherited, proven above) |
| Login item "Google Chrome (GPU)" | yes |
| Spotlight / Launchpad / Finder, picking plain "Google Chrome" | **no** |
| macOS "Reopen windows when logging back in" restoring Chrome | **no**: quit Chrome before logout; the login item starts it |
| Another app launching `com.google.Chrome` by bundle id | **no** (rare) |
`./verify.sh` tells you which case you are in.

## Known side effects
- While Chrome runs, the Dock shows two icons: the pinned launcher, and running Chrome. This
  cannot be avoided without editing Chrome.app. Running Chrome is registered as
  `com.google.Chrome` (tested with an exec wrapper too).
- Chrome may offer "Make Chrome your default browser". Dismiss it or choose "Don't ask again".
  Accepting it routes links straight to Chrome. That is harmless while Chrome is running, but a
  link that starts Chrome cold then starts it without the env.

## Options rejected
- **Edit Chrome's Info.plist (LSEnvironment)**: breaks the code signature, and each update reverts it.
- **LSEnvironment in a wrapper**: sets env only on the wrapper. It works only because the
  wrapper passes it on, so the explicit `configuration.environment` is used instead.
- **LaunchAgent that starts with Chrome**: launchd has no "on app launch" trigger. A watcher can only
  see Chrome after it has started, so it would have to quit and relaunch it (flicker, lost args).
- **`launchctl setenv` (user domain)**: covers every launch path, but the blast radius is
  very large. On this machine almost every user GUI process loads the XeMTL ANV: Finder, Dock
  extras, Spotlight, ControlCenter, NotificationCenter, System Settings, Terminal, VTDecoderXPCService,
  menu-bar apps (checked with lsof). Every app launched after the setenv would use the perf ANV, and
  Terminal shells would inherit it. That ANV was validated only on Chrome workloads. A bug there could
  crash-loop core UI. WindowServer is not affected (system launchd). Also not persistent without a
  LaunchAgent, and it races login-item restore. Do not use it unless you want the perf ANV system-wide.
- **Chrome policy / flags / chrome://flags**: no policy sets process environment. Command-line switches
  do not change env, and `XEMTL_ICD_LIB` is read by XeMTL, not by Chrome.
- **Best long-term fix (needs a driver change, not done here)**: have XeMTL choose the ICD per app.
  For example, a flag file under /Library/GPUBundles/xemtl/ keyed by bundle id prefix `com.google.Chrome`,
  like the existing `enable-*` flags. That covers every launch path with no launcher.

## Install (you run it)
```
cd ~/hackintosh/usb/chrome-perf-launch-20261219
./install.sh        # checks SHA256SUMS, copies the app to ~/Applications, sets default browser (confirm dialog), adds login item
```
Then pin "Google Chrome (GPU)" in the Dock, unpin "Google Chrome", quit Chrome with Cmd-Q, start it
from the new item, and run `./verify.sh`.

What changes: `~/Applications/Google Chrome (GPU).app` (with a copy of Chrome's icon, re-signed
ad-hoc), its LaunchServices registration, the default http/https/html handler, one login item, and
your manual Dock edit.

## Verify
`./verify.sh` prints PASS when Chrome's gpu-process has `libvulkan_intel_perf.dylib` mapped. Manual check:
`lsof -p $(pgrep -f 'Google Chrome Helper.*type=gpu-process') | grep libvulkan_intel_perf`

## Uninstall
`./uninstall.sh` removes the login item, makes Google Chrome the default browser again (confirm
dialog), unregisters and deletes the app. Then re-pin Google Chrome in the Dock by hand.
Chrome falls back to the stock `libvulkan_intel.dylib` at its next cold start.

## Rebuild
`./build.sh` (swiftc + ad-hoc codesign). Sources: `src/main.swift`, `src/Info.plist`.
To change the env, edit `XEMTLEnv` in `src/Info.plist` and rebuild. Then regenerate SHA256SUMS:
`find . -type f ! -name SHA256SUMS | sort | sed 's#^\./##' | while read f; do shasum -a 256 "$f"; done > SHA256SUMS`
