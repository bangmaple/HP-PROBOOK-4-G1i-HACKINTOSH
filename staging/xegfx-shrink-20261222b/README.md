# XeGfx 0.0.57 "xegfx-shrink-20261222b"

0.0.56 plus one change: a BO whose stored pages came back within the last 120 s is skipped by later shrink passes.

Why: the 0.0.56 test (memory_pressure -l warn, 12-22 01:13) evicted a 128 MB BO and the GPU restored it almost
at once. About 40 % of all stored pages (64583 of 140k) came back, which is copy work for nothing.

How (src-patch/xegfx-shrink-20261222b-vs-0.0.56.patch):
- `struct xg_vm_swap` gets `last_in` (mach_absolute_time of the latest restore).
- When the last stored page comes back, only the pageable VA is freed. The record stays on the object, so the
  time survives, and it is freed with the object.
- `xg_vm_object_hot()` is checked in `xg_shrink_swappable()` before i915 puts the BO's pages, so a hot BO is never
  unbound or refaulted.
- A later swapout of an object that has a record without VA allocates a fresh VA. If the object size changed under
  the race, that object is given up (counted as "no store").
- New counter "hot" in `debug.xegfx_shrink_stats`; marker `xegfx-shrink-20261222b`.

Checked: 425/425 compiled, link/KPI (466)/shadow checks OK, imports identical to 0.0.56, codesign OK,
kmutil Dependencies OK. Not run on the machine yet.

Install:  sudo bash install-shrink-b.sh install   then reboot   (needs XeGfx 0.0.56 installed)
Rollback: sudo bash install-shrink-b.sh rollback  then reboot   (backup /var/db/hp-xegfx-shrink-20261222b)
Kill switch: sudo sysctl debug.xegfx_shrink=0
