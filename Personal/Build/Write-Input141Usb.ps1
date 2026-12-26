#requires -Version 5.1
# 默认仅核对本地文件，不主动选盘、不格式化。显式写入仍需现场核对。
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Folder,[string]$DriveLetter,[switch]$Write,[switch]$VerifyOnly)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
# The normal media writer still requires both control centers. This writer
# accepts only the 1,100 exact path, length and digest tuples from the private release.
$media=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\Media'))
$files=@{
    'FahaMedia.psm1'='E0D7C498ECCE322FA216916A60954200EC005779C57F278541521D75EC581871'
    'WindowsMedia.cs'='9C5B3C06C9A4802F45B3A36074DE0E42EB1F1221C5B2D44B354BAC38A9B14535'
    'UsbTools.ps1'='E89BE1F80EA6FABA3BE93BE8BF6C9FFAECC7CE2674E351FBBFEAF0D1E15EA0FE'
}
foreach($key in $files.Keys){
    $file=Get-Item -LiteralPath (Join-Path $media $key)
    if($file.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or (Get-FileHash -LiteralPath $file.FullName).Hash -cne $files[$key]){throw "Unexpected dependency $key"}
}
Import-Module (Join-Path $media 'FahaMedia.psm1') -Force
. (Join-Path $media 'UsbTools.ps1')
function Assert-StandaloneHashTable([string]$Folder,[object[]]$Index){
    $entries=@{}
    foreach($item in $Index){
        if(!$item.Path -or $item.Path -match '(^\\)|[:/]|\\\\|[ .\\]$|[. ]\\|(?:^|\\)(?:\.{1,2}|CON|NUL|PRN|AUX|COM[0-9]|LPT[0-9])(?:\.|\\|$)|[\x00-\x1f<>"|?*]' -or $item.SHA256 -notmatch '^[A-F0-9]{64}$' -or $entries.ContainsKey($item.Path)){
            throw '目录索引有重复或越界路径。'
        }
        $entries[$item.Path]=$item
    }
    $result=@(Get-FahaTreeHashes $Folder)
    if($result.Count -ne $Index.Count){throw '目录文件数与记录不一致。'}
    foreach($actual in $result){
        if(!$entries.ContainsKey($actual.Path) -or $entries[$actual.Path].SHA256 -ne $actual.SHA256 -or $entries[$actual.Path].Length -ne $actual.Length){
            throw "文件与记录不符 $($actual.Path)"
        }
    }
    foreach($required in 'sources\boot.wim','bootmgr','efi\boot\bootx64.efi','sources\$OEM$\$1\Program Files\FahaOS\Personal\Setup.ps1','sources\$OEM$\$1\Program Files\FahaOS\Personal\Input.ps1','sources\install.swm','sources\install2.swm'){
        if(!$entries.ContainsKey($required)){throw "缺少 $required"}
    }
}

