#!/usr/bin/env python3 -I
"""Minimal HID report descriptor pretty-printer (read-only analysis aid)."""
import sys
PAGES={1:'GenericDesktop',2:'Simulation',6:'Generic',7:'Keyboard',8:'LED',9:'Button',0xc:'Consumer',0xd:'Digitizer',0xf:'PID',0xff00:'Vendor-ff00',0xff0c:'Vendor-ff0c'}
GD={1:'Pointer',2:'Mouse',4:'Joystick',5:'Gamepad',6:'Keyboard',7:'Keypad',0x30:'X',0x31:'Y',0x32:'Z',0x38:'Wheel',0x80:'SysCtl'}
DIG={1:'Digitizer',2:'Pen',4:'TouchScreen',5:'TouchPad',0x20:'Stylus',0x21:'Puck',0x22:'Finger',0x30:'TipPressure',0x32:'InRange',0x33:'Touch',0x42:'TipSwitch',0x47:'Confidence',0x51:'ContactID',0x54:'ContactCount',0x55:'ContactMax',0x56:'ScanTime',0x48:'Width',0x49:'Height'}
COL={0:'Physical',1:'Application',2:'Logical',3:'Report',4:'NamedArray',5:'UsageSwitch',6:'UsageModifier'}
def parse(b):
    i=0;page=0;ind=0;out=[];usages=[];rid=None
    while i<len(b):
        p=b[i];sz=p&3;sz=4 if sz==3 else sz;ty=(p>>2)&3;tag=p>>4
        if p==0xfe: i+=3+b[i+1];continue
        d=int.from_bytes(b[i+1:i+1+sz],'little');sd=int.from_bytes(b[i+1:i+1+sz],'little',signed=True) if sz else 0
        i+=1+sz
        if ty==1:
            if tag==0: page=d;out.append('  '*ind+'UsagePage %s'%PAGES.get(d,hex(d)))
            else: out.append('  '*ind+{1:'LogMin',2:'LogMax',3:'PhysMin',4:'PhysMax',5:'UnitExp',6:'Unit',7:'ReportSize',8:'ReportID',9:'ReportCount',10:'Push',11:'Pop'}.get(tag,'G%d'%tag)+' %d'%(sd if tag in(1,2,3,4,5) else d))
        elif ty==2:
            if tag==0:
                nm={1:GD,0xd:DIG}.get(page,{}).get(d,hex(d)); usages.append(d)
                out.append('  '*ind+'Usage %s(%s)'%(nm,hex(d)))
            else: out.append('  '*ind+{1:'UsageMin',2:'UsageMax'}.get(tag,'L%d'%tag)+' %s'%hex(d))
        else:
            if tag==10: out.append('  '*ind+'Collection %s'%COL.get(d,d));ind+=1
            elif tag==12: ind-=1;out.append('  '*ind+'End')
            else: out.append('  '*ind+{8:'Input',9:'Output',11:'Feature'}[tag]+' 0x%02x'%d)
    return '\n'.join(out)
if __name__=='__main__':
    for f in sys.argv[1:]:
        print('=== %s'%f);print(parse(bytes.fromhex(f) if all(c in '0123456789abcdef' for c in f.lower()) and len(f)>40 else open(f,'rb').read()))
