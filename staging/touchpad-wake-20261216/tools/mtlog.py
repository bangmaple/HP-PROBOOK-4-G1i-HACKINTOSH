#!/usr/bin/env python3 -I
"""Log raw multitouch contact frames per device (MultitouchSupport, no sudo).
Usage: python3 -I mtlog.py [seconds] [logfile]   (default: run until Ctrl-C, log to stdout)
Each line: wall-clock, device index (0 = touchpad TPD0, others = touchscreen etc), frame, nfingers,
then per finger: id:state:x,y (normalized 0..1, y=0 bottom).  States: 1 start/hover, 3 make-touch, 4 touching,
5 break-touch, 6 lingering, 7 out-of-range.
After a lid-open wake, a phantom shows up as a finger that is already state 4 (touching) in the first frame
after the wake gap, or a big x/y jump of one id across the wake gap.
"""
import ctypes, ctypes.util, sys, time, datetime, threading
MT = ctypes.CDLL('/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport')
CF = ctypes.CDLL('/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation')
class P(ctypes.Structure): _fields_ = [('x', ctypes.c_float), ('y', ctypes.c_float)]
class R(ctypes.Structure): _fields_ = [('pos', P), ('vel', P)]
class F(ctypes.Structure):
    _fields_ = [('frame', ctypes.c_int), ('timestamp', ctypes.c_double), ('identifier', ctypes.c_int),
                ('state', ctypes.c_int), ('foo3', ctypes.c_int), ('foo4', ctypes.c_int), ('normalized', R),
                ('size', ctypes.c_float), ('zero1', ctypes.c_int), ('angle', ctypes.c_float),
                ('majorAxis', ctypes.c_float), ('minorAxis', ctypes.c_float), ('mm', R),
                ('zero2', ctypes.c_int * 2), ('unk2', ctypes.c_float)]
CB = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.POINTER(F), ctypes.c_int, ctypes.c_double, ctypes.c_int)
MT.MTDeviceCreateList.restype = ctypes.c_void_p
MT.MTRegisterContactFrameCallback.argtypes = [ctypes.c_void_p, CB]
MT.MTDeviceStart.argtypes = [ctypes.c_void_p, ctypes.c_int]
CF.CFArrayGetCount.restype = ctypes.c_long; CF.CFArrayGetCount.argtypes = [ctypes.c_void_p]
CF.CFArrayGetValueAtIndex.restype = ctypes.c_void_p; CF.CFArrayGetValueAtIndex.argtypes = [ctypes.c_void_p, ctypes.c_long]
secs = float(sys.argv[1]) if len(sys.argv) > 1 else 0
out = open(sys.argv[2], 'a', buffering=1) if len(sys.argv) > 2 else sys.stdout
devs = MT.MTDeviceCreateList()
n = CF.CFArrayGetCount(devs)
idx = {}
lock = threading.Lock()
def cb(dev, data, nf, ts, frame):
    s = ' '.join('%d:%d:%.3f,%.3f' % (data[i].identifier, data[i].state, data[i].normalized.pos.x,
                 data[i].normalized.pos.y) for i in range(nf))
    with lock:
        out.write('%s dev%d f%d t%.3f n%d %s\n' % (datetime.datetime.now().strftime('%H:%M:%S.%f')[:-3],
                  idx.get(dev, -1), frame, ts, nf, s))
    return 0
cbp = CB(cb)
for i in range(n):
    d = CF.CFArrayGetValueAtIndex(devs, i); idx[d] = i
    MT.MTRegisterContactFrameCallback(d, cbp); MT.MTDeviceStart(d, 0)
out.write('# %s mtlog started, %d multitouch devices\n' % (datetime.datetime.now(), n))
try:
    t0 = time.time()
    while not secs or time.time() - t0 < secs:
        time.sleep(0.5)
except KeyboardInterrupt:
    pass
