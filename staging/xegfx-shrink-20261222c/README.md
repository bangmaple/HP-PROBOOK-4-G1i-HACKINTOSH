# XeGfx 0.0.58 xegfx-shrink-20261222c

0.0.57 under a held warning level: 7 passes, 73% of stored pages restored (evict/refault churn).
- xg_vm.c xg_vm_object_hot: a BO restored once stays resident until freed (was 120 s window).
- i915_gem_shrinker.c xg_shrink_main: one pass per rise of the pressure level, no 10 s repeat while it stays raised.

Install: sudo bash install-shrink-c.sh install, then reboot. Rollback: sudo bash install-shrink-c.sh rollback.
Kext sha 977eba39. Patch: src-patch/xegfx-shrink-20261222c-vs-0.0.57.patch
