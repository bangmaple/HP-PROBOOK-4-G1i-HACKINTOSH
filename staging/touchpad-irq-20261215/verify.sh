#!/bin/zsh
# Touchpad interrupt-mode check. No sudo needed (optional sudo lines at the end).
# Usage: zsh verify.sh [seconds]   (samples the GPIO interrupt counters over N seconds, default 10;
#                                   move a finger on the touchpad for the first half, then stop)
N=${1:-10}
echo "== boot $(sysctl -n kern.boottime | sed 's/.*} //')"
echo "== boot-args (i2c/gpio tokens): $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E 'i2c|gpio' | tr '\n' ' ')"
echo "== I2C device nubs (want TPD0 'Interrupt Mode' = GPIO, gpioIRQ 8 = level-low)"
ioreg -r -c VoodooI2CDeviceNub -l -w0 | grep -E '^\+-o|"(IOName|Interrupt Mode|gpioPin|gpioIRQ|i2cAddress)"' | sed 's/^/  /'
echo "== I2C1 PCI force-polling property (step 1 only)"
fp=$(ioreg -r -n 'I2C1@15,1' -d1 -l -w0 | grep -E '"force-polling"'); echo "  ${fp:-(none: touchscreen may use interrupts)}"
python3 -I - "$N" <<'PY'
import plistlib, struct, subprocess, sys, time
N = int(sys.argv[1])
def gpio():
    out = subprocess.run(['ioreg', '-a', '-r', '-c', 'VoodooGPIO', '-d1', '-l'], capture_output=True).stdout
    if not out:
        return None
    arr = plistlib.loads(out)
    return arr[0] if arr else None
g = gpio()
if not g:
    print('== VoodooGPIO: not found'); sys.exit()
print('== VoodooGPIO', g.get('IOClass'), 'version', g.get('CFBundleIdentifier'))
for k in ('BootPreInitIEIS', 'RegisteredPinDiag'):
    print(f'  {k} = {g.get(k)}')
sg = g.get('HPGPIOStormGuard')
if sg is None:
    print('  HPGPIOIrqStats: absent (Honor 9d6667dc build; use powermetrics below for rates)')
    sys.exit()
print('  HPGPIOStormGuard =', sg.split(b'\0')[0].decode(errors='replace'))
F = ('total', 'handled', 'stray', 'since_enable', 'max_since_enable', 'enables', 'tripped', 'limit', 'max_per_window')
def stats(d):
    return dict(zip(F, struct.unpack('<9I', d['HPGPIOIrqStats'][:36])))
a = stats(g)
print('  stats now:', a)
print(f'  sampling {N} s ...'); sys.stdout.flush()
time.sleep(N)
b = stats(gpio())
rate = {k: (b[k] - a[k]) / N for k in ('total', 'handled', 'stray', 'enables')}
print('  per second:', {k: round(v, 1) for k, v in rate.items()})
print(f"  peak per 100 ms window: {b['max_per_window']} (~{b['max_per_window']*10}/s)  max calls between enables: {b['max_since_enable']}")
verdict = 'STORM GUARD TRIPPED - touchpad masked, see HPGPIOStormGuard' if b['tripped'] else (
    'OK: interrupt-driven (handled ~= enables, no strays)' if b['handled'] and b['stray'] == a['stray'] else
    'no interrupts during sample (touch the pad) or strays still firing - check numbers')
print('  verdict:', verdict)
PY
echo "== CPU (kernel_task should stay low when the pad is idle)"
top -l 2 -n 6 -o cpu -stats pid,command,cpu | tail -7 | sed 's/^/  /'
cat <<'EOF'
== optional (sudo):
  sudo powermetrics --samplers interrupts -i 2000 -n 2 | grep -i -E 'GPI0|0x4e'   # GPI0 = IRQ14, vector 0x4E
  sudo dmesg | grep -E 'VoodooGPIO|VoodooI2C|TPD0|TPL0|HP diag'
EOF
