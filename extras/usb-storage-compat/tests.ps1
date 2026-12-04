#Requires -Version 5.1
[CmdletBinding()]
param([string]$OutputFile)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'compatibility-core.ps1')
$temporary = Join-Path ([IO.Path]::GetTempPath()) ('BBKH1-USB-tests\' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temporary) | Out-Null
$script:passed = [Collections.Generic.List[string]]::new()
function Check($Condition, $Name) {
    if (!$Condition) { throw ('FAILED: ' + $Name) }
    $script:passed.Add($Name)
}
function Fails($Code, $Name) {
    $didFail = $false
    try { & $Code | Out-Null } catch { $didFail = $true }
    Check $didFail $Name
}
function New-TestStore([bool]$Key = $false, [bool]$Value = $false, [int]$Original = 0) {
    $box = [pscustomobject]@{ KeyExisted=$Key; ValueExisted=$Value; OriginalValue=$Original; OtherValues=0; SubKeys=0; Writes=0; Silent=$false }
    $read = {
        [pscustomobject]@{KeyExisted=$box.KeyExisted; ValueExisted=$box.ValueExisted; OriginalValue=$box.OriginalValue; OtherValues=$box.OtherValues; SubKeys=$box.SubKeys}
    }.GetNewClosure()
    $write = {
        param($p)
        $box.Writes++
        if ($box.Silent) { return }
        if ($p.Operation -eq 'Set') { $box.KeyExisted=$true; $box.ValueExisted=$true; $box.OriginalValue=[int]$p.Value }
        if ($p.Operation -eq 'Delete') { $box.ValueExisted=$false; $box.OriginalValue=0 }
        if ($p.RemoveEmptyKey -and !$box.ValueExisted -and !$box.OtherValues -and !$box.SubKeys) { $box.KeyExisted=$false }
    }.GetNewClosure()
    [pscustomobject]@{ Read=$read; Write=$write; State=$box }
}
function Invoke-Test($Store, $File, $Action, $Machine = 'test-windows') {
    Invoke-CompatibilityAction -Store $Store -BackupFile $File -MachineId $Machine -Action $Action
}

$s=New-TestStore;$b=Join-Path $temporary 'first.json'
$r=Invoke-Test $s $b Enable
Check ($r.Changed -and $s.State.OriginalValue -eq 0x20000000) 'enable missing value'
$first=[IO.File]::ReadAllBytes($b)
$r=Invoke-Test $s $b Enable
Check (!$r.Changed -and $s.State.Writes -eq 1) 'repeated enable is a no-op'
Check ([Convert]::ToBase64String($first) -eq [Convert]::ToBase64String([IO.File]::ReadAllBytes($b))) 'first backup stays unchanged'
$r=Invoke-Test $s $b Restore
Check ($r.Changed -and !$s.State.KeyExisted -and !$s.State.ValueExisted) 'restore originally absent key'
$r=Invoke-Test $s $b Restore
Check (!$r.Changed -and $s.State.Writes -eq 2) 'repeated restore is a no-op'
Invoke-Test $s $b Enable | Out-Null
Check ($s.State.OriginalValue -eq 0x20000000) 'enable again after restore'

$s=New-TestStore $true $true 0x40;$b=Join-Path $temporary 'flags.json'
Invoke-Test $s $b Enable | Out-Null
Check ($s.State.OriginalValue -eq 0x20000040) 'preserve unrelated flag bits'
Invoke-Test $s $b Restore | Out-Null
Check ($s.State.KeyExisted -and $s.State.OriginalValue -eq 0x40) 'restore original DWORD'
$s=New-TestStore $true $true ([int]::MinValue);$b=Join-Path $temporary 'signed.json'
Invoke-Test $s $b Enable | Out-Null
Check ($s.State.OriginalValue -eq -1610612736) 'preserve high DWORD bit'
Invoke-Test $s $b Restore | Out-Null
Check ($s.State.OriginalValue -eq [int]::MinValue) 'restore signed DWORD representation'

$s=New-TestStore $true;$b=Join-Path $temporary 'empty-key.json'
Invoke-Test $s $b Enable | Out-Null;Invoke-Test $s $b Restore | Out-Null
Check ($s.State.KeyExisted -and !$s.State.ValueExisted) 'preserve originally existing empty key'
$s=New-TestStore;$b=Join-Path $temporary 'other-values.json'
Invoke-Test $s $b Enable | Out-Null;$s.State.OtherValues=1
Invoke-Test $s $b Restore | Out-Null
Check ($s.State.KeyExisted -and $s.State.OtherValues -eq 1 -and !$s.State.ValueExisted) 'preserve unrelated registry values'
$s=New-TestStore;$b=Join-Path $temporary 'subkeys.json'
Invoke-Test $s $b Enable | Out-Null;$s.State.SubKeys=1
Invoke-Test $s $b Restore | Out-Null
Check ($s.State.KeyExisted -and $s.State.SubKeys -eq 1) 'preserve unrelated registry subkeys'

$s=New-TestStore $true $true 0x10000000;$b=Join-Path $temporary 'force.json'
Fails { Invoke-Test $s $b Enable } 'reject force-discovery conflict'
Check ($s.State.Writes -eq 0 -and !(Test-Path -LiteralPath $b)) 'conflict creates no backup or registry write'
$s=New-TestStore;$b=Join-Path $temporary 'external.json'
Invoke-Test $s $b Enable | Out-Null;$s.State.OriginalValue=0x20000001
Fails { Invoke-Test $s $b Restore } 'refuse restore over external changes'
Fails { Invoke-Test $s $b Enable } 'refuse reapply over external changes'
Check ($s.State.OriginalValue -eq 0x20000001 -and $s.State.Writes -eq 1) 'external changes remain intact'
Fails { Invoke-Test $s $b Restore 'another-windows' } 'reject backup from another Windows installation'
$s=New-TestStore;$b=Join-Path $temporary 'missing.json'
Fails { Invoke-Test $s $b Restore } 'reject restore without a backup'
[IO.File]::WriteAllText($b,'{broken json')
Fails { Invoke-Test $s $b Enable } 'reject invalid backup JSON'
$valid=Get-Content -LiteralPath (Join-Path $temporary 'first.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$valid.Path='SYSTEM\Unrelated';$valid | ConvertTo-Json | Set-Content -LiteralPath $b -Encoding UTF8
Fails { Invoke-Test $s $b Enable } 'reject backup for another registry path'
$valid.Path=Get-CompatibilityRegistryPath;$valid.MachineId='';$valid | ConvertTo-Json | Set-Content -LiteralPath $b -Encoding UTF8
Fails { Invoke-Test $s $b Enable } 'reject unbound legacy backup'

$s=New-TestStore;$b=Join-Path $temporary 'preview.json'
$r=Invoke-CompatibilityAction -Store $s -BackupFile $b -MachineId 'test-windows' -Action Enable -WhatIf
Check (!$r.Changed -and $s.State.Writes -eq 0 -and !(Test-Path -LiteralPath $b)) 'WhatIf never writes registry or backup'
Invoke-Test $s $b Enable | Out-Null
$before=$s.State.Writes
Invoke-CompatibilityAction -Store $s -BackupFile $b -MachineId 'test-windows' -Action Restore -WhatIf | Out-Null
Check ($s.State.Writes -eq $before -and $s.State.ValueExisted) 'restore WhatIf leaves enabled state intact'
$s=New-TestStore;$b=Join-Path $temporary 'cleanup.json'
Invoke-Test $s $b Enable | Out-Null;$s.State.ValueExisted=$false;$s.State.OriginalValue=0
Invoke-Test $s $b Restore | Out-Null
Check (!$s.State.KeyExisted) 'remove leftover empty key after interrupted restore'
$s=New-TestStore;$b=Join-Path $temporary 'readback.json';$s.State.Silent=$true
Fails { Invoke-Test $s $b Enable } 'detect a write that did not take effect'
Check (Test-Path -LiteralPath $b) 'retain first backup after failed write/readback'
$s=New-TestStore;$b=Join-Path $temporary 'unwritable-parent\backup.json'
Fails { Invoke-Test $s $b Enable } 'stop if backup cannot be saved'
Check ($s.State.Writes -eq 0) 'backup failure prevents registry write'
$s=New-TestStore $true $true 0x20000000;$b=Join-Path $temporary 'preexisting-enabled.json'
Invoke-Test $s $b Enable | Out-Null;Invoke-Test $s $b Restore | Out-Null
Check ($s.State.OriginalValue -eq 0x20000000 -and $s.State.Writes -eq 0) 'retain flag that was already enabled before this tool'

$tokens=$null;$errors=$null
[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'h1-usb-compat.ps1'),[ref]$tokens,[ref]$errors) | Out-Null
Check (@($errors).Count -eq 0) 'Windows entry point parses successfully'
Check ((Get-Content -LiteralPath (Join-Path $PSScriptRoot 'h1-usb-compat.ps1') -Raw -Encoding UTF8).Contains('RegistryView]::Registry64')) 'entry point uses explicit 64-bit registry view'
$sourceHashes = @{}
foreach ($name in @('compatibility-core.ps1','h1-usb-compat.ps1','tests.ps1')) {
    $sourceHashes[$name] = (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $name) -Algorithm SHA256).Hash.ToLowerInvariant()
}
$report=[pscustomobject]@{ Passed=$true; Cases=$passed.ToArray(); PowerShell=$PSVersionTable.PSVersion.ToString(); Backend='in-memory only'; HklmChanged=$false; DeviceAccessed=$false; ActualUacTested=$false; SourceSha256=$sourceHashes }
if ($OutputFile) {
    $full=[IO.Path]::GetFullPath($OutputFile);[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($full)) | Out-Null
    [IO.File]::WriteAllText($full,($report | ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($true))
}
Write-Host ('PASS: ' + $passed.Count + ' in-memory checks; no HKLM writes or device access.')
