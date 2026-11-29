[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [ValidateSet('Migrate', 'Restore', 'Status')]
    [string]$Action = $(if ($MyInvocation.MyCommand.Name -eq 'UserDirChanger还原工具.ps1' -or [IO.Path]::GetFileName([Environment]::GetCommandLineArgs()[0]) -eq 'UserDirChanger还原工具.exe') { 'Restore' } else { 'Migrate' }),

    [string]$TargetRoot = 'D:\UserData',

    [string]$SourceProfileRoot = "$env:SystemDrive\Users\$env:USERNAME",

    [string]$RestoreProfileRoot = "$env:SystemDrive\Users\$env:USERNAME",

    [string]$BackupPath,

    [switch]$Force,

    [switch]$NoExplorerRestart
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($Force) {
    $ConfirmPreference = 'None'
}

$script:Version = '4.0.1'
$script:PackagerRoot = Get-Variable -Name ScriptRoot -ValueOnly -ErrorAction SilentlyContinue
$script:IsPackaged = -not [string]::IsNullOrWhiteSpace($script:PackagerRoot) -and [string]::IsNullOrWhiteSpace($PSScriptRoot)
if ($script:IsPackaged) {
    $script:SourceScriptPath = [Environment]::GetCommandLineArgs()[0]
    $script:ProjectRoot = $script:PackagerRoot
    $script:IsRestoreTool = [IO.Path]::GetFileName($script:SourceScriptPath) -eq 'UserDirChanger还原工具.exe'
    $script:RestoreToolName = 'UserDirChanger还原工具.exe'
}
else {
    $script:SourceScriptPath = $PSCommandPath
    $script:ProjectRoot = $PSScriptRoot
    $script:IsRestoreTool = [IO.Path]::GetFileName($script:SourceScriptPath) -eq 'UserDirChanger还原工具.ps1'
    $script:RestoreToolName = 'UserDirChanger还原工具.ps1'
}
$script:UserShellFoldersPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
$script:UserShellFoldersNativePath = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
$script:BackupFileName = 'UserDirChanger_Backups.reg'
$script:UserDataMarker = '本目录为用户数据文件,请勿删除'
$script:BackupMarker = 'UserDirChanger_Backups为还原备份文件，请勿删除'
$script:GodModeName = '上帝模式.{ED7BA470-8E54-465E-825C-99712043E01C}'
$script:FolderDefinitions = @(
    [pscustomobject]@{ Name = '桌面'; TargetName = 'Desktop'; ValueNames = [string[]]@('Desktop') }
    [pscustomobject]@{ Name = '文档'; TargetName = 'Documents'; ValueNames = [string[]]@('Personal', '{F42EE2D3-909F-4907-8871-4C22FC0BF756}') }
    [pscustomobject]@{ Name = '下载'; TargetName = 'Downloads'; ValueNames = [string[]]@('{374DE290-123F-4565-9164-39C4925E467B}', '{7D83EE9B-2244-4E70-B1F5-5393042AF1E4}') }
    [pscustomobject]@{ Name = '音乐'; TargetName = 'Music'; ValueNames = [string[]]@('My Music', '{A0C69A99-21C8-4671-8703-7934162FCF1D}') }
    [pscustomobject]@{ Name = '图片'; TargetName = 'Pictures'; ValueNames = [string[]]@('My Pictures', '{0DDD015D-B06C-45D5-8C4C-F59713854639}') }
    [pscustomobject]@{ Name = '视频'; TargetName = 'Videos'; ValueNames = [string[]]@('My Video', '{35286A68-3C57-41A1-BBB1-0EAE73D76C95}') }
)

function Get-NormalizedPath {
    param([Parameter(Mandatory = $true)][string]$Path)

    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    $fullPath = [IO.Path]::GetFullPath($expanded)
    $root = [IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.Length -gt $root.Length) {
        $fullPath = $fullPath.TrimEnd([char[]]@('\', '/'))
    }
    return $fullPath
}

function Get-UserShellFolderValue {
    param([Parameter(Mandatory = $true)][string]$Name)

    $key = Get-Item -LiteralPath $script:UserShellFoldersPath
    return $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
}

function Get-CurrentFolderPath {
    param([Parameter(Mandatory = $true)]$Definition)

    foreach ($valueName in $Definition.ValueNames) {
        $value = Get-UserShellFolderValue -Name $valueName
        if ($null -ne $value -and -not [string]::IsNullOrWhiteSpace([string]$value)) {
            return Get-NormalizedPath -Path ([string]$value)
        }
    }
    return Get-NormalizedPath -Path (Join-Path $SourceProfileRoot $Definition.TargetName)
}

function Test-PathsOverlap {
    param(
        [Parameter(Mandatory = $true)][string]$First,
        [Parameter(Mandatory = $true)][string]$Second
    )

    $firstPath = Get-NormalizedPath -Path $First
    $secondPath = Get-NormalizedPath -Path $Second
    if ($firstPath.Equals($secondPath, [StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }
    $firstPrefix = $firstPath + [IO.Path]::DirectorySeparatorChar
    $secondPrefix = $secondPath + [IO.Path]::DirectorySeparatorChar
    return $firstPath.StartsWith($secondPrefix, [StringComparison]::OrdinalIgnoreCase) -or
        $secondPath.StartsWith($firstPrefix, [StringComparison]::OrdinalIgnoreCase)
}

function Get-MigrationPlan {
    param(
        [Parameter(Mandatory = $true)][string]$ProfileRoot,
        [Parameter(Mandatory = $true)][string]$DestinationRoot
    )

    $normalizedProfileRoot = Get-NormalizedPath -Path $ProfileRoot
    $normalizedRoot = Get-NormalizedPath -Path $DestinationRoot
    $driveRoot = [IO.Path]::GetPathRoot($normalizedRoot)
    if ($normalizedRoot.Equals($driveRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw '目标位置不能是磁盘根目录，请指定类似 D:\UserData 的子目录。'
    }
    $drive = [IO.DriveInfo]::GetDrives() | Where-Object {
        $_.Name.Equals($driveRoot, [StringComparison]::OrdinalIgnoreCase)
    } | Select-Object -First 1
    if ($null -eq $drive -or -not $drive.IsReady) {
        throw "目标磁盘不存在或尚未就绪：$driveRoot"
    }
    if ($drive.DriveType -ne [IO.DriveType]::Fixed) {
        throw "目标磁盘不是固定磁盘：$driveRoot"
    }

    $plan = foreach ($definition in $script:FolderDefinitions) {
        $source = Get-NormalizedPath -Path (Join-Path $normalizedProfileRoot $definition.TargetName)
        $destination = Get-NormalizedPath -Path (Join-Path $normalizedRoot $definition.TargetName)
        if (Test-PathsOverlap -First $source -Second $destination) {
            throw "$($definition.Name) 的源目录与目标目录重叠：$source -> $destination"
        }
        $sourceItem = Get-Item -LiteralPath $source -ErrorAction SilentlyContinue
        if ($null -ne $sourceItem -and -not $sourceItem.PSIsContainer) {
            throw "$($definition.Name) 的源路径不是文件夹：$source"
        }
        $targetItem = Get-Item -LiteralPath $destination -ErrorAction SilentlyContinue
        if ($null -ne $targetItem -and -not $targetItem.PSIsContainer) {
            throw "$($definition.Name) 的目标路径不是文件夹：$destination"
        }
        [pscustomobject]@{
            Name = $definition.Name
            TargetName = $definition.TargetName
            Source = $source
            Destination = $destination
            SourceExists = $null -ne $sourceItem
            TargetExisted = $null -ne $targetItem
            ValueNames = $definition.ValueNames
        }
    }
    return @($plan)
}

function Assert-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw '迁移、还原和部署需要管理员权限，请使用管理员 PowerShell 重新运行。'
    }
}

function Test-TargetDriveWritable {
    param([Parameter(Mandatory = $true)][string]$DestinationRoot)

    $driveRoot = [IO.Path]::GetPathRoot((Get-NormalizedPath -Path $DestinationRoot))
    $testPath = Join-Path $driveRoot 'test_permissions'
    if (Test-Path -LiteralPath $testPath) {
        throw "权限测试路径已存在，为避免误删用户目录而终止：$testPath"
    }
    New-Item -ItemType Directory -Path $testPath | Out-Null
    try {
        if (-not (Test-Path -LiteralPath $testPath -PathType Container)) {
            throw "目标磁盘没有读写权限：$driveRoot"
        }
    }
    finally {
        Remove-Item -LiteralPath $testPath -Force -ErrorAction SilentlyContinue
    }
}

function Get-AvailableBackupPath {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return $Path
    }
    $directory = Split-Path -Parent $Path
    $baseName = [IO.Path]::GetFileNameWithoutExtension($Path)
    $extension = [IO.Path]::GetExtension($Path)
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $candidate = Join-Path $directory ($baseName + '_' + $stamp + $extension)
    $counter = 1
    while (Test-Path -LiteralPath $candidate) {
        $candidate = Join-Path $directory ($baseName + '_' + $stamp + '_' + $counter + $extension)
        $counter++
    }
    return $candidate
}

function Export-RegistryBackup {
    param([Parameter(Mandatory = $true)][string]$Path)

    Write-Host "正在导出注册表备份：$Path"
    & reg.exe export $script:UserShellFoldersNativePath $Path /y 2>&1 | Out-Host
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "注册表备份失败，退出码 $exitCode。详细日志见上方。"
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "注册表备份文件未生成：$Path"
    }
    Write-Host '注册表备份导出完成。'
}

function Initialize-TargetResources {
    param([Parameter(Mandatory = $true)][string]$DestinationRoot)

    Write-Host "正在创建恢复资源和防删除标记：$DestinationRoot"
    New-Item -ItemType Directory -Path $DestinationRoot -Force | Out-Null
    foreach ($marker in @($script:UserDataMarker, $script:BackupMarker)) {
        $markerPath = Join-Path $DestinationRoot $marker
        if (-not (Test-Path -LiteralPath $markerPath)) {
            New-Item -ItemType File -Path $markerPath | Out-Null
        }
    }
    Copy-Item -LiteralPath $script:SourceScriptPath -Destination (Join-Path $DestinationRoot $script:RestoreToolName) -Force
}

function Get-UserShellFolderSnapshot {
    $key = Get-Item -LiteralPath $script:UserShellFoldersPath
    $existingNames = @($key.GetValueNames())
    $names = @($script:FolderDefinitions | ForEach-Object { $_.ValueNames } | Select-Object -Unique)
    return @($names | ForEach-Object {
        $name = $_
        $exists = @($existingNames | Where-Object { $_ -ieq $name }).Count -gt 0
        [pscustomobject]@{
            Name = $name
            Exists = $exists
            Value = if ($exists) { $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) } else { $null }
            Kind = if ($exists) { $key.GetValueKind($name) } else { $null }
        }
    })
}

function Open-WritableUserShellFoldersKey {
    $prefix = 'HKEY_CURRENT_USER\'
    $subKeyPath = $script:UserShellFoldersNativePath.Substring($prefix.Length)
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($subKeyPath, $true)
    if ($null -eq $key) {
        throw "无法以可写方式打开注册表项：$($script:UserShellFoldersNativePath)"
    }
    return $key
}

function Set-ReferenceUserShellFolders {
    param([Parameter(Mandatory = $true)][array]$Plan)

    Write-Host '正在更新当前用户的 User Shell Folders 注册表路径。'
    $key = Open-WritableUserShellFoldersKey
    try {
        foreach ($item in $Plan) {
            Write-Host "注册表路径：$($item.Name) -> $($item.Destination)"
            foreach ($valueName in $item.ValueNames) {
                try {
                    $key.SetValue($valueName, $item.Destination, [Microsoft.Win32.RegistryValueKind]::ExpandString)
                }
                catch {
                    throw "写入注册表值失败：$($script:UserShellFoldersNativePath)\$valueName；$($_.Exception.Message)"
                }
            }
        }
    }
    finally {
        $key.Dispose()
    }
}

function Restore-UserShellFolderSnapshot {
    param([Parameter(Mandatory = $true)][array]$Snapshot)

    $key = Open-WritableUserShellFoldersKey
    try {
        foreach ($item in $Snapshot) {
            try {
                if ($item.Exists) {
                    $key.SetValue($item.Name, $item.Value, $item.Kind)
                }
                else {
                    $key.DeleteValue($item.Name, $false)
                }
            }
            catch {
                throw "恢复注册表值失败：$($script:UserShellFoldersNativePath)\$($item.Name)；$($_.Exception.Message)"
            }
        }
    }
    finally {
        $key.Dispose()
    }
}

function Get-SourceMergeItems {
    param([Parameter(Mandatory = $true)][string]$Source)

    $sourceRoot = Get-NormalizedPath -Path $Source
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($sourceRoot)
    while ($pending.Count -gt 0) {
        $directory = $pending.Pop()
        foreach ($child in @(Get-ChildItem -LiteralPath $directory -Force)) {
            $relativePath = $child.FullName.Substring($sourceRoot.Length).TrimStart([char[]]@('\', '/'))
            [pscustomobject]@{
                RelativePath = $relativePath
                IsContainer = $child.PSIsContainer
            }
            if ($child.PSIsContainer -and -not ($child.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                $pending.Push($child.FullName)
            }
        }
    }
}

function Initialize-MergeState {
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)]$ConflictState
    )

    $item = $State.Item
    $targetItem = Get-Item -LiteralPath $item.Destination -Force -ErrorAction SilentlyContinue
    if ($null -ne $targetItem -and -not $targetItem.PSIsContainer) {
        throw "$($item.Name) 的目标路径不是文件夹：$($item.Destination)"
    }
    $State.TargetExisted = $null -ne $targetItem
    if (-not $State.TargetExisted) {
        New-Item -ItemType Directory -Path $item.Destination | Out-Null
        $State.DestinationCreated = $true
    }
    if (-not $item.SourceExists) {
        return
    }

    foreach ($sourceItem in @(Get-SourceMergeItems -Source $item.Source)) {
        $targetPath = Join-Path $item.Destination $sourceItem.RelativePath
        $targetItem = Get-Item -LiteralPath $targetPath -Force -ErrorAction SilentlyContinue
        $entry = [pscustomobject]@{
            RelativePath = $sourceItem.RelativePath
            SourceIsContainer = $sourceItem.IsContainer
            TargetExisted = $null -ne $targetItem
            TargetIsContainer = $null -ne $targetItem -and $targetItem.PSIsContainer
            ConflictPath = $null
            ConflictSaved = $false
        }
        $State.Entries.Add($entry)
        if ($null -eq $targetItem -or ($sourceItem.IsContainer -and $targetItem.PSIsContainer)) {
            continue
        }

        $entry.ConflictPath = Join-Path (Join-Path $ConflictState.Path $item.TargetName) $sourceItem.RelativePath
        $conflictParent = Split-Path -Parent $entry.ConflictPath
        New-Item -ItemType Directory -Path $conflictParent -Force | Out-Null
        if (-not $sourceItem.IsContainer -and -not $targetItem.PSIsContainer) {
            Copy-Item -LiteralPath $targetPath -Destination $entry.ConflictPath
        }
        else {
            Move-Item -LiteralPath $targetPath -Destination $entry.ConflictPath
        }
        $entry.ConflictSaved = $true
        $ConflictState.HasConflicts = $true
        Write-Host "同名冲突，原目标项已保存：$targetPath -> $($entry.ConflictPath)"
    }
}

function Copy-UserFolder {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    $arguments = @(
        $Source, $Destination, '/E', '/IS', '/COPY:DAT', '/DCOPY:T', '/R:2', '/W:1', '/XJ'
    )
    & robocopy.exe @arguments 2>&1 | Out-Host
    $exitCode = $LASTEXITCODE
    if ($exitCode -ge 8) {
        throw "Robocopy 复制失败，退出码 $exitCode。详细日志见上方。"
    }
    Write-Host "Robocopy 执行完成，退出码 $exitCode。"
}

function Move-SourceToRollback {
    param([Parameter(Mandatory = $true)]$Item)

    Write-Host "正在暂存源目录以便回滚：$($Item.Source)"
    $parent = Split-Path -Parent $Item.Source
    $rollbackName = '.UserDirChanger_' + $Item.TargetName + '_' + [guid]::NewGuid().ToString('N')
    $rollbackPath = Join-Path $parent $rollbackName
    Move-Item -LiteralPath $Item.Source -Destination $rollbackPath
    return [pscustomobject]@{ Source = $Item.Source; RollbackPath = $rollbackPath }
}

function Undo-MergeCopies {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][array]$MergeStates)

    $warnings = [Collections.Generic.List[string]]::new()
    for ($index = $MergeStates.Count - 1; $index -ge 0; $index--) {
        $state = $MergeStates[$index]
        if ($state.DestinationCreated) {
            try {
                if (Test-Path -LiteralPath $state.Item.Destination) {
                    Remove-Item -LiteralPath $state.Item.Destination -Recurse -Force
                }
            }
            catch {
                $warnings.Add("清理新建目标目录失败：$($state.Item.Destination)；$($_.Exception.Message)")
            }
            continue
        }
        if (-not $state.TargetExisted) {
            continue
        }

        $entries = @($state.Entries.ToArray() | Sort-Object { $_.RelativePath.Length } -Descending)
        foreach ($entry in $entries) {
            $targetPath = Join-Path $state.Item.Destination $entry.RelativePath
            try {
                if ($entry.TargetExisted) {
                    if (-not $entry.ConflictSaved) {
                        continue
                    }
                    if (-not (Test-Path -LiteralPath $entry.ConflictPath)) {
                        throw "找不到冲突备份：$($entry.ConflictPath)"
                    }
                    if (Test-Path -LiteralPath $targetPath) {
                        Remove-Item -LiteralPath $targetPath -Recurse -Force
                    }
                    $targetParent = Split-Path -Parent $targetPath
                    if (-not (Test-Path -LiteralPath $targetParent)) {
                        New-Item -ItemType Directory -Path $targetParent -Force | Out-Null
                    }
                    Move-Item -LiteralPath $entry.ConflictPath -Destination $targetPath
                }
                elseif (Test-Path -LiteralPath $targetPath) {
                    Remove-Item -LiteralPath $targetPath -Recurse -Force
                }
            }
            catch {
                $warnings.Add("恢复目标项失败：$targetPath；$($_.Exception.Message)；冲突备份：$($entry.ConflictPath)")
            }
        }
    }
    return $warnings.ToArray()
}

