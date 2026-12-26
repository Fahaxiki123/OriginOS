#requires -Version 7.0
[CmdletBinding()]param(
    [string]$SevenZip='E:\7-Zip\7z.exe',
    [string]$AdkRoot
)
$ErrorActionPreference='Stop'
$sourceFile=Join-Path $PSScriptRoot 'go.cmd'
. (Join-Path $PSScriptRoot '..\..\..\Personal\Build\Shared.ps1') -SevenZip $SevenZip -AdkPath $AdkRoot
$adk=Resolve-FahaAdk $personalAdk
$target=Join-Path $repo 'output\虚拟机-1.4.1\高级选项\VM-Setup-Standalone.iso'
$parent=Resolve-PersonalPath ([IO.Path]::GetDirectoryName($target))
if(!(Test-Path -LiteralPath $parent)){[void][IO.Directory]::CreateDirectory($parent)}
if(Test-Path -LiteralPath $target){throw 'An existing VM helper ISO will not be overwritten.'}
$root=Resolve-PersonalPath (Join-Path $repo 'tmp\diagnosis141')
if(!(Test-Path -LiteralPath $root)){[void][IO.Directory]::CreateDirectory($root)}
$job=Join-Path $root ('vmsetup-'+[guid]::NewGuid().ToString('N'))
$cd=Join-Path $job 'CD'
New-PersonalFolder $job
New-PersonalFolder $cd
$body=[IO.File]::ReadAllText($sourceFile)
if($body -match '[^\x20-\x7E\r\n]' -or $body -match '(?im)\b(diskpart|format|del|bcdedit|shutdown|dism|powershell|wpeutil)\b'){throw 'Unexpected setup operation.'}
if([regex]::Matches($body,'(?im)^call :enable ').Count -ne 2 -or
   [regex]::Matches($body,'(?im)^X:\\Windows\\System32\\reg\.exe add ').Count -ne 1 -or
   !$body.Contains('set "lab=HKLM\SYSTEM\Setup\LabConfig"') -or
   !$body.Contains('call :enable BypassTPMCheck') -or !$body.Contains('call :enable BypassSecureBootCheck') -or
   !$body.Contains('SystemManufacturer') -or !$body.Contains('MiniNT') -or !$body.Contains('exit 0')){throw 'Invalid helper contract.'}
$content=($body -replace '\r?\n',[Environment]::NewLine).TrimEnd()+[Environment]::NewLine
foreach($name in 'go.cmd','fa141.cmd'){
    [IO.File]::WriteAllText((Join-Path $cd $name),$content,[Text.Encoding]::ASCII)
}
[IO.File]::WriteAllText((Join-Path $cd 'VM141.TAG'),('FahaOS.VMSetup.1.4.1.B42A9011'+[Environment]::NewLine),[Text.Encoding]::ASCII)
$disc=Join-Path $job 'VM-Setup.iso'
& $adk.Oscdimg '-m' '-h' '-u2' '-udfver102' '-lFAHATM141' $cd $disc | Out-Host
if($LASTEXITCODE){throw 'Failed to build the helper disc.'}
$files=@(Get-PersonalInventory $cd)
$contents=@(& $seven l -ba -slt -tUdf -sccUTF-8 -- $disc | Where-Object {$_ -like 'Path = *'} | ForEach-Object {$_.Substring(7)})
if($LASTEXITCODE -or $files.Count -ne 3 -or (Compare-Object $contents $files.Path -CaseSensitive)){throw 'Unexpected helper disc contents.'}
foreach($file in $files){
    if([FahaMedia.Imaging]::ArchiveHash($seven,$disc,$file.Path) -cne $file.SHA256){throw "Helper file mismatch $($file.Path)"}
}
[IO.File]::Copy($disc,$target,$false)
$hash=(Get-FileHash -LiteralPath $disc).Hash
if((Get-FileHash -LiteralPath $target).Hash -cne $hash){throw 'Helper copy mismatch.'}
[pscustomobject]@{ISO=$target;SHA256=$hash;Bytes=([IO.FileInfo]::new($target)).Length;Files=$files.Count;Staging=$job}
