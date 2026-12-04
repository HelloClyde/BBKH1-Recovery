#Requires -Version 5.1
# SPDX-License-Identifier: GPL-3.0-or-later
# State/backup logic shared by the Windows entry point and in-memory tests.
function Get-CompatibilityRegistryPath {
    'SYSTEM\CurrentControlSet\Control\USBSTOR\07C4A4A5'
}

function Test-CompatibilityValueMatch($Snapshot, $Exists, $Value) {
    ($Snapshot.ValueExisted -eq $Exists) -and (!$Exists -or $Snapshot.OriginalValue -eq $Value)
}

function Read-CompatibilityBackup($File, $MachineId) {
    if (!(Test-Path -LiteralPath $File)) { return $null }
    $b = Get-Content -LiteralPath $File -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($b.Path -ne (Get-CompatibilityRegistryPath) -or
        $b.KeyExisted -isnot [bool] -or $b.ValueExisted -isnot [bool] -or
        ($b.OriginalValue -isnot [int] -and $b.OriginalValue -isnot [long]) -or
        $b.OriginalValue -lt [int]::MinValue -or $b.OriginalValue -gt [int]::MaxValue -or
        (!$b.KeyExisted -and $b.ValueExisted) -or
        (!$b.ValueExisted -and $b.OriginalValue -ne 0)) {
        throw '备份格式或路径不正确，未更改设置。请保留原备份文件。'
    }
    if (!$b.MachineId) { throw '这份旧备份缺少 Windows 安装标识，请使用原脚本处理；本工具不会自动覆盖。' }
    if ($b.MachineId -ne $MachineId) { throw '备份来自另一套 Windows，未更改设置。请使用本机原备份。' }
    $b
}

function Save-CompatibilityBackup($File, $Data) {
    # Publish a complete JSON atomically, refusing to replace a first backup.
    $temporary = $File + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($temporary, ($Data | ConvertTo-Json), [Text.UTF8Encoding]::new($true))
        [IO.File]::Move($temporary, $File)
    } finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

function Resolve-CompatibilityPlan($Current, $Backup, $MachineId, $Action) {
    if ($Action -eq 'Restore' -and !$Backup) { throw '未找到原设置备份，无法自动恢复。请把备份留在工具旁边。' }
    $save = $null
    if (!$Backup) {
        $Backup = [pscustomobject]@{
            Version = 2; Path = Get-CompatibilityRegistryPath; MachineId = $MachineId
            KeyExisted = $Current.KeyExisted; ValueExisted = $Current.ValueExisted
            OriginalValue = [int]$Current.OriginalValue; Time = [DateTime]::UtcNow.ToString('o')
        }
        $save = $Backup
    }
    $original = [int]$Backup.OriginalValue
    $enabled = $original -bor 0x20000000
    $isOriginal = Test-CompatibilityValueMatch $Current $Backup.ValueExisted $original
    $isEnabled = Test-CompatibilityValueMatch $Current $true $enabled
    if (!$isOriginal -and !$isEnabled) { throw '设置已被其它程序改动，本工具拒绝覆盖。请先保留当前值和原备份。' }
    if ($Action -eq 'Enable' -and ($original -band 0x10000000)) {
        throw '当前存在相冲突的强制探测位 0x10000000，未更改设置。'
    }
    $operation = 'None'; $value = $original
    if ($Action -eq 'Enable') {
        $value = $enabled
        if (!$isEnabled) { $operation = 'Set' }
    } elseif ($Backup.ValueExisted) {
        if (!$isOriginal) { $operation = 'Set' }
    } elseif ($Current.ValueExisted) {
        $operation = 'Delete'
    } elseif (!$Backup.KeyExisted -and $Current.KeyExisted -and !$Current.OtherValues -and !$Current.SubKeys) {
        $operation = 'Cleanup'
    }
    [pscustomobject]@{
        Operation = $operation; Value = $value; NewBackup = $save
        RemoveEmptyKey = ($Action -eq 'Restore' -and !$Backup.KeyExisted)
        Expected = $Current; Action = $Action
    }
}

function Invoke-CompatibilityAction {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param($Store, [string]$BackupFile, [string]$MachineId,
          [ValidateSet('Enable','Restore')][string]$Action)
    $current = & $Store.Read
    $backup = Read-CompatibilityBackup $BackupFile $MachineId
    $plan = Resolve-CompatibilityPlan $current $backup $MachineId $Action
    $changed = $plan.Operation -ne 'None'
    if (($changed -or $plan.NewBackup) -and !$PSCmdlet.ShouldProcess('H1 USB 磁盘兼容设置', $Action)) {
        return [pscustomobject]@{ Changed = $false; Message = '仅预览：未写入注册表或备份。' }
    }
    if ($plan.NewBackup) { Save-CompatibilityBackup $BackupFile $plan.NewBackup }
    if ($changed) {
        & $Store.Write $plan
        $after = & $Store.Read
        $expectedExists = $plan.Operation -eq 'Set'
        if (!(Test-CompatibilityValueMatch $after $expectedExists $plan.Value)) {
            throw '设置写入后校验未通过，原备份仍保留。'
        }
    }
    $message = if ($Action -eq 'Enable') {
        if ($changed) { '已开启兼容设置。请重新插拔 H1；设备若仍停在连接界面，请正常重启后再连接。' }
        else { '兼容设置已经开启，无需重复设置。' }
    } else {
        if ($changed) { '已恢复原设置。请重新插拔 H1。' }
        else { '原设置已经恢复，无需重复操作。' }
    }
    [pscustomobject]@{ Changed = $changed; Message = $message }
}
