#!/bin/bash
# boot-time.sh: boot and shutdown timeline for the HP ProBook hackintosh (read-only, no sudo).
#   bash boot-time.sh          last boot
#   bash boot-time.sh 4        last 4 boots (one OpenCore log per boot on the ESP)
# Phases per boot:
#   prev shutdown : Restart/Shut Down confirmed -> launchd "System shutdown initiated" -> last logged line
#                   of the old session; then "dark" = last logged line -> OpenCore start (rest of the kernel
#                   shutdown + firmware POST, cannot be split without a serial log)
#   OpenCore      : OC start -> OC hands over to boot.efi (picker wait shown separately; it is your key press)
#   kernel        : kernel start -> launchd
#   display       : launchd -> WindowServer starts -> Aux KC XeGfx loaded -> XeGfx stage 1 -> XeGfxAccel READY ->
#                   loginwindow connects to WindowServer -> login UI shown
#   login         : password returned -> Finder/Dock -> desktop ready -> login items -> login complete
# Needs /Volumes/OCBOOT mounted (read-only use) for the OpenCore part; works without it for the rest.
set -u
N=${1:-1}
ESP=${ESP:-/Volumes/OCBOOT}
exec python3 -I - "$N" "$ESP" <<'PY'
import sys, os, re, glob, subprocess, datetime as dt
N, ESP = int(sys.argv[1]), sys.argv[2]
FMT = "%Y-%m-%d %H:%M:%S"

def logshow(start, end, pred):
    out = subprocess.run(["/usr/bin/log", "show", "--style", "compact", "--start", start.strftime(FMT),
                          "--end", end.strftime(FMT), "--predicate", pred], capture_output=True, text=True).stdout
    rows = []
    for line in out.splitlines():
        m = re.match(r"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+) +\S+ +(\S+?)\[", line)
        if m:
            t = dt.datetime.strptime(m[1], "%Y-%m-%d %H:%M:%S.%f")
            if start <= t <= end:        # log show can return rows of other boot sessions out of range
                rows.append((t, m[2], line))
    return rows

def first(rows, pat, after=None):
    for t, p, l in rows:
        if (after is None or t >= after) and re.search(pat, l):
            return t
    return None

def last(rows, pat):
    r = [t for t, p, l in rows if re.search(pat, l)]
    return r[-1] if r else None

def d(a, b):
    return "   n/a" if a is None or b is None else "%6.1f" % (b - a).total_seconds()

def oc_info(path):
    """OC start (local time, from the UTC file name), OC duration, picker wait."""
    name = os.path.basename(path)
    start = dt.datetime.strptime(name[9:26], "%Y-%m-%d-%H%M%S").replace(tzinfo=dt.timezone.utc).astimezone().replace(tzinfo=None)
    end = menu = free = None
    for line in open(path, errors="replace"):
        m = re.match(r"(\d+):(\d+) \d+:\d+ ", line)
        if not m:
            continue
        s = int(m[1]) + int(m[2]) / 1000
        end = s
        if "Showing menu" in line: menu = s
        if "FreeHotKeys" in line: free = s
    picker = (free - menu) if menu is not None and free is not None else None
    return start, end, picker

# Boots come from wtmp ("last reboot", minute resolution); the exact kernel start is the first kernel line.
# An OpenCore file log belongs to a boot only if it started within 90 s before that kernel start
# (with file logging off, Target 0x11, there is none and the OC phase shows n/a).
wt = subprocess.run(["last", "reboot"], capture_output=True, text=True).stdout
year = dt.datetime.now().year
mins = []
for line in wt.splitlines():
    m = re.search(r"reboot time\s+\w{3} (\w{3}) +(\d+) (\d\d:\d\d)", line)
    if m:
        mins.append(dt.datetime.strptime("%d %s %s %s" % (year, m[1], m[2], m[3]), "%Y %b %d %H:%M"))
mins = sorted(mins[:N])
ocs = [oc_info(p) for p in sorted(glob.glob(os.path.join(ESP, "opencore-*.txt")))[-200:]]
boots = []
for mn in mins:
    k = logshow(mn - dt.timedelta(minutes=1), mn + dt.timedelta(minutes=2), 'eventMessage BEGINSWITH "mem_actual"')
    k0 = k[0][0] if k else mn
    oc = [o for o in ocs if dt.timedelta(0) <= k0 - o[0] <= dt.timedelta(seconds=90)]
    boots.append((k0, oc[-1] if oc else (None, None, None)))

BOOT_PRED = ('eventMessage BEGINSWITH "mem_actual" OR eventMessage BEGINSWITH "hello, launchd" OR '
             'eventMessage CONTAINS "Server is starting up" OR '
             'eventMessage CONTAINS "Received kext load notification: org.watchthelight.XeGfx" OR '
             'eventMessage CONTAINS "boot stage 1 start" OR eventMessage CONTAINS "boot-armed: READY" OR '
             'eventMessage CONTAINS "login state:"')
