#requires -Version 5.1
param([ValidateRange(0,15)][int]$Index)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
# Nothing in this file may run on an ordinary workstation. Dedicated QEMU lab CD and test disk only.
if($PSVersionTable.PSEdition -ne 'Desktop' -or $PSScriptRoot -notmatch '^[A-Za-z]:\\?$' -or
   [IO.DriveInfo]::new($PSScriptRoot).DriveType -ne 'CDRom' -or
   [IO.DriveInfo]::new($PSScriptRoot).VolumeLabel -ne 'APPLAB140'){throw 'Expected dedicated test CD'}
$machine=Get-CimInstance Win32_ComputerSystem -Property Manufacturer,PartOfDomain
$drive=@(Get-CimInstance Win32_DiskDrive -Property SerialNumber,Size,Model)
if($machine.Manufacturer -ne 'QEMU' -or $machine.PartOfDomain -or $drive.Count -ne 1 -or
   $drive[0].Model -notmatch 'QEMU' -or $drive[0].Size -lt 95GB -or $drive[0].Size -gt 97GB -or
   $drive[0].SerialNumber.Trim() -ne 'APPLAB140TEST' -or
   @(Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True').Count -ne 0 -or
   @(Get-CimInstance Win32_NetworkAdapter -Filter 'NetConnectionStatus=2').Count -ne 0){throw 'Incorrect machine, storage or network'}
$serial=[System.IO.Ports.SerialPort]::new('COM1',115200)
$serial.WriteTimeout=9000
$serial.Open()
function Write-Event([string]$Name,$Data){
    $json=[ordered]@{Phase=$Name;Index=$Index;Time=(Get-Date).ToUniversalTime().ToString('o');Info=$Data}|ConvertTo-Json -Depth 8 -Compress
    $line=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
    $serial.WriteLine('L140 '+$line)
    Write-Host $Name
}
function Read-State {
    $apps=@(foreach($node in 'HKLM:\SOFTWARE','HKLM:\SOFTWARE\WOW6432Node','HKCU:\SOFTWARE'){
        $uninstall=Join-Path $node 'Microsoft\Windows\CurrentVersion\Uninstall'
        if(Test-Path -LiteralPath $uninstall){
            foreach($sub in (Get-Item -LiteralPath $uninstall).GetSubKeyNames()){
                $k=Get-Item -LiteralPath (Join-Path $uninstall $sub)
                if($k.GetValue('DisplayName')){[string]$k.GetValue('DisplayName')+' '+[string]$k.GetValue('DisplayVersion')}
            }
        }
    })
    $startup=@(foreach($node in 'HKLM:\SOFTWARE','HKLM:\SOFTWARE\WOW6432Node','HKCU:\SOFTWARE'){
        foreach($type in 'Run','RunOnce'){
            $runKey=Join-Path $node "Microsoft\Windows\CurrentVersion\$type"
            if(Test-Path -LiteralPath $runKey){foreach($v in (Get-Item -LiteralPath $runKey).GetValueNames()){"$node/$type/$v"}}
        }
    })
    $startup+=@(foreach($loc in 'Startup','CommonStartup'){
        $p=[Environment]::GetFolderPath($loc)
        if(Test-Path -LiteralPath $p){foreach($v in (Get-ChildItem -LiteralPath $p -Force -File)){"$loc/$($v.Name)"}}
    })
    $svc=@(Get-CimInstance Win32_Service -Property Name,StartMode,State | ForEach-Object { $_.Name+' '+$_.StartMode })
    $running=@(Get-CimInstance Win32_Service -Filter "State='Running'" -Property Name | Select-Object -ExpandProperty Name)
    $tasks=@(Get-ScheduledTask | Where-Object {$_.TaskPath -notlike '\Microsoft\*'}|ForEach-Object {$_.TaskName+' '+$_.Settings.Enabled})
    $proc=@(Get-Process | Select-Object -ExpandProperty ProcessName -Unique)
    $boot=(Get-CimInstance Win32_OperatingSystem -Property LastBootUpTime).LastBootUpTime.ToUniversalTime().ToString('o')
    $files=@(foreach($folder in @($env:ProgramFiles,${env:ProgramFiles(x86)},$env:LOCALAPPDATA,$env:APPDATA)){
        if(!$folder){continue}
        Get-ChildItem -LiteralPath $folder -File -Recurse -Filter '*.exe' -ErrorAction SilentlyContinue |
          Where-Object {$_.Name -match '^(7z|7zFM|wps|et|wpp|wpsoffice|Weixin|WeChat|WXWork|WeCom|QQ|LeafTab|Git|TortoiseGitProc|node|Code|cloudmusic|steam|wegame|WeGameLauncher|UURemote.*|HipsMain|HipsTray|HipsDaemon)\.exe$'} |
          ForEach-Object { $_.Name+' '+$_.VersionInfo.FileVersion }
    })
    return [ordered]@{Boot=$boot;Apps=$apps;Startup=$startup;Services=$svc;RunningServices=$running;Tasks=$tasks;Processes=$proc;Files=$files}
}
try{
    Write-Event 'NetworkProbe' 'IPEnabled=0;Linked=0;QEMU=1'
    if($Index -eq 0){
        $state=Read-State
        $cli=@(foreach($test in 'Git\cmd\git.exe','nodejs\node.exe'){
            $binary=Join-Path $env:ProgramFiles $test
            if(Test-Path -LiteralPath $binary -PathType Leaf){
                $value=& $binary '--version'
                if($LASTEXITCODE -eq 0){ $test+' '+[string]$value }
            }
        })
        Write-Event 'CLI' $cli
        Write-Event 'Rebooted' $state
        return
    }
    $manifest=Join-Path $PSScriptRoot 'Files.json'
    if((Get-FileHash -LiteralPath $manifest).Hash -cne 'FECE835896D8FE2CE6E89DA050308D7C21798DAA84D76C0B11CE0B1DFCEE835E'){throw 'Desktop manifest mismatch'}
    $data=Get-Content -LiteralPath $manifest -Encoding UTF8 -Raw | ConvertFrom-Json
    $app=$data.Files[$Index-1]
    $file=Join-Path (Join-Path 'C:\Users\Public\Desktop' $data.Folder) $app.Name
    $hash=(Get-FileHash -LiteralPath $file).Hash
    if($hash -cne $app.SHA256){throw 'Desktop package mismatch'}
    Write-Event 'Checked' @{File=$app.Name;SHA256=$hash}
    Write-Event 'Before' (Read-State)
    $vc=Join-Path $PSScriptRoot 'VC_redist.x64.exe'
    if($app.Id -eq 'tortoisegit' -and (Test-Path -LiteralPath $vc -PathType Leaf)){
        $expected='7ACA0477C32519E54D888102ECF02495C8C05F83D61858A73BF75958DDC29835'
        if((Get-FileHash -LiteralPath $vc).Hash -cne $expected){throw 'Unexpected prerequisite'}
        $install=Start-Process -FilePath $vc -ArgumentList '/install /quiet /norestart' -PassThru
        if(!$install.WaitForExit(80000)){throw 'Prerequisite timeout'}
        Write-Event 'Prerequisite' @{Id='VC++ v14 x64';SHA256=$expected;ExitCode=$install.ExitCode}
        if($install.ExitCode -notin 0,3010){throw 'Prerequisite error'}
    }
    if($app.Id -in 'git','vscode'){
        $argsList='/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-'
    }elseif($app.Id -eq 'leaftab'){
        $argsList='--silent --no-default --no-launch'
    }elseif($app.Id -in 'node','tortoisegit'){
        $argsList='/i "'+$file+'" /qn /norestart'
        $file=Join-Path $env:windir 'System32\msiexec.exe'
    }else{
        $argsList='/S'
    }
    if($app.Id -eq 'huorong'){
        # The consumer build returned code 2 with /S. Observe the regular GUI here.
        $proc=Start-Process -FilePath $file -PassThru
    }else{
        $proc=Start-Process -FilePath $file -ArgumentList $argsList -PassThru
    }
    Write-Event 'Running' @{Name=$app.Id;PID=$proc.Id}
    $timeout=if($app.Id -in 'wecom','qq','weixin','wps','vscode','git'){150000}else{80000}
    $ended=$proc.WaitForExit($timeout)
    if($ended){Write-Event 'Ended' $proc.ExitCode}else{Write-Event 'StillRunning' $proc.Id}
    if($app.Id -in 'wecom','qq','weixin','wps'){Start-Sleep -Seconds 13}else{Start-Sleep -Seconds 4}
    Write-Event 'After' (Read-State)
}catch{
    Write-Event 'Failure' @{At=$_.InvocationInfo.ScriptLineNumber;Message=$_.Exception.Message}
    throw
}finally{$serial.Close()}

