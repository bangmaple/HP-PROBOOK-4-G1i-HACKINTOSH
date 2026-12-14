# Carve macOS space out of C: on the internal NVMe (HP ProBook 4 G1i). Run as Administrator.
#   OCBOOT  FAT32  1.5 GB : EFI\ (OpenCore) + com.apple.recovery.boot\  (UEFI can only read FAT)
#   TAHOE   exFAT 18.5 GB : InstallAssistant.pkg 26.7.3 (17.1 GiB; too big for FAT32)
#   MACOS   exFAT  100 GB : placeholder for macOS - erase it to APFS in Disk Utility
# Shrinking NTFS is non-destructive, but BACK UP FIRST. Only free space is used; no existing
# partition is deleted. Default = dry run (prints plan). Add -Apply to make changes.
#   powershell -ExecutionPolicy Bypass -File scripts\make_internal.ps1 [-Apply]
#   -BootOnly : only OCBOOT, sized from whatever C: can give (>= 1 GB) - boot-test OpenCore +
#               Recovery now; run again without it later (after a reboot) for TAHOE + MACOS.
param([switch]$Apply, [switch]$BootOnly,
      [string]$Pkg = "$env:USERPROFILE\Downloads\InstallAssistant.pkg")
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$efi = Join-Path $root 'EFI'
$rec = Join-Path $root 'usb\com.apple.recovery.boot'
$plan = [ordered]@{ OCBOOT = @{Size = 1.5GB; Fs = 'FAT32'}; TAHOE = @{Size = 18.5GB; Fs = 'exFAT'}; MACOS = @{Size = 100GB; Fs = 'exFAT'} }

foreach ($p in @("$efi\OC\OpenCore.efi", "$rec\BaseSystem.dmg", "$rec\BaseSystem.chunklist", $Pkg)) {
  if (-not (Test-Path $p)) { throw "Missing $p" }
}
$c = Get-Partition -DriveLetter C
$disk = $c.DiskNumber
foreach ($v in Get-Volume | Where-Object FileSystemLabel -in @($plan.Keys)) { "Already present: $($v.FileSystemLabel) - skipped"; $plan.Remove($v.FileSystemLabel) }
if ($BootOnly) { foreach ($k in @('TAHOE', 'MACOS')) { $plan.Remove($k) } }
if (-not $plan.Count) { 'Nothing to do.'; exit 0 }
$minNeed = 0
if ($BootOnly -and $plan.Contains('OCBOOT')) {
  $avail = $c.Size - ($c | Get-PartitionSupportedSize).SizeMin - 64MB
  $need = (Get-ChildItem $efi, $rec -Recurse -File | Measure-Object Length -Sum).Sum
  if ($avail -lt $need + 64MB) { throw ("Only {0:N2} GB shrinkable; OCBOOT needs {1:N2} GB" -f ($avail/1GB), (($need+64MB)/1GB)) }
  $plan.OCBOOT.Size = [math]::Min(1.5GB, [math]::Floor($avail / 1MB) * 1MB)
  $minNeed = -1GB   # allow using (almost) all shrinkable space
}
$total = ($plan.Values | ForEach-Object Size | Measure-Object -Sum).Sum

$sup = $c | Get-PartitionSupportedSize
$canShrink = $c.Size - $sup.SizeMin
"C: {0:N1} GB, can shrink {1:N1} GB, need {2:N1} GB" -f ($c.Size/1GB), ($canShrink/1GB), ($total/1GB)
if ($canShrink -lt $total + 1GB + $minNeed) {
  $ev = Get-WinEvent -FilterHashtable @{LogName='Application'; Id=259} -MaxEvents 1 -EA SilentlyContinue
  if ($ev) { 'Blocker: ' + ([regex]::Match($ev.Message, 'last unmovable file appears to be: (\S+)').Groups[1].Value) }
  'Not enough shrinkable space. Reboot (clears $Extend\$Deleted), or disable pagefile / System Restore temporarily, then re-run.'
  exit 1
}
"Plan on disk ${disk}: shrink C: by {0:N1} GB, then create:" -f ($total/1GB)
$plan.GetEnumerator() | ForEach-Object { "  {0,-7} {1,-5} {2,6:N1} GB" -f $_.Key, $_.Value.Fs, ($_.Value.Size/1GB) }
if (-not $Apply) { 'Dry run only. Re-run with -Apply.'; exit 0 }

Resize-Partition -DriveLetter C -Size ($c.Size - $total)
$letters = @{}
foreach ($kv in $plan.GetEnumerator()) {
  $size = if ($kv.Key -eq 'MACOS') { (Get-Disk $disk).LargestFreeExtent } else { $kv.Value.Size }
  $np = New-Partition -DiskNumber $disk -Size $size -AssignDriveLetter
  Format-Volume -Partition $np -FileSystem $kv.Value.Fs -NewFileSystemLabel $kv.Key -Confirm:$false | Out-Null
  $letters[$kv.Key] = (Get-Partition -DiskNumber $disk -PartitionNumber $np.PartitionNumber).DriveLetter
}
$o = $letters.OCBOOT; $t = $letters.TAHOE
$bad = @()
if ($o) {
  robocopy $efi "${o}:\EFI" /E /NFL /NDL /NJH /NP | Out-Null
  robocopy $rec "${o}:\com.apple.recovery.boot" /E /NFL /NDL /NJH /NP | Out-Null
  foreach ($f in Get-ChildItem $efi, $rec -Recurse -File) {
    $dst = if ($f.FullName.StartsWith($efi)) { $f.FullName.Replace($efi, "${o}:\EFI") } else { $f.FullName.Replace($rec, "${o}:\com.apple.recovery.boot") }
    if (-not (Test-Path $dst) -or (Get-Item $dst).Length -ne $f.Length) { $bad += $dst }
  }
}
if ($t) {
  'Copying InstallAssistant.pkg (17.1 GiB)...'
  robocopy (Split-Path $Pkg) "${t}:\" (Split-Path $Pkg -Leaf) /J /NFL /NDL /NJH | Out-Null
  if ((Get-Item "${t}:\$(Split-Path $Pkg -Leaf)").Length -ne (Get-Item $Pkg).Length) { $bad += 'InstallAssistant.pkg' }
}
if ($bad) { throw "Copy verification failed: $($bad -join ', ')" }
Get-Partition -DiskNumber $disk | Format-Table PartitionNumber, DriveLetter, @{n='GB';e={[math]::Round($_.Size/1GB,2)}}, Type -AutoSize
"Done: $(($letters.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value):" }) -join ' ')"
"Boot: F9 > 'Boot From EFI File' > OCBOOT > EFI > BOOT > BOOTx64.efi"
