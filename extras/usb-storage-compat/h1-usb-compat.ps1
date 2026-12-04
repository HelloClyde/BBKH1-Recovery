#Requires -Version 5.1
# SPDX-License-Identifier: GPL-3.0-or-later
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('Enable','Restore','Status')][string]$Action = 'Status',
    [ValidatePattern('^[0-9a-f]{32}$')][string]$ResultId
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'compatibility-core.ps1')

function New-WindowsCompatibilityStore($BaseKey, $Path) {
    $read = {
        $key = $BaseKey.OpenSubKey($Path, $false)
        try {
            $exists = $null -ne $key
            $hasValue = $exists -and ($key.GetValueNames() -contains 'DeviceHackFlags')
            $value = 0
            if ($hasValue) {
                if ($key.GetValueKind('DeviceHackFlags') -ne [Microsoft.Win32.RegistryValueKind]::DWord) {
                    throw 'DeviceHackFlags 不是 DWORD 类型，本工具不会更改它。'
                }
                $value = [int]$key.GetValue('DeviceHackFlags')
            }
            [pscustomobject]@{
                KeyExisted = $exists; ValueExisted = $hasValue; OriginalValue = $value
                OtherValues = if ($exists) { $key.ValueCount - [int]$hasValue } else { 0 }
                SubKeys = if ($exists) { $key.SubKeyCount } else { 0 }
            }
        } finally { if ($key) { $key.Dispose() } }
    }.GetNewClosure()
    $write = {
        param($Plan)
        $now = & $read
        if ($now.ValueExisted -ne $Plan.Expected.ValueExisted -or
            ($now.ValueExisted -and $now.OriginalValue -ne $Plan.Expected.OriginalValue)) {
            throw '操作期间设置被其它程序修改，已停止。原备份仍保留。'
        }
        $key = if ($Plan.Operation -eq 'Set') { $BaseKey.CreateSubKey($Path) } else { $BaseKey.OpenSubKey($Path, $true) }
        if (!$key) { return }
        try {
            if ($Plan.Operation -eq 'Set') { $key.SetValue('DeviceHackFlags', [int]$Plan.Value, [Microsoft.Win32.RegistryValueKind]::DWord) }
            elseif ($Plan.Operation -eq 'Delete') { $key.DeleteValue('DeviceHackFlags', $false) }
            $empty = !$key.ValueCount -and !$key.SubKeyCount
        } finally { $key.Dispose() }
        if ($Plan.RemoveEmptyKey -and $empty) { $BaseKey.DeleteSubKey($Path, $false) }
    }.GetNewClosure()
    [pscustomobject]@{ Read = $read; Write = $write }
}

# Importing definitions is used only by tests; it never enters the HKLM action.
if ($MyInvocation.InvocationName -eq '.') { return }
$resultFile = if ($ResultId) { Join-Path $PSScriptRoot ('.h1-result-' + $ResultId + '.json') } else { $null }
$exitCode = 0; $baseKey = $null; $message = ''
try {
    if (![Environment]::Is64BitOperatingSystem -or ![Environment]::Is64BitProcess) {
        throw '请在 64 位 Windows 上双击 CMD 入口运行此工具。'
    }
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if ($Action -ne 'Status' -and !$WhatIfPreference -and !$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        # One normal UAC prompt; hidden worker returns a message to this window.
        $id = [guid]::NewGuid().ToString('N')
        $childResult = Join-Path $PSScriptRoot ('.h1-result-' + $id + '.json')
        $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Action {1} -ResultId {2}' -f $PSCommandPath, $Action, $id
        try {
            $hostExe = Join-Path ([Environment]::GetFolderPath('Windows')) 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $child = Start-Process -FilePath $hostExe -Verb RunAs -ArgumentList $arguments -WindowStyle Hidden -Wait -PassThru
            if (!(Test-Path -LiteralPath $childResult)) { throw '未收到执行结果，请保留当前工具目录后重试。' }
            $reply = Get-Content -LiteralPath $childResult -Raw -Encoding UTF8 | ConvertFrom-Json
            Write-Host $reply.Message
            if ($reply.ExitCode -isnot [int]) { throw '执行结果格式不正确，请查看当前状态。' }
            exit $reply.ExitCode
        } finally { if ([IO.File]::Exists($childResult)) { [IO.File]::Delete($childResult) } }
    }
    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
    $store = New-WindowsCompatibilityStore $baseKey (Get-CompatibilityRegistryPath)
    $snapshot = & $store.Read
    $driverFile = Join-Path ([Environment]::GetFolderPath('Windows')) 'System32\drivers\USBSTOR.sys'
    $driver = [Diagnostics.FileVersionInfo]::GetVersionInfo($driverFile)
    $driverVersion = '{0}.{1}.{2}.{3}' -f $driver.FileMajorPart, $driver.FileMinorPart, $driver.FileBuildPart, $driver.FilePrivatePart
    $backupFile = Join-Path $PSScriptRoot 'h1-compatibility-original.json'
    if ($Action -eq 'Status') {
        $value = if ($snapshot.ValueExisted) { '0x{0:X8}' -f $snapshot.OriginalValue } else { '未设置' }
        $enabled = $snapshot.ValueExisted -and (($snapshot.OriginalValue -band 0x20000000) -ne 0)
        $message = "H1 USB 磁盘兼容：$(if ($enabled) { '已开启' } else { '未开启' })`r`n当前值：$value`r`nUSBSTOR 版本：$driverVersion`r`n本目录原设置备份：$(if (Test-Path -LiteralPath $backupFile) { '存在' } else { '不存在' })`r`n此入口只查看，不更改设置。"
    } else {
        $identity = $baseKey.OpenSubKey('SOFTWARE\Microsoft\Cryptography', $false)
        try { $machineId = [string]$identity.GetValue('MachineGuid') }
        finally { if ($identity) { $identity.Dispose() } }
        if (!$machineId) { throw '无法确认这套 Windows 的安装标识，未更改设置。' }
        $answer = Invoke-CompatibilityAction -Store $store -BackupFile $backupFile -MachineId $machineId -Action $Action -WhatIf:$WhatIfPreference
        $message = $answer.Message + "`r`n适用：07C4:A4A5 普通 USB 磁盘模式。备份请留在工具目录。`r`n当前 USBSTOR：$driverVersion。其它驱动/固件版本的实机效果尚未确认。"
    }
} catch {
    $exitCode = 1
    $message = '操作未完成：' + $_.Exception.Message
} finally { if ($baseKey) { $baseKey.Dispose() } }
if ($resultFile) {
    [IO.File]::WriteAllText($resultFile, ([pscustomobject]@{ Message = $message; ExitCode = $exitCode } | ConvertTo-Json), [Text.UTF8Encoding]::new($true))
} else { Write-Host $message }
exit $exitCode
