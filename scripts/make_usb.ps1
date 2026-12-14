# Build the macOS Tahoe USB for the HP ProBook 4 G1i (run as Administrator).
#   Partition 1  FAT32  4 GB  "OPENCORE" : EFI\ (OpenCore) + com.apple.recovery.boot\ (Tahoe recovery)
#   Partition 2  exFAT  rest  "TAHOE"    : InstallAssistant.pkg (offline 26.7.3 / 25G342 installer)
# WIPES THE WHOLE TARGET DISK. Only USB-bus disks are accepted, and you must retype the disk name.
#   powershell -ExecutionPolicy Bypass -File scripts\make_usb.ps1            (lists USB disks)
#   powershell -ExecutionPolicy Bypass -File scripts\make_usb.ps1 -Disk 1    (writes disk 1)
param([int]$Disk = -1,
      [string]$Pkg = "$env:USERPROFILE\Downloads\InstallAssistant.pkg")
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$efi = Join-Path $root 'EFI'
$rec = Join-Path $root 'usb\com.apple.recovery.boot'

$usb = @(Get-Disk | Where-Object BusType -eq 'USB')
if ($Disk -lt 0) {
  if (-not $usb) { 'No USB disk found. Plug in a USB stick (>= 32 GB) and re-run.'; exit 1 }
  $usb | Format-Table Number, FriendlyName, @{n='GB';e={[math]::Round($_.Size/1GB,1)}}, PartitionStyle -AutoSize
  'Re-run with -Disk <Number>.'; exit 0
}
$d = Get-Disk -Number $Disk
if ($d.BusType -ne 'USB') { throw "Disk $Disk is $($d.BusType), not USB. Refusing." }
if ($d.IsBoot -or $d.IsSystem) { throw "Disk $Disk is a boot/system disk. Refusing." }
foreach ($p in @("$efi\OC\OpenCore.efi", "$efi\BOOT\BOOTx64.efi", "$rec\BaseSystem.dmg", "$rec\BaseSystem.chunklist", $Pkg)) {
  if (-not (Test-Path $p)) { throw "Missing $p" }
}
$need = (Get-Item $Pkg).Length + 4.5GB
if ($d.Size -lt $need) { throw ("Disk too small: {0:N1} GB, need {1:N1} GB" -f ($d.Size/1GB), ($need/1GB)) }

Write-Warning ("This ERASES disk {0}: {1} ({2:N1} GB)." -f $d.Number, $d.FriendlyName, ($d.Size/1GB))
$typed = Read-Host 'Type the disk name exactly to continue'
if ($typed -ne $d.FriendlyName) { 'Name mismatch, aborted. Nothing changed.'; exit 1 }

$d | Set-Disk -IsReadOnly $false
$d | Clear-Disk -RemoveData -RemoveOEM -Confirm:$false
Initialize-Disk -Number $Disk -PartitionStyle GPT
$p1 = New-Partition -DiskNumber $Disk -Size 4GB -AssignDriveLetter
Format-Volume -Partition $p1 -FileSystem FAT32 -NewFileSystemLabel 'OPENCORE' -Confirm:$false | Out-Null
$p2 = New-Partition -DiskNumber $Disk -UseMaximumSize -AssignDriveLetter
Format-Volume -Partition $p2 -FileSystem exFAT -NewFileSystemLabel 'TAHOE' -Confirm:$false | Out-Null
$a = (Get-Partition -DiskNumber $Disk -PartitionNumber $p1.PartitionNumber).DriveLetter
$b = (Get-Partition -DiskNumber $Disk -PartitionNumber $p2.PartitionNumber).DriveLetter

robocopy $efi "${a}:\EFI" /E /NFL /NDL /NJH /NP | Out-Null
robocopy $rec "${a}:\com.apple.recovery.boot" /E /NFL /NDL /NJH /NP | Out-Null
'Copying InstallAssistant.pkg (17.5 GB)...'
robocopy (Split-Path $Pkg) "${b}:\" (Split-Path $Pkg -Leaf) /J /NFL /NDL /NJH | Out-Null

# verify
$bad = @()
foreach ($f in Get-ChildItem $efi -Recurse -File) {
  $t = $f.FullName.Replace($efi, "${a}:\EFI")
  if (-not (Test-Path $t) -or (Get-Item $t).Length -ne $f.Length) { $bad += $t }
}
if ((Get-Item "${b}:\$(Split-Path $Pkg -Leaf)").Length -ne (Get-Item $Pkg).Length) { $bad += 'InstallAssistant.pkg' }
if ($bad) { throw "Copy verification failed: $($bad -join ', ')" }
"USB ready: ${a}: OPENCORE (EFI + recovery), ${b}: TAHOE (pkg). Eject safely, then boot with F9 on the HP."
