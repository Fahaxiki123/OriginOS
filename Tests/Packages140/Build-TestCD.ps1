#requires -Version 7
[CmdletBinding()]param([switch]$WithTGitDependency)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$lab=Join-Path $root 'tmp\Packages140'
$job=Join-Path $lab ([Guid]::NewGuid().ToString('N'))
$cd=Join-Path $job 'CD'
$oscd=Join-Path $root 'output\介质工坊\ADK\amd64\Oscdimg\oscdimg.exe'
if((Get-FileHash -LiteralPath $oscd).Hash -cne 'D2709F8099DDD202BC41BCB399ECD5638503C6466F416D1A321769AF83A70C3A'){throw 'Unexpected ADK'}
$script=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Guest.ps1'))
$errors=$null
[void][Management.Automation.Language.Parser]::ParseInput($script,[ref]$null,[ref]$errors)
if($errors){throw $errors}
[void][IO.Directory]::CreateDirectory($cd)
[IO.File]::WriteAllText((Join-Path $cd 'Guest.ps1'),$script,[Text.UTF8Encoding]::new($true))
$cmdline='@echo off','setlocal','"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -NonInteractive -ExecutionPolicy RemoteSigned -File "%~dp0Guest.ps1" %1','if errorlevel 1 pause'
[IO.File]::WriteAllLines((Join-Path $cd 'a.cmd'),$cmdline,[Text.Encoding]::ASCII)
$manifest=Join-Path $root 'output\VM-Media\Desktop-Packages-135.json'
if((Get-FileHash -LiteralPath $manifest).Hash -cne 'FECE835896D8FE2CE6E89DA050308D7C21798DAA84D76C0B11CE0B1DFCEE835E'){throw 'Unexpected manifest'}
Copy-Item -LiteralPath $manifest -Destination (Join-Path $cd 'Files.json')
if($WithTGitDependency){
    $vc=Join-Path $root 'output\日常自用版验收\软件\依赖\VC_redist.x64.exe'
    $sig=Get-AuthenticodeSignature -LiteralPath $vc
    if((Get-FileHash -LiteralPath $vc).Hash -cne '7ACA0477C32519E54D888102ECF02495C8C05F83D61858A73BF75958DDC29835' -or
       $sig.Status -ne 'Valid' -or $sig.SignerCertificate.GetNameInfo('SimpleName',$false) -ne 'Microsoft Corporation'){
        throw 'Unexpected VC++ x64 redistributable'
    }
    Copy-Item -LiteralPath $vc -Destination (Join-Path $cd 'VC_redist.x64.exe')
}
$file=Join-Path $job 'apps.iso'
& $oscd '-m' '-h' '-u2' '-udfver102' '-lAPPLAB140' $cd $file | Out-Host
if($LASTEXITCODE){throw 'CD failure'}
Get-FileHash -LiteralPath $file|Format-List Hash,Path
