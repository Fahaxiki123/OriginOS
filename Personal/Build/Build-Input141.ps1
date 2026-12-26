#requires -Version 7.2
# Build from the independently verified 1.4.0 standalone media.
# Default builds a new release. Supply -RunId NAME for another isolated run.
# To split work across processes, use Prepare, Pack, Publish, Check in order.
[CmdletBinding()]
param(
    [ValidateSet('All','Prepare','Pack','Publish','Check')][string]$Phase='All',
    [ValidatePattern('^[A-Za-z0-9]{1,16}$')][string]$RunId,
    [string]$SevenZip='E:\7-Zip\7z.exe',[string]$Adk
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Shared.ps1') -SevenZip $SevenZip -AdkPath $Adk
Confirm-PersonalFile (Join-Path $PSScriptRoot 'Verify-Disc.ps1') '918D17C0F5A485A28305C41817C37BE67CA3D3A194D902A188C5D2C30F65234D'
. (Join-Path $PSScriptRoot 'Verify-Disc.ps1')
Confirm-PersonalFile (Join-Path $repo 'Media\UsbTools.ps1') 'E89BE1F80EA6FABA3BE93BE8BF6C9FFAECC7CE2674E351FBBFEAF0D1E15EA0FE'
. (Join-Path $repo 'Media\UsbTools.ps1')
$suffix=if($RunId){"-$RunId"}else{''}
$source=Resolve-PersonalPath (Join-Path $repo 'tmp\standalone140\Build')
$priorDisc=Resolve-PersonalPath (Join-Path $repo 'output\ISO\1.4.0-日常自用版')
$priorUsb=Resolve-PersonalPath (Join-Path $repo 'output\介质工坊\1.4.0-日常自用版')
$work=Resolve-PersonalPath (Join-Path $repo "tmp\standalone141$suffix")
$drop=Resolve-PersonalPath (Join-Path $repo "output\ISO\1.4.1-日常自用版$suffix")
$usbDrop=Resolve-PersonalPath (Join-Path $repo "output\介质工坊\1.4.1-日常自用版$suffix")
$srcTree=Join-Path $source 'Tree'
$srcFat=Join-Path $priorUsb 'FAT32'
$job=Join-Path $work 'Build'
$tree=Join-Path $job 'Tree'
$fatTree=Join-Path $usbDrop 'FAT32'
$standaloneName='FahaOS-1.4.1-Pro-Personal-Standalone.iso'
$iso=Join-Path $job $standaloneName
$target=Join-Path $drop $standaloneName
$payloadSource=Join-Path $repo 'Personal\Daily141\Payload'
$personalRoot=$prefix+'Program Files\FahaOS\Personal\'
$desktopRoot=$prefix+'Users\Public\Desktop\常用软件安装包\'
$priorHash='F2AA5E4972729EDA1410CA043A57C21DD64AFBF2E94D53D390C27ECF13FEC5FA'
$forbiddenHash='31BD92022CE5294DE8E1773A2F0C2D24E5DFE23C6272DC4C2DB540D360A674B6'
$wimDigest='86D849FCD0011560A7A76A37535B466A0349FC2BEFE6003C5A2802B119D7DCF2'
$catalogPath=Join-Path $priorDisc 'desktop-packages.json'
$catalogHash='FECE835896D8FE2CE6E89DA050308D7C21798DAA84D76C0B11CE0B1DFCEE835E'
function Read-StandaloneJson([string]$File){
    return Get-Content -LiteralPath $File -Encoding utf8 -Raw|ConvertFrom-Json
}
Confirm-PersonalFile (Join-Path $source 'tree.json') '2D1F4A13AAF1ADE60BA4AD676A32AD3482C858A1ED27A5E0C7C5FAEFEC391560'
Confirm-PersonalFile (Join-Path $source 'stage.json') 'A5D9E73A8E5F0303ACF1D84C9B124F9A68674D55B10ABAC2CBAC333328821FD3'
Confirm-PersonalFile (Join-Path $priorDisc 'build.json') 'C661AA9173A136F96BF7370E5E29C23F6E94894F327A53409BA875F516A8E700'
Confirm-PersonalFile (Join-Path $priorUsb 'FAT32.json') '600811DACEF6E60226D1FE8063D5E99BB4A875C4FA2809C7BD957AB1DFB7AC82'
Confirm-PersonalFile $catalogPath $catalogHash
$origin=Read-StandaloneJson (Join-Path $priorDisc 'build.json')
$seed=Read-StandaloneJson (Join-Path $source 'stage.json')
$catalog=Read-StandaloneJson $catalogPath
$split=Read-StandaloneJson (Join-Path $priorUsb 'FAT32.json')
$sourceFiles=@(Read-StandaloneJson (Join-Path $source 'tree.json'))
$sourceMap=ConvertTo-PersonalMap $sourceFiles
$fatMap=ConvertTo-PersonalMap $split.Items
Assert-Personal ($sourceMap.Count -eq 1098 -and $fatMap.Count -eq 1099 -and $catalog.Files.Count -eq 15 -and $seed.Portable.Count -eq 0 -and !$origin.ControlCenterIncluded) 'Unexpected input lists'
Assert-Personal ($origin.OutputSHA256 -ceq $priorHash -and $split.ISO -ceq $priorHash -and $seed.InstallSHA256 -ceq $wimDigest -and $sourceMap['sources\install.wim'].SHA256 -ceq $wimDigest) 'Wrong source media'
Compare-PersonalFiles @($sourceFiles|Where-Object Path -ne 'sources\install.wim') @($split.Items|Where-Object Path -notin 'sources\install.swm','sources\install2.swm') 'ISO vs FAT32 source'
$replace=@('Apply-Desktop.cmd','Desktop.ps1','Faha.json','Personal.id','Readme.md','Setup.ps1',
    'WidgetFix\Policy.ps1','WidgetFix\PolicyCore.ps1','WidgetFix\Probe.ps1','WidgetFix\README.md')
$add=@('Input.ps1')
Assert-Personal (!$sourceMap.ContainsKey($personalRoot+'Input.ps1') -and !$fatMap.ContainsKey($personalRoot+'Input.ps1')) 'Input helper must be new'
$keys=@($replace | ForEach-Object {$personalRoot+$_})
$retained=@($sourceFiles|Where-Object Path -cnotin $keys)
$fatRetained=@($split.Items|Where-Object Path -cnotin $keys)
Assert-Personal ($retained.Count -eq (1098-$keys.Count) -and $fatRetained.Count -eq (1099-$keys.Count)) 'Incorrect retained count'
foreach($file in $catalog.Files){
    $key=$desktopRoot+$file.Name
    Assert-Personal ($sourceMap[$key].SHA256 -ceq $file.SHA256 -and $file.Length -eq $sourceMap[$key].Length -and $file.Name -match '\.(exe|msi)$') "Incorrect installer $key"
}
function Copy-StandaloneEntry([string]$From,[string]$To,$Item){
    Assert-PersonalRelative $Item.Path
    $dst=Join-Path $To $Item.Path
    $src=Join-Path $From $Item.Path
    $member=Get-Item -LiteralPath $src -Force
    Assert-Personal (!$member.PSIsContainer -and $member.Length -eq $Item.Length -and
        !$member.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -and
        $dst.StartsWith($To+'\',[StringComparison]::Ordinal)) "Invalid path $src"
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dst))
    [IO.File]::Copy($src,$dst,$false)
    Confirm-PersonalFile $dst $Item.SHA256
}
function Copy-StandaloneTree([string]$SourceDir,[string]$Destination,[object[]]$List){
    $srcPath=Resolve-PersonalPath $SourceDir
    $targetPath=Resolve-PersonalPath $Destination
    $all=@(Get-ChildItem -LiteralPath $srcPath -Recurse -Force)
    Assert-Personal (!@($all|Where-Object {$_.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)}).Count) 'Unexpected source reparse point'
    New-PersonalFolder $targetPath
    Copy-StandaloneEntry $srcPath $targetPath $List[0]
    Write-Host "PASS sample $($List[0].Path)"
    for($i=1;$i -lt $List.Count;$i++){Copy-StandaloneEntry $srcPath $targetPath $List[$i]}
    Write-Host "PASS $($List.Count) retained files copied and verified at $targetPath"
}
if($Phase -in 'All','Prepare'){
    foreach($path in $work,$drop,$usbDrop){Assert-Personal (!(Test-Path -LiteralPath $path)) "Target already exists $path (use a new -RunId)"}
    Assert-Personal ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($work)).AvailableFreeSpace -gt 52GB) 'Insufficient workspace'
    New-PersonalFolder $work
    New-PersonalFolder $job
    New-PersonalFolder $usbDrop
    Copy-StandaloneTree $srcTree $tree $retained
    Copy-StandaloneTree $srcFat $fatTree $fatRetained
    Test-FahaSegments (Join-Path $fatTree 'sources')
    Write-PersonalJson (Join-Path $work 'prepared.json') ([ordered]@{Source=$priorHash;Retained=$retained.Count;FatRetained=$fatRetained.Count})
    if($Phase -eq 'Prepare'){return}
}
$pre=Read-StandaloneJson (Join-Path $work 'prepared.json')
Assert-Personal ($pre.Source -ceq $priorHash -and $pre.Retained -eq $retained.Count -and $pre.FatRetained -eq $fatRetained.Count) 'Incomplete staging'
$patches=@(Get-PersonalInventory $payloadSource)
Assert-Personal ($null -eq (Compare-Object ($replace+$add) @($patches.Path) -CaseSensitive)) 'Unexpected list of personal changes'
Assert-Personal ([IO.File]::ReadAllText((Join-Path $payloadSource 'Personal.id')) -ceq 'FahaOS.Personal.1.4.1') 'Invalid personalized build ID'
$updated=@(foreach($patch in $patches){
    if($patch.Path.EndsWith('.ps1')){
        $err=$null
        [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $payloadSource $patch.Path),[ref]$null,[ref]$err)
        if($err.Count){throw $err}
    }
    [pscustomobject]@{Path=$personalRoot+$patch.Path;Length=$patch.Length;SHA256=$patch.SHA256}
})
$expected=@(($retained+$updated)|Sort-Object Path)
$expectedSplit=@(($fatRetained+$updated)|Sort-Object Path)
Assert-Personal ($expected.Count -eq 1099 -and $expectedSplit.Count -eq 1100) 'Wrong output file counts'
function Assert-NoControlCenter([object[]]$Entries){
    $map=ConvertTo-PersonalMap $Entries
    foreach($entry in $Entries){
        Assert-Personal (!$entry.Path.StartsWith('FahaOS\',[StringComparison]::OrdinalIgnoreCase) -and
            $entry.Path -notmatch '(^|\\)FahaOS\.(exe|lnk)$' -and $entry.SHA256 -cne $forbiddenHash) "Control center found $($entry.Path)"
        if($entry.Path.StartsWith('sources\$OEM$\',[StringComparison]::OrdinalIgnoreCase)){
            Assert-Personal ($entry.Path.StartsWith($personalRoot,[StringComparison]::Ordinal) -or
                $entry.Path.StartsWith($desktopRoot,[StringComparison]::Ordinal)) "Unexpected OEM file $($entry.Path)"
        }
    }
    Assert-Personal (@($map.Keys|Where-Object {$_.StartsWith($personalRoot,[StringComparison]::Ordinal)}).Count -eq 17 -and
        @($map.Keys|Where-Object {$_.StartsWith($desktopRoot,[StringComparison]::Ordinal)}).Count -eq 15) 'Incorrect private payload'
}
Assert-NoControlCenter $expected
Assert-NoControlCenter $expectedSplit
function Add-StandaloneUpdates([string]$Folder){
    foreach($patch in $patches){Copy-StandaloneEntry $payloadSource (Join-Path $Folder $personalRoot.TrimEnd('\')) $patch}
}
function New-StandaloneDisc {
    $tools=Resolve-FahaAdk $personalAdk
    $ordered=@('boot\bcd','boot\boot.sdi','boot\bootfix.bin','boot\bootsect.exe','boot\etfsboot.com','boot\memtest.exe','bootmgr','bootmgr.efi',
        'efi\boot\bootx64.efi','efi\microsoft\boot\bcd','efi\microsoft\boot\efisys.bin','sources\boot.wim')
    [string[]]$lines=$ordered|Where-Object {Test-Path -LiteralPath (Join-Path $tree $_) -PathType Leaf}
    $order=Join-Path $job 'order.txt'
    foreach($path in $iso,$order){Assert-Personal (!(Test-Path -LiteralPath $path)) "Already exists $path"}
    [IO.File]::WriteAllLines($order,$lines,[Text.Encoding]::ASCII)
    $params=@('-m','-o','-h','-u2','-udfver102','-lFAHAOS_26H2','-yo..\order.txt',
        '-bootdata:2#p0,e,bboot\etfsboot.com#pEF,e,befi\microsoft\boot\efisys.bin','.',('..\'+$standaloneName))
    Push-Location -LiteralPath $tree
    try{
        & $tools.Oscdimg @params *> (Join-Path $work 'oscdimg.log')
        Assert-Personal ($LASTEXITCODE -eq 0) "Oscdimg returned $LASTEXITCODE"
    }finally{Pop-Location}
    [FahaMedia.Imaging]::CheckBoot($iso,(Join-Path $tree 'boot\etfsboot.com'),(Join-Path $tree 'efi\microsoft\boot\efisys.bin'))
    & $seven t -tUdf -bsp0 -bso0 -- $iso
    Assert-Personal ($LASTEXITCODE -eq 0) 'UDF full test failed'
    Write-Host 'PASS El Torito BIOS + UEFI and UDF'
}
$payload=@(foreach($entry in $expected){
    if($entry.Path.StartsWith($prefix,[StringComparison]::Ordinal)){
        [pscustomobject]@{Path=$entry.Path.Substring($prefix.Length);Length=$entry.Length;SHA256=$entry.SHA256}
    }
})
$personalFiles=@(foreach($entry in $expected){
    if($entry.Path.StartsWith($personalRoot,[StringComparison]::Ordinal)){
        [pscustomobject]@{Path=$entry.Path.Substring($personalRoot.Length);Length=$entry.Length;SHA256=$entry.SHA256}
    }
})
$treeFile=Join-Path $job 'tree.json'
$verifiedFile=Join-Path $job 'verified.json'
$reportFile=Join-Path $job 'build.json'
if($Phase -in 'All','Pack'){
    Add-StandaloneUpdates $tree
    Add-StandaloneUpdates $fatTree
    Compare-PersonalFiles $expected @(Get-PersonalInventory $tree) 'Standalone staging'
    $answer=Get-PersonalAnswer (Join-Path $tree 'autounattend.xml')
    Assert-Personal ($answer.SHA256 -ceq $seed.Answer.SHA256) 'Answer changed'
    $indexes=@(Get-FahaImages (Join-Path $tree 'sources\install.wim') 'Professional')
    Assert-Personal ($indexes.Count -eq 1 -and $indexes[0].Index -eq 1 -and $indexes[0].Edition -ceq 'Professional' -and $indexes[0].Build -ceq '26300.9457') 'Edition changed'
    Write-PersonalJson $treeFile $expected
    $treeHash=(Get-FileHash -LiteralPath $treeFile).Hash
    Write-PersonalJson (Join-Path $job 'personal-files.json') $personalFiles
    [IO.File]::Copy($catalogPath,(Join-Path $job 'desktop-packages.json'),$false)
    $seed.Schema='FahaOS.PersonalStandalone.1.4.1'
    $seed.Prepared=(Get-Date).ToString('o')
    $seed.CenterSHA256=$null
    $seed.Portable=@()
    $seed.Payload=$payload
    $seed.TreeSHA256=$treeHash
    $seed.Files=$expected.Count
    Write-PersonalJson (Join-Path $job 'stage.json') $seed
    Write-Host "PASS source WIM + inventory $($expected.Count) files, 17 personal and 15 installer files"
    New-StandaloneDisc
    $verified=Test-PersonalDisc $iso $expected -SingleIndex
    Assert-Personal ($verified.Listed -eq $expected.Count -and $verified.Checks.Count -eq 43) 'Incomplete UDF evidence'
    foreach($entry in $payload){
        $hit=@($verified.Checks|Where-Object Path -ceq ($prefix+$entry.Path))
        Assert-Personal ($hit.Count -eq 1 -and $hit[0].SHA256 -ceq $entry.SHA256) "Missing OEM readback $($entry.Path)"
    }
    Write-PersonalJson $verifiedFile $verified
    $readbackHash=(Get-FileHash -LiteralPath $verifiedFile).Hash
    $discHash=(Get-FileHash -LiteralPath $iso).Hash
    $discBytes=(Get-Item -LiteralPath $iso).Length
    $report=$origin
    $report.Created=(Get-Date).ToString('o')
    $report.Output=$standaloneName
    $report.OutputSHA256=$discHash
    $report.Bytes=$discBytes
    $report.TreeSHA256=$treeHash
    $report.CenterSHA256=$null
    $report.Personal.Payload=$payload
    $report.Personal.ReadbackSHA256=$readbackHash
    $report.DesktopBundle.SourceISO=$priorHash
    $report.Checks=@('BIOS + UEFI boot catalog and boot images verified','UDF full test and file list verified','All 32 OEM files read back and checked','No control center program or shortcut','Windows 11 Pro 26300.9457 single-index WIM preserved')
    $report.Personal.Version='1.4.1'
    $report.ControlCenterIncluded=$false
    Write-PersonalJson $reportFile $report
    Write-PersonalJson (Join-Path $work 'ready.json') ([ordered]@{ISO=$iso;SHA256=$discHash;Bytes=$discBytes;TreeSHA256=$treeHash;ManifestSHA256=$catalogHash;PersonalFiles=17;DesktopFiles=15;Readback=$verified.Checks.Count;ControlCenterIncluded=$false})
    Write-Host "PASS $iso $discHash $discBytes"
    if($Phase -eq 'Pack'){return}
}
function Confirm-StandaloneWim([string]$File,[string]$Log){
    if(!(Test-Path -LiteralPath $Log)){
        & $seven t -tWim -bsp0 -- $File *> $Log
        Assert-Personal ($LASTEXITCODE -eq 0) "WIM integrity check failed. See $Log"
    }
    $text=Get-Content -Raw -LiteralPath $Log -Encoding utf8
    Assert-Personal ($text.Contains('Everything is Ok') -and $text -match 'Files:\s+153681\b') "Missing or incomplete WIM test evidence $Log"
}
$ref=Read-StandaloneJson (Join-Path $work 'ready.json')
$meta=Read-StandaloneJson $reportFile
Assert-Personal ($meta.OutputSHA256 -ceq $ref.SHA256 -and $meta.Output -ceq $standaloneName -and $meta.Personal.Payload.Count -eq 32 -and
    $meta.TreeSHA256 -ceq $ref.TreeSHA256 -and !$meta.ControlCenterIncluded -and $meta.InstallSHA256 -ceq $wimDigest -and $meta.CenterSHA256 -eq $null) 'Release metadata mismatch'
Confirm-PersonalFile $treeFile $meta.TreeSHA256
Confirm-PersonalFile $verifiedFile $meta.Personal.ReadbackSHA256
Compare-PersonalFiles $expected @(Read-StandaloneJson $treeFile) 'Standalone manifest'
Compare-PersonalFiles $personalFiles @(Read-StandaloneJson (Join-Path $job 'personal-files.json')) 'Personal manifest'
Confirm-PersonalFile (Join-Path $job 'desktop-packages.json') $catalogHash
$wimLog=Join-Path $work 'check-wim.log'
$swmLog=Join-Path $work 'check-swm.log'
$entries=@('build.json','stage.json','tree.json','verified.json','desktop-packages.json','personal-files.json')
if($Phase -in 'All','Publish'){
    Confirm-PersonalFile (Join-Path $tree 'sources\install.wim') $wimDigest
    foreach($part in 'sources\install.swm','sources\install2.swm'){Confirm-PersonalFile (Join-Path $fatTree $part) $fatMap[$part].SHA256}
    Confirm-StandaloneWim (Join-Path $tree 'sources\install.wim') $wimLog
    Confirm-StandaloneWim (Join-Path $fatTree 'sources\install.swm') $swmLog
    New-PersonalFolder $drop
    [IO.File]::Copy($iso,$target,$false)
    Confirm-PersonalFile $target $ref.SHA256
    foreach($name in $entries){
        $src=Join-Path $job $name
        $dst=Join-Path $drop $name
        [IO.File]::Copy($src,$dst,$false)
        Confirm-PersonalFile $dst (Get-FileHash -LiteralPath $src).Hash
    }
    [IO.File]::Copy($wimLog,(Join-Path $drop 'check-wim.log'),$false)
    $lines=@("$($ref.SHA256)  $standaloneName")
    foreach($name in $entries+@('check-wim.log')){
        $lines+=((Get-FileHash -LiteralPath (Join-Path $drop $name)).Hash+'  '+$name)
    }
    [IO.File]::WriteAllLines("$target.sha256",[string[]]@($lines[0]),[Text.Encoding]::ASCII)
    [IO.File]::WriteAllLines((Join-Path $drop 'SHA256.txt'),[string[]]$lines,[Text.UTF8Encoding]::new($false))
    Write-Host "PASS published $target $($ref.SHA256)"
    $parts=@(Get-PersonalInventory $fatTree)
    Assert-Personal (!@($parts|Where-Object Length -ge 4GB).Count) 'File too large for FAT32'
    Compare-PersonalFiles $expectedSplit $parts 'Standalone FAT32'
    Assert-NoControlCenter $parts
    Test-FahaSegments (Join-Path $fatTree 'sources')
    $manifest=[ordered]@{Schema='FahaOS.Fat32.1';Variant='Standalone.1.4.1';Audience='Personal';SourceSHA256=$origin.SourceSHA256
        ISO=$ref.SHA256;Split=$true;ControlCenterIncluded=$false;Items=$parts}
    Write-PersonalJson "$fatTree.json" $manifest
    [IO.File]::Copy($swmLog,(Join-Path $usbDrop 'check-wim.log'),$false)
    Write-Host "PASS FAT32 $($parts.Count) files / $((Get-FileHash -LiteralPath "$fatTree.json").Hash)"
    if($Phase -eq 'Publish'){return}
}
$actualIso=Read-StandaloneJson (Join-Path $drop 'build.json')
$actualFat=Read-StandaloneJson "$fatTree.json"
Assert-Personal ($actualIso.OutputSHA256 -ceq $ref.SHA256 -and $actualFat.ISO -ceq $ref.SHA256 -and
    $actualIso.Output -ceq $standaloneName -and !$actualIso.ControlCenterIncluded -and !$actualFat.ControlCenterIncluded -and
    $actualFat.Variant -ceq 'Standalone.1.4.1' -and $actualFat.Split -and $actualFat.Audience -ceq 'Personal') 'Published identities mismatch'
Confirm-PersonalFile $target $ref.SHA256
foreach($name in $entries){
    Confirm-PersonalFile (Join-Path $drop $name) (Get-FileHash -LiteralPath (Join-Path $job $name)).Hash
}
Confirm-StandaloneWim (Join-Path $tree 'sources\install.wim') (Join-Path $drop 'check-wim.log')
Confirm-StandaloneWim (Join-Path $fatTree 'sources\install.swm') (Join-Path $usbDrop 'check-wim.log')
Compare-PersonalFiles $expectedSplit $actualFat.Items 'FAT32 release'
Assert-NoControlCenter $actualFat.Items
Test-FahaSegments (Join-Path $fatTree 'sources')
[FahaMedia.Imaging]::CheckBoot($target,(Join-Path $tree 'boot\etfsboot.com'),(Join-Path $tree 'efi\microsoft\boot\efisys.bin'))
$memberNames=@(& $seven l -tUdf -slt -ba -sccUTF-8 -- $target|Where-Object { $_ -like 'Path = *' }|ForEach-Object {$_.Substring(7)})
Assert-Personal ($LASTEXITCODE -eq 0 -and !@($memberNames|Where-Object {$_ -match '(^|\\)FahaOS\.(exe|lnk)$|^FahaOS(\\|$)'}).Count) 'Old control center or shortcut on published media'

$published=@(foreach($entry in $payload){
    $relative=$prefix+$entry.Path
    $sha=[FahaMedia.Imaging]::ArchiveHash($seven,$target,$relative)
    Assert-Personal ($sha -ceq $entry.SHA256) "Published UDF payload mismatch $relative"
    Confirm-PersonalFile (Join-Path $fatTree $relative) $sha
    [pscustomobject]@{Path=$entry.Path;Length=$entry.Length;SHA256=$sha}
})
Assert-Personal ($published.Count -eq 32) 'Expected 32 OEM files'
$writer=Join-Path $PSScriptRoot 'Write-Input141Usb.ps1'
Assert-Personal (Test-Path -LiteralPath $writer -PathType Leaf) 'Missing standalone USB checker'
& $writer -Folder $fatTree
$checks=[ordered]@{
    Origin=$priorHash;SHA256=$ref.SHA256;Bytes=$ref.Bytes;WIM=$wimDigest;WindowsIndex=1;ControlCenterIncluded=$false
    ISOFiles=$expected.Count;FAT32Files=$expectedSplit.Count;FAT32SHA256=(Get-FileHash -LiteralPath "$fatTree.json").Hash
    Removed=@();Added=@($updated|Where-Object Path -eq ($personalRoot+'Input.ps1'));Updated=@($updated|Where-Object Path -ne ($personalRoot+'Input.ps1'));PreservedISOFiles=$retained.Count;PreservedFAT32Files=$fatRetained.Count;Boot='BIOS + UEFI'
    WIMTestedFiles=153681;SWMTestedFiles=153681;VerifiedOEM=$published;DesktopManifestSHA256=$catalogHash
}
$evidence=Join-Path $drop 'Standalone-Verification.json'
if(!(Test-Path -LiteralPath $evidence)){Write-PersonalJson $evidence $checks}
Write-Output "PASS final standalone ISO and FAT32, verified $($published.Count) OEM files, no control center or shortcut."