SD_PRED = 'eventMessage CONTAINS "logout state:" OR eventMessage CONTAINS "System shutdown initiated"'

for kstart, (oc_start, oc_len, picker) in boots:
    print("=" * 78)
    print("boot: kernel start %s, OpenCore start %s" % (kstart.strftime(FMT),
          oc_start.strftime(FMT) if oc_start else "n/a (no OC file log)"))
    fw = oc_start or kstart          # end of the "dark" phase: OC start, else kernel start (then incl. OC)
    # ---- previous shutdown
    sd = logshow(fw - dt.timedelta(minutes=10), fw, SD_PRED)
    conf = last(sd, r"logout state: (Restart|Shutdown|Logout)Confirmation") or last(sd, r"logout state: StartGUIAppsQuit")
    noret = last(sd, r"logout state: PointOfNoReturn")
    init = last(sd, r"System shutdown initiated")
    tail = logshow(fw - dt.timedelta(minutes=3), fw - dt.timedelta(seconds=1), 'process == "launchd" OR process == "logd"')
    lastline = tail[-1][0] if tail else None
    ref = lastline or fw
    stall = [p for p in glob.glob("/Library/Logs/DiagnosticReports/shutdown_stall_*")
             if abs((dt.datetime.strptime(os.path.basename(p)[15:32], "%Y-%m-%d-%H%M%S") - ref).total_seconds()) < 120]
    what = "OpenCore start (kernel tail + POST)" if oc_start else "kernel start (tail+POST+OC)       "
    print(" previous shutdown:")
    print("   confirm -> apps quit (PointOfNoReturn) %s s" % d(conf, noret))
    print("   -> launchd shutdown initiated          %s s" % d(noret, init))
    print("   -> last logged line (logd gone)        %s s" % d(init, lastline))
    print("   -> %s %s s" % (what, d(lastline, fw)))
    print("   confirm -> %s TOTAL %s s   stall report: %s" % ("OpenCore start" if oc_start else "kernel start", d(conf, fw), "yes" if stall else "no"))
    # ---- this boot
    b = logshow(kstart, kstart + dt.timedelta(minutes=4), BOOT_PRED)
    k0 = first(b, r"mem_actual") or kstart
    oc_end = oc_start + dt.timedelta(seconds=oc_len) if oc_len is not None else None
    ld = first(b, r"hello, launchd", k0)
    ws = first(b, r"Server is starting up", k0)
    aux = first(b, r"kext load notification: org.watchthelight.XeGfx", k0)
    st1 = first(b, r"boot stage 1 start", k0)
    rdy = first(b, r"boot-armed: READY", k0)
    wsc = first(b, r"login state: WindowServerConnectionMade", k0)
    ui = first(b, r"login state: LoginwindowUIShown", k0)
    auth = first(b, r"login state: ReturnFromAuthCopy", k0)
    fin = first(b, r"login state: FinderEtcLaunched", k0)
    dr = first(b, r"login state: ContinueAfterDesktopReady", k0)
    li = first(b, r"login state: LoginItems", k0)
    lc = first(b, r"login state: LoginComplete", k0)
    print(" OpenCore: %s s total, picker wait %s s (key press / Timeout)" %
          ("%5.1f" % oc_len if oc_len is not None else "  n/a", "%4.1f" % picker if picker is not None else "n/a"))
    print("   OC handoff -> kernel start (boot.efi)  %s s" % d(oc_end, k0))
    print(" kernel start %s" % (k0.strftime("%H:%M:%S.%f")[:-3] if k0 else "n/a"))
    print("   kernel -> launchd                      %s s" % d(k0, ld))
    print("   launchd -> WindowServer start          %s s" % d(ld, ws))
    print("   launchd -> XeGfx Aux KC loaded         %s s" % d(ld, aux))
    print("   Aux KC notice -> XeGfx stage 1         %s s" % d(aux, st1))
    print("   stage 1 -> XeGfxAccel READY            %s s" % d(st1, rdy))
    print("   Accel READY -> loginwindow on WS       %s s" % d(rdy, wsc))
    print("   -> login UI shown                      %s s" % d(wsc, ui))
    print("   kernel -> login UI   (machine part)    %s s" % d(k0, ui))
    print("   login UI -> password accepted (you)    %s s" % d(ui, auth))
    print("   password -> Finder/Dock                %s s" % d(auth, fin))
    print("   -> desktop ready                       %s s" % d(fin, dr))
    print("   -> login items start (TAL app restore) %s s" % d(dr, li))
    print("   -> login complete                      %s s" % d(li, lc))
    print("   password -> login complete             %s s" % d(auth, lc))
PY
