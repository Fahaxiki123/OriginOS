#requires -Version 7.0
[CmdletBinding()]param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$directory = Join-Path $repo 'output\虚拟机-1.4.1'
$advanced = Join-Path $directory '高级选项'
$launcher = Join-Path $PSScriptRoot 'launcher.mjs'
$node = 'C:\Program Files\nodejs\node.exe'

function Confirm-LocalPath([string]$Path) {
    $item = Get-Item -Force -LiteralPath $Path
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "目录或文件被重定向 $Path" }
}

foreach ($path in $repo, (Join-Path $repo 'output'), $directory, $advanced, $launcher, $node) {
    Confirm-LocalPath $path
}
foreach ($file in $launcher, (Join-Path $PSScriptRoot 'vm-disks.mjs')) {
    Confirm-LocalPath $file
    & $node --check $file
    if ($LASTEXITCODE -ne 0) { throw "启动器语法检查失败 $file" }
}
$source = [IO.File]::ReadAllText($launcher)
function Confirm-LauncherImage([string]$Name, [string]$File) {
    $found = [regex]::Match($source, "(?m)^const $Name = '([0-9A-F]{64})';")
    if (!$found.Success) { throw "启动器尚未固定 $Name" }
    Confirm-LocalPath $File
    if ((Get-FileHash -LiteralPath $File).Hash -cne $found.Groups[1].Value) {
        throw "发布文件与启动器摘要不符 $File"
    }
}
Confirm-LauncherImage 'helperHash' (Join-Path $advanced 'VM-Setup-Standalone.iso')
Confirm-LauncherImage 'isoHash' (Join-Path $repo 'output\ISO\1.4.1-日常自用版\FahaOS-1.4.1-Pro-Personal-Standalone.iso')

function Publish-LocalFile([string]$Path, [string]$Text) {
    $content = ($Text -replace '\r?\n',[Environment]::NewLine).TrimEnd() + [Environment]::NewLine
    if (Test-Path -LiteralPath $Path) {
        Confirm-LocalPath $Path
    } else {
        $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try {
            $bytes = [Text.UTF8Encoding]::new($false).GetBytes($content)
            $stream.Write($bytes, 0, $bytes.Length)
        } finally {
            $stream.Dispose()
        }
    }
    if ([IO.File]::ReadAllText($Path) -cne $content) { throw "发布文件不同，未覆盖 $Path" }
    Get-FileHash -LiteralPath $Path
}

$commands = [ordered]@{
    '启动我的系统.cmd' = 'boot'
    '体验全新系统.cmd' = 'view'
    '高级选项\重新安装系统.cmd' = 'setup'
}
foreach ($entry in $commands.GetEnumerator()) {
    $dest = Join-Path $directory $entry.Key
    $relative = [IO.Path]::GetRelativePath([IO.Path]::GetDirectoryName($dest), $launcher)
    $line = '"{0}" "%~dp0{1}" {2}' -f $node, $relative, $entry.Value
    $text = @('@echo off', 'setlocal', 'chcp 65001 >nul', $line, 'if errorlevel 1 (', '    pause', '    exit /b 1', ')') -join [Environment]::NewLine
    Publish-LocalFile $dest $text
}
Publish-LocalFile (Join-Path $advanced '使用说明.txt') ([IO.File]::ReadAllText((Join-Path $PSScriptRoot '使用说明.txt')))
