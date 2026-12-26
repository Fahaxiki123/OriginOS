#requires -Version 7.0
param([string]$BaseJob,[string]$SevenZip,[Alias('Adk')][string]$AdkPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:repo=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$script:workshop=Join-Path $repo 'output\介质工坊'
$script:baseHash='EBA7058FD2A78067007788A4FC55615B16C52C3E13CD634DF20B3E85BF82957E'
$script:baseTree='B5BEC74BEBEABBF99950CDC81EBA8B821AA9374C5EBB14BAD0FCF83BA7306159'
$script:wimHash='5C1FB843DD20BAADB19906CAC18998C05EC3B76B623763745224E30699A88C45'
$script:prefix='sources\$OEM$\$1\'
$script:productName='FahaOS-1.3.5-26H2-Pro-Personal-x64.iso'
$script:portableFiles=@('FahaOS.exe','使用说明.md','Licenses\LICENSE.TXT','Licenses\THIRD-PARTY-NOTICES.TXT','Probe\Scan.ps1','Probe\Hardware.psm1',
  'Settings\Profiles\Default.json','Settings\Profiles\Gaming.json','Settings\Profiles\Laptop.json','Settings\Profiles\Developer.json')
function Assert-Personal([bool]$Ok,[string]$Msg){if(!$Ok){throw $Msg}}
function Confirm-PersonalFile([string]$Path,[string]$Hash){
    $item=Get-Item -LiteralPath $Path -Force
    if($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw "路径不是普通文件 $Path"}
    if($Hash -and (Get-FileHash -LiteralPath $Path).Hash -cne $Hash){throw "文件 SHA256 不匹配 $Path"}
}
$module=Join-Path $repo 'Media\FahaMedia.psm1'
Confirm-PersonalFile $module 'E0D7C498ECCE322FA216916A60954200EC005779C57F278541521D75EC581871'
Confirm-PersonalFile (Join-Path $repo 'Media\WindowsMedia.cs') '9C5B3C06C9A4802F45B3A36074DE0E42EB1F1221C5B2D44B354BAC38A9B14535'
Import-Module $module -Force
function Resolve-PersonalPath([string]$Path,[switch]$File){
    if([string]::IsNullOrWhiteSpace($Path)){throw '缺少输入路径。'}
    $absolute=[IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Path,(Get-Location).Path))
    if($File){
        $null=Resolve-FahaDirectory ([IO.Path]::GetDirectoryName($absolute))
        Confirm-PersonalFile $absolute ''
    }else{
        $null=Resolve-FahaDirectory $absolute
    }
    return $absolute
}
if(!$SevenZip){$SevenZip=Join-Path (Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\7-Zip' -Name Path) '7z.exe'}
$script:seven=Resolve-PersonalPath $SevenZip -File
Confirm-PersonalFile $seven 'DC0493429FE28136FCB177A0E77C9875CBB3B0BFF5F2F8EEBA4DF302E98CEF76'
if(!$AdkPath){$AdkPath=Join-Path $workshop 'ADK'}
$script:personalAdk=Resolve-PersonalPath $AdkPath
if(!$BaseJob){
    # 只按固定 build.json 摘要选择已核验的精简树，不依赖目录日期或列表顺序。
    $candidates=@(foreach($jobDirectory in Get-ChildItem -LiteralPath $workshop -Directory -Filter '26H2-Personal-Slim-*'){
        if($jobDirectory.Attributes -band [IO.FileAttributes]::ReparsePoint){continue}
        $file=Join-Path $jobDirectory.FullName 'build.json'
        if((Test-Path -LiteralPath $file -PathType Leaf) -and
           !((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -and
           (Get-FileHash -LiteralPath $file).Hash -ceq $baseHash){$jobDirectory.FullName}
    })
    if($candidates.Count -ne 1){throw '未找到唯一的已核验精简树，请通过 -BaseJob 指定原作业路径。'}
    $BaseJob=$candidates[0]
}
$script:prior=Resolve-PersonalPath $BaseJob
function New-PersonalFolder([string]$Path){
    if(Test-Path -LiteralPath $Path){
        if(!(Test-Path -LiteralPath $Path -PathType Container) -or @(Get-ChildItem -LiteralPath $Path -Force).Count){throw "目录非空，停止以免覆盖 $Path"}
    }else{New-FahaDirectory $Path}
}
function Assert-PersonalRelative([string]$Name){
    if(!$Name -or $Name.Length -gt 222 -or $Name -match '[:/"<>|?*\x00-\x1F]' -or $Name -match '(^|\\)(?:\.{1,2}|CON|NUL|PRN|AUX|COM[0-9]|LPT[0-9])(?:\\|\.|$)' -or
        $Name.StartsWith('\') -or $Name.EndsWith('\') -or $Name.Contains('\\') -or $Name -match '[. ](\\|$)'){
        throw "路径不适用于独立的 OEM 副本 $Name"
    }
}
function Get-PersonalInventory([string]$Directory){
    $null=Resolve-PersonalPath $Directory
    if(!(Test-Path -LiteralPath $Directory -PathType Container)){throw "目录不存在 $Directory"}
    $all=@(Get-ChildItem -LiteralPath $Directory -Force -Recurse)
    if(@($all|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint}).Count){throw "发现重定向目录或文件 $Directory"}
    foreach($entry in ($all|Where-Object {!$_.PSIsContainer}|Sort-Object FullName)){
        $relative=[IO.Path]::GetRelativePath($Directory,$entry.FullName)
        Assert-PersonalRelative $relative
        [pscustomobject]@{Path=$relative;Length=[long]$entry.Length;SHA256=(Get-FileHash -LiteralPath $entry.FullName).Hash}
    }
}
function ConvertTo-PersonalMap([object[]]$Index){
    $map=@{}
    foreach($r in $Index){
        Assert-PersonalRelative $r.Path
        if($map.ContainsKey($r.Path) -or $r.SHA256 -cnotmatch '^[A-F0-9]{64}$' -or $r.Length -lt 0){throw "错误或重复记录 $($r.Path)"}
        $map[$r.Path]=$r
    }
    return $map
}
function Compare-PersonalFiles([object[]]$Expected,[object[]]$Actual,[string]$Why){
    $index=ConvertTo-PersonalMap $Expected
    $seen=ConvertTo-PersonalMap $Actual
    Assert-Personal ($index.Count -eq $seen.Count) "$Why 文件数不符"
    foreach($k in $index.Keys){
        Assert-Personal ($seen.ContainsKey($k) -and $seen[$k].Path -ceq $k -and $seen[$k].Length -eq $index[$k].Length -and $seen[$k].SHA256 -ceq $index[$k].SHA256) "$Why 文件缺失或校验不符 $k"
    }
}
function Read-PersonalBase {
    $doc=Join-Path $prior 'build.json'
    $manifest=Join-Path $prior 'tree.json'
    Confirm-PersonalFile $doc $baseHash
    Confirm-PersonalFile $manifest $baseTree
    $meta=Get-Content -LiteralPath $doc -Raw -Encoding utf8|ConvertFrom-Json
    $members=Get-Content -LiteralPath $manifest -Raw -Encoding utf8|ConvertFrom-Json
    $map=ConvertTo-PersonalMap $members
    Assert-Personal ($meta.TreeSHA256 -eq $baseTree -and $meta.InstallSHA256 -ceq $wimHash -and $map['sources\install.wim'].SHA256 -ceq $wimHash -and
        $meta.Mode -ceq 'Slim' -and $meta.Audience -ceq 'Personal' -and $meta.TargetEdition -ceq 'Professional' -and $meta.TargetIndex -eq 4 -and
        $meta.Indexes.Count -eq 6 -and @($meta.AppChanges|Where-Object Package).Count -eq 10) '旧定稿记录与实测精简版不同。'
    [pscustomobject]@{Info=$meta;Tree=(Resolve-PersonalPath (Join-Path $prior 'Tree'));Items=$members;Map=$map}
}
function Confirm-PersonalWim([string]$Tree,$Base,[switch]$SingleIndex){
    $wim=Join-Path $Tree 'sources\install.wim'
    $versions=@(Get-FahaImages $wim 'Professional')
    if($SingleIndex){
        Assert-Personal ($versions.Count -eq 1 -and $versions[0].Index -eq 1 -and $versions[0].Edition -ceq 'Professional' -and
            $versions[0].Name -ceq $Base.Info.Indexes[3].Name -and $versions[0].Language -ceq 'zh-CN' -and
            $versions[0].Build -ceq $Base.Info.Indexes[3].Build) '单索引专业版 WIM 的版本、语言、架构或索引不符。'
        return $versions
    }
    Assert-Personal ($versions.Count -eq 6 -and $versions[3].Edition -ceq 'Professional' -and !(Compare-Object $Base.Info.Indexes $versions -Property Index,Edition,Name,Language,Build -CaseSensitive)) 'WIM 的版本、语言、架构或索引与已验证的 6 个版本不一致。'
    return $versions
}
function Get-PersonalAnswer([string]$Path){
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing='Prohibit'
    $settings.XmlResolver=$null
    $settings.MaxCharactersInDocument=1048576
    $reader=[Xml.XmlReader]::Create($Path,$settings)
    try{
        $doc=[Xml.XmlDocument]::new()
        $doc.XmlResolver=$null
        $doc.Load($reader)
    }finally{$reader.Dispose()}
    Assert-Personal ($doc.DocumentElement.LocalName -ceq 'unattend' -and $doc.DocumentElement.NamespaceURI -ceq 'urn:schemas-microsoft-com:unattend') '应答文件根节点或命名空间不正确。'
    $passes=@($doc.SelectNodes("/*/*[local-name()='settings']")|ForEach-Object {$_.GetAttribute('pass')})
    Assert-Personal (($passes -join ',') -ceq 'windowsPE,specialize,oobeSystem') '应答文件必须依次包含 windowsPE、specialize 与 oobeSystem，且各仅一次。'
    $forbidden=@('DiskConfiguration','Disk','WillWipeDisk','ImageInstall','InstallTo','InstallToAvailablePartition','UserAccounts','LocalAccount','AutoLogon','Password','Credentials','AdministratorPassword','DomainAccounts')
    $bad=@($doc.SelectNodes('//*')|Where-Object {$_.LocalName -in $forbidden})
    if($bad.Count){throw "应答文件中检测到磁盘、账号或密钥相关字段 $($bad[0].LocalName)"}
    $pkNodes=@($doc.SelectNodes("//*[local-name()='ProductKey']"))
    Assert-Personal ($pkNodes.Count -eq 1) '磁盘、账号或密钥配置不符，必须保留唯一的空 ProductKey。'
    $accepted=@($doc.SelectNodes("//*[local-name()='AcceptEula']"))
    Assert-Personal ($accepted.Count -eq 1 -and $accepted[0].InnerText -ceq 'false' -and
        $accepted[0].ParentNode -eq $pkNodes[0].ParentNode) '必须保留手动确认许可，AcceptEula 应为 false。'
    foreach($pk in $pkNodes){
        $inPeSetup=($pk.ParentNode -and $pk.ParentNode.LocalName -ceq 'UserData' -and
                    $pk.ParentNode.ParentNode -and $pk.ParentNode.ParentNode.LocalName -ceq 'component' -and
                    $pk.ParentNode.ParentNode.GetAttribute('name') -ceq 'Microsoft-Windows-Setup' -and
                    $pk.ParentNode.ParentNode.ParentNode -and $pk.ParentNode.ParentNode.ParentNode.GetAttribute('pass') -ceq 'windowsPE')
        $children=@($pk.ChildNodes|Where-Object {$_.NodeType -eq [Xml.XmlNodeType]::Element})
        $textNodes=@($pk.ChildNodes|Where-Object {$_.NodeType -in [Xml.XmlNodeType]::Text,[Xml.XmlNodeType]::CDATA -and $_.Value.Trim()})
        $unexpectedChild=@($children|Where-Object {$_.LocalName -cnotin 'Key','WillShowUI'})
        $nonEmptyKey=@($children|Where-Object {$_.LocalName -ceq 'Key' -and $_.InnerText.Trim() -ne ''})
        if(!$inPeSetup -or $textNodes.Count -gt 0 -or $unexpectedChild.Count -gt 0 -or $nonEmptyKey.Count -gt 0 -or
           $children.Count -ne 2 -or $children[0].LocalName -cne 'Key' -or $children[1].LocalName -cne 'WillShowUI' -or
           $children[1].InnerText -cne 'OnError'){
            throw '应答文件中检测到磁盘、账号或密钥相关字段 ProductKey'
        }
    }
    $encryption=@($doc.SelectNodes("//*[local-name()='PreventDeviceEncryption']"))
    $commands=@($doc.SelectNodes("//*[local-name()='RunSynchronousCommand' or local-name()='SynchronousCommand']"))
    # Pin the reviewed answer including both allowed installation commands. Ignore XML formatting and BOM.
    $approved=Join-Path $repo 'Personal\Setup\Answer.xml'
    $source=[IO.File]::ReadAllText($approved).Replace("`r`n","`n")
    $approvedHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($source)))
    Assert-Personal ($approvedHash -ceq '0B1E83449FE922D85ADEE6CE3E768E8B429026462F5996531E030F1BA10DBDA4') '基准应答文件变动，需复核后更新摘要。'
    $reference=[xml]$source
    Assert-Personal ($commands.Count -eq 2 -and $doc.DocumentElement.OuterXml -ceq $reference.DocumentElement.OuterXml) '应答文件不符合审核模板，检查安装命令与其余设置。'
    return [pscustomobject]@{
        Passes=$passes;EncryptionOptOutRequested=[bool]@($encryption|Where-Object {$_.InnerText.Trim() -in '1','true'}).Count
        EmptyProductKeyGuard=($pkNodes.Count -eq 1)
        CommandCount=$commands.Count;SHA256=(Get-FileHash -LiteralPath $Path).Hash;Bytes=(Get-Item -LiteralPath $Path).Length
    }
}
function ConvertTo-PersonalOem([object[]]$Items,[object[]]$PayloadIndex){
    $reserved=ConvertTo-PersonalMap $Items
    $payloadMap=ConvertTo-PersonalMap $PayloadIndex
    foreach($key in $payloadMap.Keys){
        $path=$prefix+$key
        Assert-PersonalRelative $path
        if($reserved.ContainsKey($path)){throw "OEM 文件冲突 $path"}
        foreach($old in $reserved.Keys){
            if(!$old.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){continue}
            if($old.StartsWith($path+'\',[StringComparison]::OrdinalIgnoreCase) -or $path.StartsWith($old+'\',[StringComparison]::OrdinalIgnoreCase)){throw "OEM 文件与目录冲突 $path"}
        }
        [pscustomobject]@{Path=$path;Length=$payloadMap[$key].Length;SHA256=$payloadMap[$key].SHA256}
    }
}
function Get-PersonalExpected([object]$Base,[object[]]$Portable,[object[]]$PayloadIndex,[object]$AnswerInfo,[object]$CustomWim=$null,[object]$EiCfg=$null){
    $expected=@($Base.Items|Where-Object {
        $_.Path -ne 'autounattend.xml' -and
        $_.Path -ne 'sources\EI.cfg' -and
        (!$CustomWim -or $_.Path -ne 'sources\install.wim') -and
        !$_.Path.StartsWith('FahaOS\',[StringComparison]::OrdinalIgnoreCase) -and
        !$_.Path.StartsWith($prefix+'Program Files\FahaOS\',[StringComparison]::OrdinalIgnoreCase)
    })
    if($CustomWim){$expected+=[pscustomobject]@{Path='sources\install.wim';Length=[long]$CustomWim.Length;SHA256=[string]$CustomWim.SHA256}}
    if($EiCfg){$expected+=[pscustomobject]@{Path='sources\EI.cfg';Length=[long]$EiCfg.Length;SHA256=[string]$EiCfg.SHA256}}
    Assert-Personal ($Portable.Count -eq 10 -and !(Compare-Object $portableFiles $Portable.Path -CaseSensitive)) '通用控制中心须符合 10 项文件白名单。'
    foreach($r in $Portable){
        foreach($dir in 'FahaOS\',($prefix+'Program Files\FahaOS\')){
            $expected+=[pscustomobject]@{Path=$dir+$r.Path;Length=$r.Length;SHA256=$r.SHA256}
        }
    }
    $expected+=[pscustomobject]@{Path='autounattend.xml';Length=$AnswerInfo.Bytes;SHA256=$AnswerInfo.SHA256}
    $expected+=@(ConvertTo-PersonalOem $expected $PayloadIndex)
    return $expected
}
function Read-PersonalStage([string]$Directory,[object]$Base){
    $stageFile=Join-Path $Directory 'stage.json'
    $treeFile=Join-Path $Directory 'tree.json'
    Confirm-PersonalFile $stageFile ''
    $verified=Get-Content -LiteralPath $stageFile -Raw -Encoding utf8|ConvertFrom-Json
    $single=[bool]($verified.PSObject.Properties['SingleIndexPro'] -and $verified.SingleIndexPro)
    Assert-Personal ($single -and $verified.Schema -ceq 'FahaOS.PersonalStage.1.3.5' -and $verified.BaseInstallSHA256 -ceq $wimHash -and $verified.BaseTreeSHA256 -ceq $baseTree) '暂存目录版本或来源不符。'
    Assert-Personal ($verified.EiCfg.Path -ceq 'sources\EI.cfg') '缺少专业版选版文件。'
    Confirm-PersonalFile $treeFile $verified.TreeSHA256
    $files=Get-Content -LiteralPath $treeFile -Raw -Encoding utf8|ConvertFrom-Json
    $tree=Resolve-PersonalPath (Join-Path $Directory 'Tree')
    $answer=Get-PersonalAnswer (Join-Path $tree 'autounattend.xml')
    Assert-Personal ($answer.SHA256 -ceq $verified.Answer.SHA256) '应答文件摘要不符。'
    $customWim=if($single){[pscustomobject]@{Length=[long]$verified.InstallBytes;SHA256=[string]$verified.InstallSHA256}}else{$null}
    $eiCfg=if($verified.PSObject.Properties['EiCfg'] -and $verified.EiCfg){$verified.EiCfg}else{$null}
    $expected=@(Get-PersonalExpected $Base $verified.Portable $verified.Payload $answer $customWim $eiCfg)
    Compare-PersonalFiles $expected $files '阶段清单'
    Compare-PersonalFiles $files @(Get-PersonalInventory $tree) '阶段实际目录'
    $null=Confirm-PersonalWim $tree $Base -SingleIndex:$single
    return [pscustomobject]@{Info=$verified;Items=$files;Tree=$tree}
}
function Write-PersonalJson([string]$Path,[object]$Value){
    $file=[IO.File]::Open($Path,'CreateNew','Write','None')
    try{
        $data=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Value -Depth 10))
        $file.Write($data,0,$data.Length)
        $file.Flush($true)
    }finally{$file.Dispose()}
}