if($Write -and $VerifyOnly){throw '写入和只读复验不可同时启用。'}
if(($Write -or $VerifyOnly) -and !$DriveLetter){throw '写入或只读复验需要指定 -DriveLetter。'}
if($Write){
    $caller=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if(!$caller.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw '实际复制并刷新卷缓存需要管理员 PowerShell。脚本不会自行提权。'}
    if(!(Get-Command 'Storage\Write-VolumeCache' -ErrorAction SilentlyContinue)){throw '系统未提供 Write-VolumeCache，不能执行写盘。'}
}
$Folder=Resolve-FahaDirectory (Resolve-Path -LiteralPath $Folder).Path
$manifest=Get-Content -LiteralPath "$Folder.json" -Encoding UTF8 -Raw | ConvertFrom-Json
if($manifest.Schema -ne 'FahaOS.Fat32.1'){throw '找不到正确的分片清单。'}
$null=Get-FahaSource $manifest.SourceSHA256
$items=@($manifest.Items)
if(@($items | Where-Object Length -ge 4GB).Count){throw '存在超大文件。'}
if($manifest.Variant -cne 'Standalone.1.4.1' -or $manifest.Audience -cne 'Personal' -or
   $manifest.Split -isnot [bool] -or !$manifest.Split -or $manifest.ControlCenterIncluded -isnot [bool] -or
   $manifest.ControlCenterIncluded -or $items.Count -ne 1100 -or $manifest.ISO -cnotmatch '^[A-F0-9]{64}$'){
    throw '只接受 1.4.1 日常自用版的完整 FAT32 清单。'
}
[string[]]$fileList=@(foreach($item in $items){
    if($item.Path -match '(^|\\)FahaOS\.(exe|lnk)$|^FahaOS\\' -or $item.Length -lt 0){throw '清单中发现旧控制中心或异常长度。'}
    '{0}|{1}|{2}' -f $item.Path,([int64]$item.Length).ToString([Globalization.CultureInfo]::InvariantCulture),$item.SHA256
})
[Array]::Sort($fileList,[StringComparer]::Ordinal)
$hash=[Security.Cryptography.SHA256]::Create()
try{$digest=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes(($fileList -join [char]10)))).Replace('-','')}finally{$hash.Dispose()}
if($digest -cne 'C963585E1DC041E9E220C7F7986315F38EE311C5C4402F03AD331CFB05C05D12'){throw '日常自用版路径、长度或摘要不符。'}
if(@(Get-ChildItem -LiteralPath $Folder -Recurse -Force|Where-Object {$_.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)}).Count){throw '源目录包含重定向文件或目录。'}
Assert-StandaloneHashTable $Folder $items
if($manifest.Split){Test-FahaSegments (Join-Path $Folder 'sources')}
elseif(!(Test-Path -LiteralPath (Join-Path $Folder 'sources\install.wim')) -and !(Test-Path -LiteralPath (Join-Path $Folder 'sources\install.esd'))){throw '缺少安装映像。'}
$size=($items | Measure-Object -Property Length -Sum).Sum
Write-Host "本机文件已核对，类型 $($manifest.Audience)，总计 $($items.Count) 个文件、$([math]::Round($size/1GB,2)) GiB。"
if(!$DriveLetter){
    Write-Host '未指定目标，仅核对本地文件。'
    return
}
$usb=Get-FahaUsbIdentity $DriveLetter $size -Readback:$VerifyOnly
Write-Host "目标 $($usb.Root)  ·  磁盘 $($usb.Number)  ·  $($usb.Name)  ·  $([math]::Round($usb.Bytes/1GB,2)) GiB"
if($VerifyOnly){
    Test-FahaUsbReadback $usb.VolumeId $items
    Assert-FahaSameUsb $usb (Get-FahaUsbIdentity $DriveLetter $size -Readback)
    Write-Host '已按本机分片清单核对目标卷上的全部预期文件。没有修改文件，也没有核验引导。'
    return
}
if(!$Write){Write-Host '仅核对，未写入。';return}
if($manifest.Audience -eq 'Personal'){Write-Host '此介质请求新装不自动加密，仅限本人使用，不可分享。'}
$token="COPY-$($DriveLetter.ToUpperInvariant())-$($usb.Number)-$($usb.Bytes)"
$typed=Read-Host "确认是已备份且可清空的目标 U 盘后，输入 $token 进行复制。其他输入退出"
if($typed -cne $token){throw '已取消，无写入。'}
$recheck=Get-FahaUsbIdentity $DriveLetter $size
Assert-FahaSameUsb $usb $recheck
# 使用卷 GUID 锁定复制目标，避免插拔盘符被其他设备复用。所有文件均为新建且禁止覆盖。
foreach($file in $items){
    $source=Join-Path $Folder $file.Path
    $target=[IO.Path]::Combine($usb.VolumeId,$file.Path)
    Copy-FahaNewFile $source $target $file.Length
}
$written=Get-FahaUsbIdentity $DriveLetter $size -Readback
Assert-FahaSameUsb $usb $written
Write-Host '正在刷新卷缓存并重新读取全部预期文件，请勿拔盘。'
Storage\Write-VolumeCache -InputObject $written.Volume -ErrorAction Stop
Test-FahaUsbReadback $usb.VolumeId $items
Assert-FahaSameUsb $usb (Get-FahaUsbIdentity $DriveLetter $size -Readback)
Write-Host '已请求系统刷新缓存，文件哈希复验通过。请安全弹出，重新插入后用 -VerifyOnly 单独复验。仍须验证实体 UEFI 启动。'