function Complete-SourceRemoval {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][array]$SourceStates)

    foreach ($state in $SourceStates) {
        Write-Host "正在清理源目录回滚副本：$($state.RollbackPath)"
        try {
            Remove-Item -LiteralPath $state.RollbackPath -Recurse -Force
        }
        catch {
            Write-Warning "迁移已生效，但旧目录清理失败；数据仍保留在：$($state.RollbackPath)"
        }
    }
}

function Undo-Migration {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][array]$MergeStates,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][array]$SourceStates,
        [Parameter(Mandatory = $true)][array]$RegistrySnapshot,
        [Parameter(Mandatory = $true)]$ConflictState,
        [bool]$RestoreTargets
    )

    $warnings = [Collections.Generic.List[string]]::new()
    for ($index = $SourceStates.Count - 1; $index -ge 0; $index--) {
        $state = $SourceStates[$index]
        try {
            if ((Test-Path -LiteralPath $state.RollbackPath) -and -not (Test-Path -LiteralPath $state.Source)) {
                Move-Item -LiteralPath $state.RollbackPath -Destination $state.Source
            }
        }
        catch {
            $warnings.Add("恢复源目录失败：$($state.Source)；保留位置：$($state.RollbackPath)")
        }
    }
    if ($RestoreTargets) {
        $targetWarnings = @(Undo-MergeCopies -MergeStates $MergeStates)
        foreach ($warning in $targetWarnings) {
            $warnings.Add($warning)
        }
        if ($ConflictState.Created -and (Test-Path -LiteralPath $ConflictState.Path)) {
            if ($targetWarnings.Count -eq 0) {
                try {
                    Remove-Item -LiteralPath $ConflictState.Path -Recurse -Force
                    $ConflictState.Created = $false
                }
                catch {
                    $warnings.Add("清理合并冲突备份失败：$($ConflictState.Path)；$($_.Exception.Message)")
                }
            }
            else {
                $warnings.Add("目标目录未完全恢复，合并冲突备份保留在：$($ConflictState.Path)")
            }
        }
    }
    try {
        Restore-UserShellFolderSnapshot -Snapshot $RegistrySnapshot
    }
    catch {
        $warnings.Add("恢复注册表失败：$($_.Exception.Message)")
    }
    return $warnings.ToArray()
}

