Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if(!('FahaMedia.Imaging' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot 'WindowsMedia.cs')}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$script:isoHashes=@{
    'B795B52D598BF8FDEA5975844731F4A50C5713876CEFC513884354272B023AF0'='简体中文'
    '2CAE58B58BBA4FBFABAE98407DDE812FE2059B90FCE51EBA2D43B92E82F1D822'='家庭版（仅限中国）'
    '95FE575E6E8069BD6A151F0AAC784589C0D752794D20F51C4138F5796428934E'='专业中文版'
}
$script:allow=@('FahaOS.exe','使用说明.md','Licenses\LICENSE.TXT','Licenses\THIRD-PARTY-NOTICES.TXT',
    'Probe\Scan.ps1','Probe\Hardware.psm1','Settings\Profiles\Default.json','Settings\Profiles\Gaming.json',
    'Settings\Profiles\Laptop.json','Settings\Profiles\Developer.json')
function Resolve-FahaDirectory([string]$Path){
    $dir=[IO.DirectoryInfo]::new([IO.Path]::GetFullPath($Path))
    if($dir.FullName -notmatch '^[a-z]:\\' -or [IO.DriveInfo]::new($dir.Root.FullName).DriveType -ne 'Fixed'){throw '构建工作区必须在本地固定磁盘上。'}
    for($p=$dir;$p;$p=$p.Parent){if($p.Exists -and ($p.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw '构建路径中有重定向目录。'}}
    return $dir.FullName
}
function New-FahaDirectory([string]$Path){
    if(Test-Path -LiteralPath $Path){throw "不覆盖已有目录 $Path"}
    [void][IO.Directory]::CreateDirectory($Path)
}
function Get-FahaSource([string]$Hash){
    if(!$script:isoHashes.ContainsKey($Hash)){throw "原版 SHA256 与微软 26H2 简体中文固定清单不符，停止构建。实测 $Hash"}
    return $script:isoHashes[$Hash]
}
function Read-FahaImages([string]$Xml,[string]$Edition,[string]$SourceHash=''){
    $doc=New-Object System.Xml.XmlDocument
    $doc.XmlResolver=$null
    $doc.LoadXml($Xml)
    $images=@(foreach($item in $doc.WIM.IMAGE){
        $w=$item.WINDOWS
        $version=$w.VERSION
        $id=[string]$w.EDITIONID
        # 启用包版本在 WIM 中可能保留基线构建号。仅在完整原版 ISO 已匹配 26H2 固定摘要时接受该情况。
        $baseline=[int]$version.BUILD -in 26100,26200 -and $script:isoHashes.ContainsKey($SourceHash)
        if([int]$w.ARCH -ne 9 -or [int]$version.MAJOR -ne 10 -or ([int]$version.BUILD -ne 26300 -and !$baseline) -or [string]$w.LANGUAGES.DEFAULT -ne 'zh-CN'){
            throw "索引 $($item.INDEX) 不符合 Windows 11 26H2 x64 简体中文目标。读取到架构 $($w.ARCH)，版本 $($version.BUILD)，语言 $($w.LANGUAGES.DEFAULT)。"
        }
        if($id -notmatch '^[a-z0-9]+$' -or [int]$item.INDEX -lt 1){throw '版本标识或索引无效。'}
        [pscustomobject]@{Index=[int]$item.INDEX;Edition=$id;Name=[string]$item.NAME;Build="$($version.BUILD).$($version.SPBUILD)";Language=[string]$w.LANGUAGES.DEFAULT}
    })
    if(!$images.Count -or @($images | Where-Object Edition -eq $Edition).Count -ne 1){throw "没有找到唯一的 $Edition 索引，请选用与设备许可相符的镜像。"}
    return $images
}
function Get-FahaImages([string]$Path,[string]$Edition,[string]$SourceHash=''){
    return Read-FahaImages ([FahaMedia.Imaging]::ImageXml($Path)) $Edition $SourceHash
}
function Resolve-FahaAdk([string]$Adk){
    $manifest=Join-Path $PSScriptRoot 'ADK-26100.9457.json'
    if((Get-FileHash -LiteralPath $manifest).Hash -ne 'F9F3AC0491688FDEB5945E8A07DE5A7EDD6F7A6A6611A90E755A7FD00A8E84A1'){throw 'ADK 数据清单版本不符。'}
    $packages=Get-Content -LiteralPath $manifest -Encoding UTF8 -Raw | ConvertFrom-Json
    foreach($file in $packages.files){
        $path=Join-Path $Adk $file.name
        if(!(Test-Path -LiteralPath $path -PathType Leaf)){throw "缺少 ADK 10.1.26100.9457 的 $($file.name)，请先运行 PrepareAdk.ps1。"}
        if((Get-FileHash -LiteralPath $path).Hash -ne $file.sha256){throw "ADK 校验未通过 $path"}
    }
    [pscustomobject]@{Oscdimg=(Join-Path $Adk 'amd64\Oscdimg\oscdimg.exe');Dism=(Join-Path $Adk 'amd64\DISM\dism.exe')}
}
function Expand-FahaCenter([string]$Zip,[string]$Destination){
    $pack=[IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $names=@($pack.Entries | ForEach-Object {$_.FullName.Replace('/','\')})
        if($names.Count -ne $script:allow.Count -or (Compare-Object $script:allow $names -CaseSensitive)){throw '拒绝不在通用清单中的 ZIP 内容。请排除私人配置、日志、软件清单与额外脚本。'}
        foreach($entry in $pack.Entries){
            if($entry.Length -le 0 -or $entry.Length -gt 250MB){throw '控制中心文件过大或为空。'}
        }
        New-FahaDirectory $Destination
        foreach($entry in $pack.Entries){
            $dest=Join-Path $Destination $entry.FullName.Replace('/','\')
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$dest,$false)
        }
    } finally {$pack.Dispose()}
}
function Add-FahaCenter([string]$Stage,[string]$Zip){
    $oem=Join-Path $Stage 'sources\$OEM$\$1'
    $program=Join-Path $oem 'Program Files\FahaOS'
    $menu=Join-Path $oem 'ProgramData\Microsoft\Windows\Start Menu\Programs'
    $portable=Join-Path $Stage 'FahaOS'
    if(Test-Path -LiteralPath (Join-Path $Stage 'sources\$OEM$')){throw '检测到已有 OEM 内容，不予覆盖。'}
    Expand-FahaCenter $Zip $portable
    New-FahaDirectory $program
    foreach($file in $script:allow){
        $from=Join-Path $portable $file
        $to=Join-Path $program $file
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
        [IO.File]::Copy($from,$to,$false)
        if((Get-FileHash -LiteralPath $from).Hash -ne (Get-FileHash -LiteralPath $to).Hash){throw '控制中心离线副本校验失败。'}
    }
    New-FahaDirectory $menu
    [FahaMedia.Imaging]::StartShortcut((Join-Path $menu 'FahaOS.lnk'))
}
function Add-FahaPersonalEncryptionChoice([string]$Stage){
    $file=Join-Path $Stage 'autounattend.xml'
    if(Test-Path -LiteralPath $file){throw '不覆盖已有的应答文件。'}
    $content=@'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="specialize">
    <component name="Microsoft-Windows-SecureStartup-FilterDriver" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <PreventDeviceEncryption>true</PreventDeviceEncryption>
    </component>
  </settings>
</unattend>
'@
    [IO.File]::WriteAllText($file,$content,[Text.UTF8Encoding]::new($false))
}
function Assert-FahaTree([string]$Stage){
    $required=@('bootmgr','bootmgr.efi','setup.exe','boot\etfsboot.com','boot\bcd','efi\boot\bootx64.efi','efi\microsoft\boot\efisys.bin','sources\boot.wim')
    foreach($item in $required){
        $path=Join-Path $Stage $item
        if(!(Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path -Force).Length -lt 1){throw "介质缺少 $item"}
    }
    foreach($name in 'autounattend.xml','unattend.xml','sources\unattend.xml','sources\PID.txt','sources\EI.cfg','sources\$OEM$'){
        if(Test-Path -LiteralPath (Join-Path $Stage $name)){throw "检测到预置安装控制项 $name，停止以保留手选行为。"}
    }
    $images=@(Get-ChildItem -LiteralPath (Join-Path $Stage 'sources') -File -Force | Where-Object Name -in 'install.wim','install.esd')
    if($images.Count -ne 1){throw '安装映像不存在或有多个。'}
    return $images[0].FullName
}
function Get-FahaTreeHashes([string]$Stage){
    foreach($file in (Get-ChildItem -LiteralPath $Stage -Recurse -Force -File | Sort-Object FullName)){
        if($file.Attributes -band [IO.FileAttributes]::ReparsePoint){throw '拒绝重定向文件。'}
        [pscustomobject]@{Path=$file.FullName.Substring($Stage.Length+1);Length=$file.Length;SHA256=(Get-FileHash -LiteralPath $file.FullName).Hash}
    }
}
function New-FahaIso([string]$Stage,[string]$Oscdimg,[string]$SevenZip,[string]$ImageFile){
    $job=Split-Path -Parent $Stage
    $target=Join-Path $job 'FahaOS-26H2-x64.iso'
    $order=Join-Path $job 'order.txt'
    if((Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $order)){throw '目标目录中已有构建产物。'}
    $priority=@('boot\bcd','boot\boot.sdi','boot\bootfix.bin','boot\bootsect.exe','boot\etfsboot.com','boot\memtest.exe','bootmgr','bootmgr.efi',
        'efi\boot\bootx64.efi','efi\microsoft\boot\bcd','efi\microsoft\boot\efisys.bin','sources\boot.wim')
    [string[]]$orderLines=$priority | Where-Object {Test-Path -LiteralPath (Join-Path $Stage $_) -PathType Leaf}
    [IO.File]::WriteAllLines($order,$orderLines,[Text.Encoding]::ASCII)
    $argsList=@('-m','-o','-h','-u2','-udfver102','-lFAHAOS_26H2','-yo..\order.txt',
        '-bootdata:2#p0,e,bboot\etfsboot.com#pEF,e,befi\microsoft\boot\efisys.bin','.','..\FahaOS-26H2-x64.iso')
    Push-Location -LiteralPath $Stage
    try{
        & $Oscdimg @argsList | Out-Host
        if($LASTEXITCODE -ne 0){throw "Oscdimg 构建失败，代码 $LASTEXITCODE。"}
    }finally{Pop-Location}
    [FahaMedia.Imaging]::CheckBoot($target,(Join-Path $Stage 'boot\etfsboot.com'),(Join-Path $Stage 'efi\microsoft\boot\efisys.bin'))
    Write-Host '已核对 El Torito 目录与 BIOS、UEFI 两份引导数据。正在读取成品 UDF…'
    & $SevenZip t -tUdf -bsp0 -bso0 -- $target
    if($LASTEXITCODE -ne 0){throw 'UDF 全盘读取测试失败。'}
    $verify=@('sources\boot.wim',"sources\$ImageFile",'efi\boot\bootx64.efi','FahaOS\FahaOS.exe','sources\$OEM$\$1\Program Files\FahaOS\FahaOS.exe','sources\$OEM$\$1\ProgramData\Microsoft\Windows\Start Menu\Programs\FahaOS.lnk')
    if(Test-Path -LiteralPath (Join-Path $Stage 'autounattend.xml')){$verify+='autounattend.xml'}
    if(Test-Path -LiteralPath (Join-Path $Stage 'sources\EI.cfg')){$verify+='sources\EI.cfg'}
    foreach($name in $verify){
        $expected=(Get-FileHash -LiteralPath (Join-Path $Stage $name)).Hash
        if([FahaMedia.Imaging]::ArchiveHash($SevenZip,$target,$name) -ne $expected){throw "成品回读不匹配 $name"}
    }
    return $target
}
