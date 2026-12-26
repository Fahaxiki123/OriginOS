#requires -Version 7.0
# Exclusive read-only check of this new VM, never the user's running VM.
[CmdletBinding()]
param([switch]$CheckInputOnly)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$vm=Join-Path $root 'tmp\InstallCheck\standalone141'
$tools=Join-Path $root 'Tests\GuestRead\bin\Release\net10.0'
$evidence=Join-Path $root 'output\日常自用版验收-1.4.1\新装'
$manifest=Join-Path $root 'output\ISO\1.4.1-日常自用版\desktop-packages.json'
$stamps=Get-Content -LiteralPath $manifest -Raw -Encoding utf8 | ConvertFrom-Json
$entries=@($stamps.Files)
if($entries.Count -ne 15 -or $stamps.Folder -cne '常用软件安装包' -or ($entries | Measure-Object Length -Sum).Sum -ne 2336867720){throw 'Unexpected published installer inventory'}
$inputHash=(Get-FileHash -LiteralPath $manifest).Hash
if($inputHash -cne 'FECE835896D8FE2CE6E89DA050308D7C21798DAA84D76C0B11CE0B1DFCEE835E'){throw 'Unexpected published manifest digest'}
$seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach($record in $entries){
    if (!$record.Name -or !$seen.Add($record.Name) -or $record.Name -ne [IO.Path]::GetFileName($record.Name) -or
        $record.Name -match '[\\/:]|\.\.' -or $record.Name -notmatch '\.(exe|msi)$' -or $record.SHA256 -notmatch '^[A-Fa-f0-9]{64}$' -or
        $record.Length -lt 1 -or $record.Length -ge 4GB) {throw 'Unexpected manifest entry'}
}
Write-Output ("Published folder: {0} entries, SHA256 {1}" -f $entries.Count,$inputHash)
$payloadPath=Join-Path $root 'tmp\standalone141\Build\personal-files.json'
$payload=Get-Content -LiteralPath $payloadPath -Encoding utf8 -Raw | ConvertFrom-Json
if(@($payload).Count -ne 17){throw 'Unexpected payload count'}
$payloadDigest=(Get-FileHash -LiteralPath $payloadPath).Hash
if($payloadDigest -cne 'F92932B3EEE9F0DC72893607A70D9AB0A59C80474975FB0278E580D60A57E6A6'){throw 'The verified 17-field standalone manifest was changed.'}
foreach($entry in $payload){
    if (!$entry.Path -or $entry.Path -match '^\\|:|\.\.|/' -or $entry.SHA256 -notmatch '^[A-F0-9a-f]{64}$' -or $entry.Length -gt 1MB){throw 'Invalid payload path'}
}
Write-Output "Personal payload manifest SHA256 $payloadDigest"
if($CheckInputOnly){return}
$state=Get-Content -LiteralPath "$vm\active.json" -Raw -Encoding utf8|ConvertFrom-Json
if($state.name -cne 'standalone141' -or $state.bye -ne $true){throw 'First wait for this VM to power off'}
$diskPath="$vm\system.qcow2"
foreach($p in $diskPath,$vm){if([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected path redirection'}}
$diskCheck=Join-Path $root 'tmp\QemuLab\portable\qemu-img.exe'
if((Get-FileHash $diskCheck).Hash -cne 'D248C5850385C93E74EEB6D33B86052733D03F4C73C89513757998DE0CA00F9A'){throw 'Unverified QCOW2 tool'}
& $diskCheck check -f qcow2 $diskPath | Tee-Object -FilePath "$evidence\虚拟盘校验.log"
if($LASTEXITCODE -ne 0){throw 'Virtual disk check failed'}
foreach($lib in 'DiscUtils.Streams','DiscUtils.Core','DiscUtils.Ntfs','GuestRead'){
    $assembly=[Reflection.Assembly]::LoadFrom((Join-Path $tools "$lib.dll"))
}
$vdisk=$null;$part=$null;$fs=$null
$img=[IO.File]::Open($diskPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None)
try {
    $vdisk=[Activator]::CreateInstance($assembly.GetType('Qcow2',$true),[object[]]@($img,$false))
    $layout=$assembly.GetType('Gpt',$true).GetMethod('Windows').Invoke($null,[object[]]@($vdisk,$false))
    $part=[DiscUtils.Streams.SubStream]::new($vdisk,$layout.Item1,$layout.Item2)
    if($vdisk.CanWrite -or $part.CanWrite){throw 'Read-only input required'}
    $fs=[DiscUtils.Ntfs.NtfsFileSystem]::new($part)
    $program='\Program Files\FahaOS'
    $pdir="$program\Personal"
    $absent=@("$program\FahaOS.exe","\FahaOS\FahaOS.exe",'\ProgramData\Microsoft\Windows\Start Menu\Programs\FahaOS.lnk',
        '\Users\fahatest\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\FahaOS.lnk',
        '\Users\Public\Desktop\FahaOS.lnk','\Users\fahatest\Desktop\FahaOS.lnk')
    foreach($p in $absent){if($fs.FileExists($p)){throw "Unexpected entry $p"}}
    if(!$fs.DirectoryExists($program) -or !$fs.DirectoryExists($pdir)){throw 'Personal installation directory not found'}
    $dirs=@($fs.GetDirectories($program)|ForEach-Object {[IO.Path]::GetFileName($_)})
    $files=@($fs.GetFiles($program))
    if($dirs.Count -ne 1 -or $dirs[0] -cne 'Personal' -or $files.Count -gt 0){throw 'Unexpected control files or subdirectories'}
    $rows=@(foreach($entry in $payload){
        $path="$pdir\$($entry.Path)"
        if(!$fs.FileExists($path) -or $fs.GetFileLength($path) -ne $entry.Length -or
           ($fs.GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint)){throw ('Unexpected script size or link '+$entry.Path)}
        $stream=$fs.OpenFile($path,[IO.FileMode]::Open,[IO.FileAccess]::Read)
        try{$digest=(Get-FileHash -Algorithm SHA256 -InputStream $stream).Hash}finally{$stream.Dispose()}
        if($digest -ne $entry.SHA256){throw ('Script mismatch '+$entry.Path)}
        [pscustomobject]@{Path=$entry.Path;Length=$entry.Length;SHA256=$digest;Matched=$true}
    })
    $states=@(foreach($log in "$pdir\Logs\Desktop-Default.json",'\Users\fahatest\AppData\Local\FahaOS\Personal\Desktop-User.json'){
        if(!$fs.FileExists($log) -or $fs.GetFileLength($log) -gt 1MB -or
            ($fs.GetAttributes($log) -band [IO.FileAttributes]::ReparsePoint)){throw 'Missing or unsafe guest desktop log'}
        $reader=[IO.StreamReader]::new($fs.OpenFile($log,[IO.FileMode]::Open,[IO.FileAccess]::Read),[Text.Encoding]::UTF8,$true)
        try{$record=$reader.ReadToEnd() | ConvertFrom-Json}finally{$reader.Dispose()}
        if($record.Image -cne 'FahaOS.Personal.1.4.1' -or $record.Stage -notin 'User','Default' -or $record.Items.Count -ne 42){throw 'Unexpected log format'}
        [pscustomobject]@{Stage=$record.Stage;Status=$record.Status;Fields=$record.Items.Count;Results=@($record.Items | Group-Object Result| Select-Object Name,Count);Other=@($record.Items|Where-Object Result -notin 'Applied','Inherited','Unchanged','UserOnly'|Select-Object Id,Result,Note)}
    })
    foreach($phase in 'Specialize','FirstUser'){
        $reader=[IO.StreamReader]::new($fs.OpenFile("$pdir\Logs\$phase.jsonl",[IO.FileMode]::Open,[IO.FileAccess]::Read),[Text.Encoding]::UTF8,$true)
        try{$lines=@($reader.ReadToEnd() -split '\r?\n'|Where-Object {$_}|ForEach-Object {$_|ConvertFrom-Json})}finally{$reader.Dispose()}
        $lines|Select-Object Time,Id,Status|ConvertTo-Json -Depth 4|Set-Content -LiteralPath "$evidence\$phase.json" -Encoding utf8
        if($lines[-1].Status -cne 'Completed'){throw "Incomplete $phase"}
    }
    $f='\Users\fahatest\AppData\Local\FahaOS\Personal\Input-User.json'
    if(!$fs.FileExists($f) -or $fs.GetFileLength($f) -gt 4096){throw 'Missing keyboard settings history'}
    $reader=[IO.StreamReader]::new($fs.OpenFile($f,[IO.FileMode]::Open,[IO.FileAccess]::Read))
    try{$record=$reader.ReadToEnd() |ConvertFrom-Json}finally{$reader.Dispose()}
    if($record.Image -cne 'FahaOS.Personal.1.4.1' -or $record.Status -notin 'AlreadySet','Applied'){throw 'Inspect input history'}
    $record|Select-Object Image,Before,Keys,Status,Refreshed|ConvertTo-Json|Set-Content -LiteralPath "$evidence\Input.json" -Encoding utf8
    $summary=[ordered]@{ManifestSHA256=$payloadDigest;ProgramFolder='C:\Program Files\FahaOS';Children=$dirs;ConfirmedAbsent=$absent;Verified=$rows.Count;Payload=$rows;DesktopLogs=$states}
    $summary|ConvertTo-Json -Depth 9|Set-Content -LiteralPath "$evidence\控制中心移除与保留脚本回读.json" -Encoding utf8
    Write-Output "PASS control center absent, $($rows.Count) verified personal files, setup and desktop records available"
    $folder='\Users\Public\Desktop\常用软件安装包'
    foreach($dir in '\Users','\Users\Public','\Users\Public\Desktop',$folder){
        if(!$fs.DirectoryExists($dir) -or ($fs.GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint)){throw "Missing or redirected directory $dir"}
    }
    if(@($fs.GetDirectories($folder)).Count){throw 'Unexpected subfolder in published flat layout'}
    $actual=@($fs.GetFiles($folder) | ForEach-Object {[IO.Path]::GetFileName($_)})
    Write-Output "Installed files: $($actual.Count)"
    if(Compare-Object -ReferenceObject @($entries.Name) -DifferenceObject $actual -CaseSensitive){
        Compare-Object -ReferenceObject @($entries.Name) -DifferenceObject $actual -CaseSensitive|Format-Table
        throw 'The list in Public Desktop differs from the release'
    }
    $rows=@(foreach($entry in $entries){
        $path="$folder\$($entry.Name)"
        $length=$fs.GetFileLength($path)
        if($length -ne $entry.Length -or ($fs.GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint)){throw ('Unexpected file length or link '+$entry.Name)}
        $stream=$fs.OpenFile($path,[IO.FileMode]::Open,[IO.FileAccess]::Read)
        try{$digest=(Get-FileHash -Algorithm SHA256 -InputStream $stream).Hash}finally{$stream.Dispose()}
        if($digest -ne $entry.SHA256){throw "Digest mismatch $($entry.Name)"}
        [pscustomobject]@{Name=$entry.Name;Length=$length;SHA256=$digest;Matched=$true}
    })
    $data=[ordered]@{Folder="C:$folder";OriginalManifestSHA256=$inputHash;MatchedCount=$rows.Count;TotalBytes=($rows|Measure-Object Length -Sum).Sum;Files=$rows}
    $data | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath "$evidence\桌面实物逐项回读.json" -Encoding utf8
    Write-Output ('PASS all {0} entries and {1} bytes read back directly from the powered-off VM.' -f $rows.Count,$data.TotalBytes)
}finally{if($fs){$fs.Dispose()};if($part){$part.Dispose()};if($vdisk){$vdisk.Dispose()};$img.Dispose()}