function Restart-UserExplorer {
    Write-Host '正在重启 Windows Explorer。'
    Get-Process -Name explorer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
    Start-Process -FilePath (Join-Path $env:windir 'explorer.exe')
}

function Close-ReferenceExplorerWindows {
    $titles = @('此电脑', '这台电脑', '计算机', '库')
    Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object {
        $_.MainWindowTitle -in $titles
    } | ForEach-Object { [void]$_.CloseMainWindow() }
}

function Show-UserMessage {
    param([Parameter(Mandatory = $true)][string]$Text)

    Write-Host $Text
}

function Read-UserConfirmation {
    param([Parameter(Mandatory = $true)][string]$Text)

    Write-Host ''
    Write-Host $Text
    $answer = Read-Host '请输入 Y、Yes 或 是（Y/Yes 不区分大小写）确认执行，其他输入或直接按 Enter 取消'
    return ([string]$answer).Trim() -in @('Y', 'Yes', '是')
}

function Remove-ReferenceGodModeFile {
    param([Parameter(Mandatory = $true)][string]$DestinationRoot)

    $driveRoot = [IO.Path]::GetPathRoot((Get-NormalizedPath -Path $DestinationRoot))
    $path = Join-Path $driveRoot $script:GodModeName
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        Remove-Item -LiteralPath $path -Force
    }
}

