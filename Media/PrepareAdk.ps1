# 从微软官方 ADK 10.1.26100.9457 的签名 CAB 提取本地 amd64 部署工具，非系统安装。
[CmdletBinding()]
param(
    [string]$Cache=(Join-Path $PSScriptRoot 'Cache'),
    [string]$Destination=(Join-Path $PSScriptRoot 'ADK')
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$catalogPath=Join-Path $PSScriptRoot 'ADK-26100.9457.json'
if((Get-FileHash -LiteralPath $catalogPath).Hash -ne 'F9F3AC0491688FDEB5945E8A07DE5A7EDD6F7A6A6611A90E755A7FD00A8E84A1'){throw '部署工具清单与固定版本不同。'}
$catalog=Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
$baseUri='https://download.microsoft.com/download/8e0c0f5a-abb5-4358-a51b-168eb40b1590/adk/Installers/'
function New-FahaFolder([string]$Path){
    if($Path -notmatch '^[a-z]:\\' -or [IO.DriveInfo]::new($Path.Substring(0,3)).DriveType -ne 'Fixed'){throw '仅支持本地固定磁盘。'}
    for($parent=[IO.DirectoryInfo]::new($Path);$parent;$parent=$parent.Parent){
        if($parent.Exists -and ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw '拒绝重定向的工具目录。'}
    }
    [void][IO.Directory]::CreateDirectory($Path)
}
function Assert-FahaMicrosoft([string]$Path) {
    $signature=Get-AuthenticodeSignature -LiteralPath $Path
    if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)'){
        throw "微软签名无效，停止使用 $Path"
    }
}
New-FahaFolder $Cache
New-FahaFolder $Destination
foreach($package in $catalog){
    $cab=Join-Path $Cache $package.name
    if(!(Test-Path -LiteralPath $cab)){
        Write-Host "从微软下载 $($package.name)"
        Invoke-WebRequest -UseBasicParsing -Uri ($baseUri+$package.name) -OutFile $cab -TimeoutSec 120
    }
    if((Get-FileHash -LiteralPath $cab).Hash -ne $package.sha256){throw "微软 CAB 与固定版本不符，需核实缓存 $cab"}
    Assert-FahaMicrosoft $cab
    $work=Join-Path $Cache ([guid]::NewGuid().ToString('N'))
    New-FahaFolder $work
    & "$env:SystemRoot\System32\expand.exe" '-F:*' $cab $work | Out-Null
    if($LASTEXITCODE -ne 0){throw "无法提取数据包 $cab"}
    foreach($file in $package.files){
        $src=Join-Path $work $file.entry
        $dest=Join-Path $Destination $file.name
        if((Get-FileHash -LiteralPath $src).Hash -ne $file.sha256){throw "解压校验失败 $src"}
        New-FahaFolder ([IO.Path]::GetDirectoryName($dest))
        if(!(Test-Path -LiteralPath $dest)){[IO.File]::Copy($src,$dest,$false)}
        if((Get-FileHash -LiteralPath $dest).Hash -ne $file.sha256){throw "现有工具文件有差异 $dest"}
    }
}
foreach($file in 'amd64\Oscdimg\oscdimg.exe','amd64\DISM\dism.exe'){
    $path=Join-Path $Destination $file
    Assert-FahaMicrosoft $path
    Get-FileHash -LiteralPath $path | Format-List Path,Hash
}
Write-Host '提取完成。未安装 ADK、注册服务或更改系统设置。只在持有相应许可证的构建机上使用，请勿分发本地 ADK 目录。'
