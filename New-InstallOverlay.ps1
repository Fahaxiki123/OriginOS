#requires -Version 7.2
# Only assemble files in a new directory. This script never launches the payload or any installer.
[CmdletBinding()]
param([string]$InstallerDirectory,[ValidatePattern('^[A-Za-z0-9_-]{1,32}$')][string]$BuildName='OriginOS-1.4.1')
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if(-not $IsWindows){throw '请在 Windows 的 PowerShell 7 中使用此脚本。'}
$personal=Join-Path $PSScriptRoot 'Personal'
$targetParent=Join-Path $PSScriptRoot 'out'
$final=Join-Path $targetParent $BuildName
function Confirm-PlainFolder([string]$Path){
    for($i=[IO.DirectoryInfo]::new($Path);$i;$i=$i.Parent){
        if($i.LinkTarget -or ($i.Exists -and $i.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint))){throw "拒绝重定向路径 $Path"}
    }
}
function Confirm-PlainItem([string]$Path,[string]$Hash) {
    Confirm-PlainFolder ([IO.Path]::GetDirectoryName($Path))
    $item=Get-Item -Force -LiteralPath $Path
    if($item.PSIsContainer -or $item.LinkType -or $item.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or
        (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -cne $Hash){throw "源文件或摘要不匹配 $Path"}
}
Confirm-PlainFolder $final
if(Test-Path -LiteralPath $final){throw '输出目录已存在。请指定另一个 -BuildName，原目录不会被覆盖。'}
& (Join-Path $personal 'Daily141\Ensure-Profile.ps1') -CreateIfMissing
$manifest=Join-Path $personal 'Release141.files.json'
Confirm-PlainItem $manifest 'F92932B3EEE9F0DC72893607A70D9AB0A59C80474975FB0278E580D60A57E6A6'
$answer=Join-Path $personal 'Setup\Answer.xml'
$answerHash='0B1E83449FE922D85ADEE6CE3E768E8B429026462F5996531E030F1BA10DBDA4'
Confirm-PlainItem $answer $answerHash
$rows=Get-Content -LiteralPath $manifest -Encoding utf8 -Raw | ConvertFrom-Json
$plan=@(foreach($row in $rows) {
    $file=foreach($base in 'Daily141\Payload','Common','.'){
        $p=Join-Path (Join-Path $personal $base) $row.Path
        if([IO.File]::Exists($p)){$p}
    }
    if(@($file).Count -ne 1){throw "应有且仅有一份 $($row.Path)"}
    [pscustomobject]@{Source=$file;Relative='sources\$OEM$\$1\Program Files\FahaOS\Personal\'+$row.Path;Hash=$row.SHA256}
})
if($plan.Count -ne 17){throw '个人设置文件数量异常'}
$plan+=[pscustomobject]@{Source=$answer;Relative='autounattend.xml';Hash=$answerHash}
if($InstallerDirectory){
    $packageList=Join-Path $PSScriptRoot 'Software\desktop-packages.json'
    Confirm-PlainItem $packageList 'FECE835896D8FE2CE6E89DA050308D7C21798DAA84D76C0B11CE0B1DFCEE835E'
    $packageDir=(Resolve-Path -LiteralPath $InstallerDirectory).Path
    foreach($app in (Get-Content -LiteralPath $packageList -Encoding utf8 -Raw|ConvertFrom-Json).Files){
        $plan+=[pscustomobject]@{Source=(Join-Path $packageDir $app.Name);Relative='sources\$OEM$\$1\Users\Public\Desktop\常用软件安装包\'+$app.Name;Hash=$app.SHA256}
    }
}
foreach($entry in $plan){Confirm-PlainItem $entry.Source $entry.Hash}
[void][IO.Directory]::CreateDirectory($targetParent)
Confirm-PlainFolder $targetParent
$stage=Join-Path $targetParent ('pending-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($stage)
foreach($entry in $plan){
    $dst=Join-Path $stage $entry.Relative
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dst))
    [IO.File]::Copy($entry.Source,$dst,$false)
    Confirm-PlainItem $dst $entry.Hash
}
[IO.Directory]::Move($stage,$final)
Write-Output "已生成 $($plan.Count) 个文件，复核通过。$final"
Write-Output '仅生成目录。合并进安装介质前请核对应答文件中的设备加密、账户与初始配置设置。'
