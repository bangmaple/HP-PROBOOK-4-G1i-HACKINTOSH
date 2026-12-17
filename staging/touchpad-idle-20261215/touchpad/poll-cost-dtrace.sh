#!/bin/zsh
# Measures what VoodooI2C polling costs right now (run as: sudo zsh poll-cost-dtrace.sh). Read-only DTrace, 10 s.
# Untested by the agent (needs root; SIP is "Custom Configuration", so dtrace may be refused - then use powermetrics).
# polls/10s: ~2000 = a never-touched device at 5 ms (200 Hz); ~200 = touched device idle at 50 ms; 0 after IRQ mode.
exec dtrace -qn '
fbt:com.alexandred.VoodooI2CHID:__ZN18VoodooI2CHIDDevice17simulateInterruptEP8OSObjectP18IOTimerEventSource:entry
{ @n["poll timer firings"] = count(); self->t = timestamp; self->v = vtimestamp; }
fbt:com.alexandred.VoodooI2CHID:__ZN18VoodooI2CHIDDevice17simulateInterruptEP8OSObjectP18IOTimerEventSource:return
/self->t/
{ @c["on-CPU us per 10 s in poll handler"] = sum((vtimestamp - self->v) / 1000);
  @w["avg wall us per poll (incl. IOSleep(1))"] = avg((timestamp - self->t) / 1000); self->t = 0; self->v = 0; }
fbt:com.alexandred.VoodooI2C:__ZN25VoodooI2CControllerDriver11transferI2CEP29VoodooI2CControllerBusMessagei:entry
{ @n["I2C transfers"] = count(); }
fbt:com.alexandred.VoodooI2C:__ZN25VoodooI2CControllerDriver15handleInterruptEP8OSObjectPvP9IOServicei:entry
{ @n["I2C controller IRQs"] = count(); }
tick-10s { printa("%-45s %@d\n", @n); printa("%-45s %@d\n", @c); printa("%-45s %@d\n", @w); exit(0); }'
