function Test-PersonalDisc([string]$Disc,[object[]]$Items,[switch]$SingleIndex){
    $map=ConvertTo-PersonalMap $Items
    $entries=@(& $seven l -tUdf -slt -ba -sccUTF-8 -- $Disc)
    Assert-Personal ($LASTEXITCODE -eq 0) '7-Zip 读取 UDF 目录失败。'
    $seen=@{}
    $path=$null;$folder=$null
    foreach($line in $entries){
        if($line.StartsWith('Path = ')){$path=$line.Substring(7);$folder=$null}
        elseif($line.StartsWith('Folder = ')){$folder=$line.Substring(9)}
        elseif($line.StartsWith('Size = ') -and $folder -eq '-'){
            Assert-Personal ($map.ContainsKey($path) -and !$seen.ContainsKey($path) -and $map[$path].Path -ceq $path -and [int64]$line.Substring(7) -eq $map[$path].Length) "UDF 条目名称或长度不符 $path"
            $seen.Add($path,$true)
        }
    }
    Assert-Personal ($seen.Count -eq $Items.Count) 'UDF 目录与 staging 清单不一致。'
    $must=@('autounattend.xml','setup.exe','bootmgr','bootmgr.efi','boot\bcd','boot\etfsboot.com','efi\boot\bootx64.efi','efi\microsoft\boot\efisys.bin','sources\install.wim','sources\boot.wim')
    if($SingleIndex -or $map.ContainsKey('sources\EI.cfg')){$must+='sources\EI.cfg'}
    foreach($entry in $must){Assert-Personal ($map.ContainsKey($entry)) "缺少关键条目 $entry"}
    $evidence=@(foreach($item in $Items){
        $path=$item.Path
        if($path -notin $must -and !$path.StartsWith('FahaOS\',[StringComparison]::OrdinalIgnoreCase) -and !$path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){continue}
        if($SingleIndex -and $path -eq 'sources\install.wim'){
            $scratch=Resolve-PersonalPath (Join-Path $repo ('tmp\PersonalMedia\Readback-'+[guid]::NewGuid().ToString('N')))
            New-FahaDirectory $scratch
            $wim=Join-Path $scratch 'install.wim'
            try{
                & $seven e -tUdf -bso0 -bsp0 -aos "-o$scratch" -- $Disc $path
                Assert-Personal ($LASTEXITCODE -eq 0) '无法回读 ISO 内安装映像。'
                Confirm-PersonalFile $wim ''
                $value=(Get-FileHash -LiteralPath $wim).Hash
                Assert-Personal ($value -ceq $item.SHA256) 'ISO 回读值与准备清单不匹配 install.wim'
                $images=@(Get-FahaImages $wim 'Professional')
                Assert-Personal ($images.Count -eq 1 -and $images[0].Index -eq 1 -and $images[0].Edition -ceq 'Professional' -and
                    $images[0].Build -ceq '26300.9457' -and $images[0].Language -ceq 'zh-CN') 'ISO 不是目标专业版单索引。'
                [pscustomobject]@{Path=$path;SHA256=$value;Method='Extracted ISO member + WIMGAPI';Indexes=$images}
            }finally{
                if(Test-Path -LiteralPath $wim -PathType Leaf){Remove-Item -LiteralPath $wim -Force}
                [IO.Directory]::Delete($scratch,$false)
            }
            continue
        }
        $value=[FahaMedia.Imaging]::ArchiveHash($seven,$Disc,$path)
        Assert-Personal ($value -ceq $item.SHA256) "ISO 回读值与准备清单不匹配 $path"
        [pscustomobject]@{Path=$path;SHA256=$value;Method='SHA256 archive stream'}
    })
    [pscustomobject]@{Listed=$seen.Count;Checks=$evidence}
}