function Invoke-Migration {
    param(
        [Parameter(Mandatory = $true)][array]$Plan,
        [Parameter(Mandatory = $true)][string]$DestinationRoot,
        [Parameter(Mandatory = $true)][string]$RequestedBackupPath,
        [switch]$NoExplorerRestart
    )

    $registrySnapshot = Get-UserShellFolderSnapshot
    Initialize-TargetResources -DestinationRoot $DestinationRoot
    $actualBackupPath = Get-AvailableBackupPath -Path $RequestedBackupPath
    $backupDirectory = Split-Path -Parent $actualBackupPath
    New-Item -ItemType Directory -Path $backupDirectory -Force | Out-Null
    Export-RegistryBackup -Path $actualBackupPath
    Write-Host "注册表备份：$actualBackupPath"

    $sourceStates = [Collections.Generic.List[object]]::new()
    $mergeStates = [Collections.Generic.List[object]]::new()
    $conflictState = [pscustomobject]@{
        Path = Get-AvailableBackupPath -Path (Join-Path $DestinationRoot 'UserDirChanger_合并冲突备份')
        Created = $false
        HasConflicts = $false
    }
    $changesStarted = $false
    try {
        Set-ReferenceUserShellFolders -Plan $Plan
        $changesStarted = $true
        New-Item -ItemType Directory -Path $conflictState.Path | Out-Null
        $conflictState.Created = $true
        foreach ($item in $Plan) {
            $mergeState = [pscustomobject]@{
                Item = $item
                TargetExisted = $false
                DestinationCreated = $false
                Entries = [Collections.Generic.List[object]]::new()
            }
            $mergeStates.Add($mergeState)
            Initialize-MergeState -State $mergeState -ConflictState $conflictState
        }
        foreach ($item in $Plan) {
            if ($item.SourceExists) {
                Write-Host "正在合并$($item.Name)：$($item.Source) -> $($item.Destination)"
                Copy-UserFolder -Source $item.Source -Destination $item.Destination
            }
            else {
                Write-Warning "$($item.Name) 的源目录不存在，已创建目标目录并更新注册表。"
            }
        }
        foreach ($item in $Plan) {
            if ($item.SourceExists) {
                $sourceStates.Add((Move-SourceToRollback -Item $item))
            }
        }
        Complete-SourceRemoval -SourceStates $sourceStates.ToArray()
        if (-not $conflictState.HasConflicts) {
            try {
                Remove-Item -LiteralPath $conflictState.Path -Recurse -Force
                $conflictState.Created = $false
            }
            catch {
                Write-Warning "空合并冲突备份清理失败：$($conflictState.Path)；$($_.Exception.Message)"
            }
        }
    }
    catch {
        $originalError = $_.Exception.Message
        $rollbackWarnings = @()
        try {
            $rollbackWarnings = @(Undo-Migration -MergeStates $mergeStates.ToArray() -SourceStates $sourceStates.ToArray() -RegistrySnapshot $registrySnapshot -ConflictState $conflictState -RestoreTargets $changesStarted)
        }
        catch {
            $rollbackWarnings = @("回滚执行失败：$($_.Exception.Message)")
        }
        $details = if ($rollbackWarnings.Count -gt 0) { @($rollbackWarnings) -join '；' } else { '完成，未报告其他问题。' }
        throw "迁移失败，已尝试回滚。原始原因：$originalError；回滚：$details"
    }

    try {
        Remove-ReferenceGodModeFile -DestinationRoot $DestinationRoot
    }
    catch {
        Write-Warning $_.Exception.Message
    }
    if (-not $NoExplorerRestart) {
        Restart-UserExplorer
    }
    $completionText = "用户文件夹成功转移！`n如需还原，请运行目标目录中的 $script:RestoreToolName。"
    if ($conflictState.HasConflicts) {
        $completionText += "`n同名项的原目标版本保存在：$($conflictState.Path)"
    }
    Show-UserMessage -Text $completionText
}

