# XeGfx 0.0.59 xegfx-shrink-20261222d

0.0.58 ran one pass per pressure rise; under a held warning level the only pass hit a hot 128 MB BO (100% restored) and nothing else was reclaimed.
- i915_gem_shrinker.c xg_shrink_main: repeat a pass every 10 s while the level stays raised, as long as the last pass stored a new BO. Restored BOs stay hot for good (0.0.58), so no BO is cycled twice.

Install: sudo bash install-shrink-d.sh install, then reboot. Rollback: sudo bash install-shrink-d.sh rollback (to 0.0.58).
Patch: src-patch/xegfx-shrink-20261222d-vs-0.0.58.patch
