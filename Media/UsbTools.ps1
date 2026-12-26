function Test-FahaSegments([string]$Sources){
    $parts=@(Get-ChildItem -LiteralPath $Sources -Force -File -Filter '*.swm')
    if($parts.Count -lt 2){throw 'WIM 拆分未产生多个分片。'}
    $identity=''
    foreach($part in $parts){
        if($part.Length -ge 4GB -or $part.Length -lt 48){throw "分片大小不符合 FAT32 要求 $($part.Name)"}
        $reader=[IO.BinaryReader]::new([IO.File]::OpenRead($part.FullName))
        try{$header=$reader.ReadBytes(48)}finally{$reader.Dispose()}
        if([Text.Encoding]::ASCII.GetString($header,0,5) -ne 'MSWIM'){throw '分片不是有效的 WIM 文件。'}
        $guid=[BitConverter]::ToString($header,24,16)
        if(!$identity){$identity=$guid}
        $n=[BitConverter]::ToUInt16($header,40)
        $count=[BitConverter]::ToUInt16($header,42)
        $name=if($n -eq 1){'install.swm'}else{"install$n.swm"}
        if($identity -ne $guid -or $count -ne $parts.Count -or $n -lt 1 -or $n -gt $count -or $name -ne $part.Name){
            throw "分片缺失、顺序或映像标识不一致 $($part.Name)"
        }
    }
}
function Assert-FahaHashTable([string]$Folder,[object[]]$Index){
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
    foreach($required in 'sources\boot.wim','bootmgr','efi\boot\bootx64.efi','FahaOS\FahaOS.exe'){
        if(!$entries.ContainsKey($required)){throw "缺少 $required"}
    }
}
function Assert-FahaUsb([object]$Disk,[object]$Volume,[object]$Partition,[long]$Bytes,[switch]$Readback){
    if($Disk.BusType -ne 'USB' -or $Disk.IsBoot -ne $false -or $Disk.IsSystem -ne $false -or $Disk.IsReadOnly -ne $false -or $Disk.IsOffline -ne $false -or $Disk.NumberOfPartitions -ne 1){
        throw '仅可选择单分区、可写、非系统、非启动 USB 设备。'
    }
    if($Partition.IsSystem -ne $false -or $Partition.IsBoot -ne $false -or $Partition.DiskNumber -ne $Disk.Number -or $Partition.DriveLetter -ne $Volume.DriveLetter){
        throw '分区身份无法确认或是启动分区。'
    }
    if($Volume.DriveType -ne 'Removable' -or $Volume.FileSystem -ne 'FAT32' -or !$Volume.UniqueId -or !$Disk.UniqueId -or (!$Readback -and $Volume.SizeRemaining -lt ($Bytes+128MB))){
        throw '需要容量充足、具有稳定标识的 FAT32 可移动卷。'
    }
}
function Get-FahaUsbIdentity([string]$Letter,[long]$Bytes,[switch]$Readback){
    if($Letter -notmatch '^[A-Za-z]$' -or ($Letter+':') -eq $env:SystemDrive){throw '拒绝无效或系统盘符。'}
    try{
        $vol=Get-Volume -DriveLetter $Letter -ErrorAction Stop
        $p=Get-Partition -DriveLetter $Letter -ErrorAction Stop
        $d=Get-Disk -Number $p.DiskNumber -ErrorAction Stop
    }catch{throw "无法核实 USB 卷、分区或物理磁盘。请检查设备和盘符，若被拒绝访问，请在管理员 PowerShell 中重新核对。原始错误 $($_.Exception.Message)"}
    if(@($vol).Count -ne 1 -or @($p).Count -ne 1 -or @($d).Count -ne 1 -or $vol.DriveLetter -ne $Letter){throw '目标卷、分区或磁盘不唯一。'}
    Assert-FahaUsb $d $vol $p $Bytes -Readback:$Readback
    if($vol.UniqueId -notmatch '^\\\\\?\\Volume\{[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\}\\$'){throw '卷 GUID 无效，拒绝回退到盘符复制。'}
    $path=($Letter.ToUpperInvariant()+':\')
    if(!$Readback){
        $existing=@(Get-ChildItem -LiteralPath $path -Force -ErrorAction Stop | Where-Object { !$_.PSIsContainer -or $_.Name -notin 'System Volume Information','$RECYCLE.BIN' })
        if($existing.Count){throw '目标卷已有文件。工具不删除、不覆盖、不合并。'}
    }
    [pscustomobject]@{Name=$d.FriendlyName;Number=$d.Number;DiskId=$d.UniqueId;VolumeId=$vol.UniqueId;Bytes=[long]$d.Size;Root=$path;Volume=$vol}
}
function Assert-FahaSameUsb([object]$Before,[object]$Now){
    foreach($field in 'DiskId','VolumeId','Number','Bytes','Root'){
        if($Before.$field -ne $Now.$field){throw '目标设备已变化，已停止。'}
    }
}
function Get-FahaUsbParent([string]$Target){
    $folder=[IO.Path]::GetDirectoryName($Target)
    # Windows PowerShell 5.1 解析卷根目录文件时会丢掉 GUID 后面的反斜线。
    if($folder -match '^\\\\\?\\Volume\{[0-9a-f-]{36}\}$'){$folder+='\'}
    return [IO.DirectoryInfo]::new($folder)
}
function Copy-FahaNewFile([string]$Source,[string]$Target,[long]$Bytes){
    $parent=Get-FahaUsbParent $Target
    for($p=$parent;$p;$p=$p.Parent){if($p.Exists -and ($p.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw '检测到目标重定向，复制已停止。'}}
    if(!$parent.Exists){
        if($parent.FullName -match '^\\\\\?\\Volume\{[0-9a-f-]{36}\}\\$'){throw '目标卷根目录不可用，已停止。'}
        [void][IO.Directory]::CreateDirectory($parent.FullName)
    }
    $from=[IO.File]::Open($Source,'Open','Read','Read')
    try{
        if($from.Length -ne $Bytes){throw '源文件大小已变化，停止写入。'}
        $to=[IO.File]::Open($Target,'CreateNew','Write','None')
        try{$from.CopyTo($to,1048576);$to.Flush($true)}finally{$to.Dispose()}
    }finally{$from.Dispose()}
}
function Test-FahaUsbReadback([string]$Root,[object[]]$Items){
    foreach($item in $Items){
        $path=[IO.Path]::Combine($Root,$item.Path)
        $stream=[IO.File]::OpenRead($path)
        try{
            if($stream.Length -ne $item.Length -or (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne $item.SHA256){throw "写盘后复验失败 $($item.Path)"}
        }finally{$stream.Dispose()}
    }
}
