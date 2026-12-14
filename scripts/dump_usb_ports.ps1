# Dump every xHCI root-hub port (same data USBToolBox reads on Windows):
# port number, USB2/USB3 protocol, user-connectable, Type-C, companion port,
# and what is plugged in right now. Port numbers == macOS UTBMap "port".
# Usage: powershell -ExecutionPolicy Bypass -File scripts\dump_usb_ports.ps1
$src = @"
using System;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;
public static class UsbDump {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
  static extern SafeFileHandle CreateFile(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
  [DllImport("kernel32.dll", SetLastError=true)]
  static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] inb, int inl, byte[] outb, int outl, out int ret, IntPtr ov);
  const uint ROOT_HUB_NAME = 0x220408, HUB_INFO_EX = 0x220454, PORT_CONN_PROPS = 0x220458,
             CONN_INFO_EX = 0x220448, CONN_INFO_EX_V2 = 0x22045C, CONN_NAME = 0x220414;
  static SafeFileHandle Open(string p) { return CreateFile(p, 0x40000000, 2, IntPtr.Zero, 3, 0, IntPtr.Zero); }
  static string Name(SafeFileHandle h, uint code, int idx) {
    byte[] b = new byte[1024]; BitConverter.GetBytes(idx).CopyTo(b, 0); int r;
    if (!DeviceIoControl(h, code, b, b.Length, b, b.Length, out r, IntPtr.Zero)) return null;
    int off = (code == ROOT_HUB_NAME) ? 4 : 8;
    return Encoding.Unicode.GetString(b, off, Math.Max(0, r - off)).TrimEnd('\0');
  }
  public static string Dump(string hcdPath) {
    var sb = new StringBuilder();
    using (var hcd = Open(hcdPath)) {
      if (hcd.IsInvalid) return "  cannot open controller (err " + Marshal.GetLastWin32Error() + ")\n";
      string rh = Name(hcd, ROOT_HUB_NAME, 0);
      sb.AppendLine("  root hub: " + rh);
      DumpHub(@"\\.\" + rh, sb, "  ");
    }
    return sb.ToString();
  }
  static void DumpHub(string path, StringBuilder sb, string ind) {
    using (var hub = Open(path)) {
      if (hub.IsInvalid) { sb.AppendLine(ind + "cannot open hub (err " + Marshal.GetLastWin32Error() + ")"); return; }
      byte[] hi = new byte[512]; int r;
      DeviceIoControl(hub, HUB_INFO_EX, hi, hi.Length, hi, hi.Length, out r, IntPtr.Zero);
      int hubType = BitConverter.ToInt32(hi, 0); int nports = BitConverter.ToUInt16(hi, 4);
      sb.AppendLine(ind + "hubType=" + hubType + " highestPort=" + nports);
      sb.AppendLine(ind + "port proto  user typeC companion   status  device");
      for (int p = 1; p <= nports; p++) {
        byte[] cp = new byte[512]; BitConverter.GetBytes(p).CopyTo(cp, 0);
        DeviceIoControl(hub, PORT_CONN_PROPS, cp, cp.Length, cp, cp.Length, out r, IntPtr.Zero);
        uint props = BitConverter.ToUInt32(cp, 8);
        int compIdx = BitConverter.ToUInt16(cp, 12), compPort = BitConverter.ToUInt16(cp, 14);
        byte[] v2 = new byte[16]; BitConverter.GetBytes(p).CopyTo(v2, 0); BitConverter.GetBytes(16).CopyTo(v2, 4); BitConverter.GetBytes(7).CopyTo(v2, 8);
        DeviceIoControl(hub, CONN_INFO_EX_V2, v2, 16, v2, 16, out r, IntPtr.Zero);
        uint proto = BitConverter.ToUInt32(v2, 8);
        string ps = ((proto & 4) != 0 ? "U3" : "") + ((proto & 2) != 0 ? "U2" : "") + ((proto & 1) != 0 && (proto & 2) == 0 ? "U1" : "");
        byte[] ci = new byte[512]; BitConverter.GetBytes(p).CopyTo(ci, 0);
        DeviceIoControl(hub, CONN_INFO_EX, ci, ci.Length, ci, ci.Length, out r, IntPtr.Zero);
        int status = BitConverter.ToInt32(ci, 31); bool isHub = ci[24] != 0;
        string dev = status == 1 ? string.Format("{0:X4}:{1:X4} speed={2}{3}", BitConverter.ToUInt16(ci, 12), BitConverter.ToUInt16(ci, 14), ci[23], isHub ? " HUB" : "") : "-";
        sb.AppendLine(string.Format("{0}{1,4} {2,-5} {3,-4} {4,-5} {5,-11} {6,-7} {7}", ind, p, ps,
          (props & 1) != 0 ? "yes" : "no", (props & 8) != 0 ? "yes" : "no",
          compPort != 0 ? ("port " + compPort + (compIdx != 0 ? "/" + compIdx : "")) : "-",
          status == 1 ? "conn" : "empty", dev));
      }
    }
  }
}
"@
Add-Type -TypeDefinition $src -Language CSharp
$guid = '{3abf6f2d-71c4-462a-8a92-1e6861e6af27}'
Get-PnpDevice -PresentOnly -Class USB | Where-Object { $_.InstanceId -like 'PCI\VEN_*' } | ForEach-Object {
  $path = '\\?\' + ($_.InstanceId -replace '\\', '#') + '#' + $guid
  $loc = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_LocationPaths -EA 0).Data -join ' | '
  "== $($_.FriendlyName)`n  $($_.InstanceId -replace '&SUBSYS.*','')  $loc"
  [UsbDump]::Dump($path)
}