function Import-RegistryBackup {
    param([Parameter(Mandatory = $true)][string]$Path)

    Write-Host "正在导入注册表备份：$Path"
    & regedit.exe /S $Path 2>&1 | Out-Host
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "注册表还原失败，退出码 $exitCode。详细日志见上方。"
    }
    Write-Host '注册表备份导入完成。'
}

function Remove-RestoreToolCopy {
    if (-not $script:IsRestoreTool) {
        return
    }
    $command = 'ping 127.0.0.1 -n 3 & del /q "' + $script:SourceScriptPath + '"'
    Start-Process -FilePath $env:ComSpec -ArgumentList @('/c', $command) -WindowStyle Hidden
}

function Invoke-Restore {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$ProfileRoot,
        [switch]$NoExplorerRestart
    )

    $explorerStopped = $false
    try {
        if (-not $NoExplorerRestart) {
            Write-Host '正在停止 Windows Explorer。'
            Get-Process -Name explorer -ErrorAction SilentlyContinue | Stop-Process -Force
            $explorerStopped = $true
        }
        $normalizedProfileRoot = Get-NormalizedPath -Path $ProfileRoot
        foreach ($definition in $script:FolderDefinitions) {
            $restoredPath = Get-NormalizedPath -Path (Join-Path $normalizedProfileRoot $definition.TargetName)
            New-Item -ItemType Directory -Path $restoredPath -Force | Out-Null
            Write-Host "$($definition.Name)：$restoredPath"
        }
        if (-not (Test-Path -LiteralPath (Join-Path $normalizedProfileRoot 'Desktop') -PathType Container)) {
            throw '恢复目录创建失败。'
        }
        Import-RegistryBackup -Path $Path
        if (-not $NoExplorerRestart) {
            Start-Sleep -Seconds 2
            Write-Host '正在启动 Windows Explorer。'
            Start-Process -FilePath (Join-Path $env:windir 'explorer.exe')
            $explorerStopped = $false
            Start-Sleep -Seconds 2
            Close-ReferenceExplorerWindows
        }
        Show-UserMessage -Text '还原完毕！请手动移动旧用户文件夹内的文件到新目录！如未生效请重启系统！'
        Remove-RestoreToolCopy
    }
    finally {
        if ($explorerStopped) {
            Start-Process -FilePath (Join-Path $env:windir 'explorer.exe')
        }
    }
}

