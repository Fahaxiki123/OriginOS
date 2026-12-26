#requires -Version 7.2
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\..\Personal\Build\Shared.ps1') -SevenZip 'E:\7-Zip\7z.exe'
$target=Join-Path $repo 'tmp\InstallCheck\daily141-review'
$disc=$target+'.iso'
if((Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $disc)){throw 'Existing work'}
$src=Join-Path $PSScriptRoot 'Probe.ps1'
$err=$null
[void][Management.Automation.Language.Parser]::ParseFile($src,[ref]$null,[ref]$err)
if($err){throw $err}
New-PersonalFolder $target
Copy-Item -LiteralPath $src -Destination $target
foreach($m in 'sample'){
    $body="@echo off
setlocal
`"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy RemoteSigned -File `"%~dp0Probe.ps1`" -Mode $m
exit /b %ERRORLEVEL%
"
    [IO.File]::WriteAllText("$target\$m.cmd",($body -replace '\r?\n',"`r`n"),[Text.Encoding]::ASCII)
}
$adk=Resolve-FahaAdk $personalAdk
& $adk.Oscdimg '-m' '-h' '-u2' '-udfver102' '-lCHECK141' $target $disc | Out-Host
if($LASTEXITCODE){throw 'helper CD failed'}
foreach($f in Get-ChildItem -LiteralPath $target -File){
    if([FahaMedia.Imaging]::ArchiveHash($seven,$disc,$f.Name) -cne (Get-FileHash -LiteralPath $f.FullName).Hash){throw 'helper CD mismatch'}
}
(Get-FileHash -LiteralPath $disc).Hash|Set-Content -LiteralPath "$disc.sha256" -Encoding ascii