function Show-FolderStatus {
    Write-Host "UserDirChanger $script:Version"
    $rows = foreach ($definition in $script:FolderDefinitions) {
        $currentPath = Get-CurrentFolderPath -Definition $definition
        [pscustomobject]@{
            文件夹 = $definition.Name
            当前路径 = $currentPath
            存在 = Test-Path -LiteralPath $currentPath
        }
    }
    $rows | Format-Table -AutoSize
}

function Resolve-RestoreBackupPath {
    if (-not [string]::IsNullOrWhiteSpace($BackupPath)) {
        $candidate = Get-NormalizedPath -Path $BackupPath
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            throw "找不到备份文件：$candidate"
        }
        return $candidate
    }
    $scriptCandidate = Join-Path $script:ProjectRoot $script:BackupFileName
    $targetCandidate = Join-Path (Get-NormalizedPath -Path $TargetRoot) $script:BackupFileName
    $candidates = if ($script:IsRestoreTool) { @($scriptCandidate, $targetCandidate) } else { @($targetCandidate, $scriptCandidate) }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }
    throw "找不到备份文件：$($candidates -join '、')"
}

function Invoke-Main {
    switch ($Action) {
        'Status' {
            Show-FolderStatus
            return
        }
        'Restore' {
            $resolvedBackupPath = Resolve-RestoreBackupPath
            if (-not $WhatIfPreference) {
                Assert-Administrator
            }
            if (-not $Force -and -not $WhatIfPreference) {
                $restoreExplorerResult = if ($NoExplorerRestart) { '不会停止或重启 Windows Explorer。' } else { '完成后会重启 Windows Explorer。' }
                $restoreConfirmation = @(
                    '即将还原用户文件夹注册表路径。'
                    "备份文件：$resolvedBackupPath"
                    "恢复位置：$RestoreProfileRoot"
                    ''
                    '可能产生的变更：'
                    '- 在恢复位置创建六类默认用户目录，不会清空已有目录。'
                    '- 导入上述备份中的 User Shell Folders 注册表设置。'
                    "- $restoreExplorerResult"
                    '- 不会自动搬回旧用户目录中的文件。'
                    '- 独立还原工具成功后会删除自身副本。'
                    ''
                    '只有输入 Y、Yes（不区分大小写）或“是”才会执行；其他输入或直接按 Enter 均取消。'
                ) -join [Environment]::NewLine
                if (-not (Read-UserConfirmation -Text $restoreConfirmation)) {
                    Show-UserMessage -Text '已取消，未还原用户文件夹。'
                    return
                }
            }
            if ($PSCmdlet.ShouldProcess($resolvedBackupPath, '创建系统盘用户目录、导入备份并恢复 Explorer')) {
                Invoke-Restore -Path $resolvedBackupPath -ProfileRoot $RestoreProfileRoot -NoExplorerRestart:$NoExplorerRestart
            }
            if ($WhatIfPreference) {
                Show-UserMessage -Text '预演完成，未创建目录、导入注册表或重启 Explorer。'
            }
            return
        }
        'Migrate' {
            $normalizedRoot = Get-NormalizedPath -Path $TargetRoot
            $driveRoot = [IO.Path]::GetPathRoot($normalizedRoot)
            if ($env:SystemDrive -eq 'D:' -and $driveRoot -eq 'D:\') {
                return
            }
            $plan = Get-MigrationPlan -ProfileRoot $SourceProfileRoot -DestinationRoot $normalizedRoot
            $requestedBackupPath = if ([string]::IsNullOrWhiteSpace($BackupPath)) { Join-Path $normalizedRoot $script:BackupFileName } else { Get-NormalizedPath -Path $BackupPath }
            $plan | Select-Object Name, Source, Destination, SourceExists | Format-Table -AutoSize
            if (-not $WhatIfPreference) {
                Assert-Administrator
            }
            if (-not $Force -and -not $WhatIfPreference) {
                $migrationExplorerResult = if ($NoExplorerRestart) { '不会停止或重启 Windows Explorer。' } else { '完成后会重启 Windows Explorer。' }
                $migrationConfirmation = @(
                    '即将迁移并合并以下六类用户文件夹：'
                    '桌面、文档、下载、音乐、图片、视频。'
                    "目标位置：$normalizedRoot"
                    ''
                    '可能产生的变更：'
                    '- 更新当前用户的 User Shell Folders 注册表路径。'
                    '- 合并源目录与目标目录，保留目标独有文件。'
                    '- 同名项使用源版本，原目标版本保存到合并冲突备份。'
                    '- 全部复制成功后删除源目录，失败时尝试回滚。'
                    '- 在目标目录创建注册表备份、还原工具和防删除标记。'
                    "- $migrationExplorerResult"
                    ''
                    '只有输入 Y、Yes（不区分大小写）或“是”才会执行；其他输入或直接按 Enter 均取消。'
                ) -join [Environment]::NewLine
                if (-not (Read-UserConfirmation -Text $migrationConfirmation)) {
                    Show-UserMessage -Text '已取消，未迁移用户文件夹。'
                    return
                }
            }
            if ($PSCmdlet.ShouldProcess($normalizedRoot, '备份注册表、迁移六类用户文件夹并提供失败回滚')) {
                Test-TargetDriveWritable -DestinationRoot $normalizedRoot
                Invoke-Migration -Plan $plan -DestinationRoot $normalizedRoot -RequestedBackupPath $requestedBackupPath -NoExplorerRestart:$NoExplorerRestart
            }
            if ($WhatIfPreference) {
                Show-UserMessage -Text '预演完成，未迁移用户文件夹或修改注册表。'
            }
            return
        }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    $exitCode = 0
    try {
        Invoke-Main
    }
    catch {
        Write-Error $_.Exception.Message -ErrorAction Continue
        $exitCode = 1
    }
    if ($script:IsPackaged -and -not $Force -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
        try {
            [void](Read-Host '按 Enter 键关闭窗口')
        }
        catch {
            Write-Verbose $_.Exception.Message
        }
    }
    if ($exitCode -ne 0) {
        if ($script:IsPackaged) {
            [Environment]::Exit($exitCode)
        }
        exit $exitCode
    }
}
