#requires -Version 5.1
# This file runs only from the installed personal media, never from a development folder.
[CmdletBinding()]param([Parameter(Mandatory)][ValidateSet('Specialize','FirstUser')][string]$Phase)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$machine=[Microsoft.Win32.Registry]::LocalMachine
$users=[Microsoft.Win32.Registry]::Users
$sys=[Environment]::SystemDirectory
$installed=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'FahaOS\Personal'
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$admin=[Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if(!$admin -or ![Environment]::Is64BitProcess -or $PSScriptRoot -ine $installed){throw 'Only the installed personal image is supported.'}
for($p=[IO.DirectoryInfo]::new($installed);$p;$p=$p.Parent){if(!$p.Exists -or ($p.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid installation directory.'}}
if([IO.File]::ReadAllText((Join-Path $installed 'Personal.id')).Trim() -cne 'FahaOS.Personal.1.4.1'){throw 'Wrong installation ID'}
$env:PSModulePath=Join-Path $PSHOME 'Modules'
$env:Path="$sys;$env:windir;$PSHOME"
$setupKey=$machine.OpenSubKey('SYSTEM\Setup',$false)
try{$isSetup=$setupKey.GetValue('SystemSetupInProgress') -eq 1}finally{$setupKey.Dispose()}
if($Phase -eq 'Specialize' -and (!$identity.IsSystem -or !$isSetup)){throw 'Specialize is only for Windows Setup.'}
if($Phase -eq 'FirstUser' -and ($identity.IsSystem -or !$env:USERPROFILE -or $env:USERNAME -match '^defaultuser0$|^SYSTEM$')){throw 'Not the first desktop account.'}
$dir=Join-Path $installed 'Logs'
if($Phase -eq 'Specialize'){[void][IO.Directory]::CreateDirectory($dir)}
if(![IO.Directory]::Exists($dir) -or ([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint)){throw 'No trusted setup log directory.'}
if($Phase -eq 'FirstUser' -and ![IO.File]::Exists((Join-Path $dir 'Specialize.ready'))){throw 'No verified specialize run.'}
$stamp=Join-Path $dir "$Phase.started"
if([IO.File]::Exists($stamp)){Write-Output 'Already attempted. See protected setup records.';return}
$gate=[IO.File]::Open($stamp,'CreateNew','Write','None')
$gate.Dispose()
$progress=Join-Path $dir "$Phase.jsonl"
function Record([string]$Id,[string]$Status,[object]$Detail){
    $line=[ordered]@{Time=[DateTime]::UtcNow.ToString('o');Id=$Id;Status=$Status;Detail=$Detail}|ConvertTo-Json -Compress -Depth 6
    [IO.File]::AppendAllText($progress,($line+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))
}
function Read-MachineValue([string]$path,[string]$value){
    $k=$machine.OpenSubKey($path,$false)
    if(!$k){return $null}
    try{return $k.GetValue($value,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)}finally{$k.Dispose()}
}
function Set-DefaultValue([string]$id,[string]$path,[string]$name,[int]$new,[bool]$respect=$true){
    $old=Read-MachineValue $path $name
    if($null -ne $old -and ($old -isnot [int] -or $old -eq $new -or $respect)){
        if($old -is [int] -and $old -eq $new){Record $id 'Kept' $old}else{Record $id 'SkippedExistingPolicy' $null}
        return
    }
    Record $id 'Before' @{Key=$path;Name=$name;Original=$old;Proposed=$new}
    $k=$machine.CreateSubKey($path)
    try{$k.SetValue($name,$new,[Microsoft.Win32.RegistryValueKind]::DWord);$k.Flush()}finally{$k.Dispose()}
    if((Read-MachineValue $path $name) -ne $new){throw "Machine setting not confirmed: $id"}
    Record $id 'Verified' $new
}
function Invoke-Desktop([string]$step){
    $scriptPath=Join-Path $installed 'Desktop.ps1'
    $report=Join-Path $dir "Run-$step.txt"
    $lines=& "$PSHOME\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File $scriptPath -Stage $step 2>&1
    $rc=$LASTEXITCODE
    $lines|Out-File -LiteralPath $report -Encoding utf8
    Record "Desktop-$step" 'Exit' $rc
    if($rc -ne 0){throw "Desktop phase failed: $step"}
}
function Remove-FactoryOneDriveTrigger {
    $run='FahaNewUser\Software\Microsoft\Windows\CurrentVersion\Run'
    $k=$users.OpenSubKey($run,$true)
    if(!$k){Record 'OneDrive' 'FactoryRunKeyAbsent' $null;return}
    try{
        if($k.GetValueNames() -notcontains 'OneDriveSetup'){Record 'OneDrive' 'FactoryTriggerAbsent' $null;return}
        $text=$k.GetValue('OneDriveSetup',$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if($text -isnot [string] -or $text -notmatch '^\s*"?(?:%SystemRoot%|%windir%|[A-Z]:\\Windows)\\(?:System32|SysWOW64)\\OneDriveSetup\.exe"?\s+(?:/thfirstsetup|/firstsetup)\s*$'){
           Record 'OneDrive' 'UnknownTriggerRetained' $null;return
        }
        Record 'OneDrive' 'Before' @{Key='Default profile Run';Name='OneDriveSetup';Kind=$k.GetValueKind('OneDriveSetup').ToString();Original=$text}
        $k.DeleteValue('OneDriveSetup',$true)
        $k.Flush()
        if($k.GetValueNames() -contains 'OneDriveSetup'){throw 'Default OneDrive trigger not removed'}
        Record 'OneDrive' 'RemovedDefaultSetupTriggerOnly' 'Installer and user data untouched'
    }finally{$k.Dispose()}
}
function Configure-NewProfile {
    $defaultHive=Join-Path $env:SystemDrive 'Users\Default\NTUSER.DAT'
    if(![IO.File]::Exists($defaultHive) -or ([IO.File]::GetAttributes($defaultHive) -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected default user hive'}
    if($users.OpenSubKey('FahaNewUser',$false)){throw 'Default hive alias busy'}
    $reg=Join-Path $sys 'reg.exe'
    & $reg load 'HKU\FahaNewUser' $defaultHive |Out-Null
    if($LASTEXITCODE -ne 0){throw 'Cannot load Default profile'}
    try{
        Remove-FactoryOneDriveTrigger
        Invoke-Desktop 'Default'
    }finally{
        [GC]::Collect();[GC]::WaitForPendingFinalizers()
        & $reg unload 'HKU\FahaNewUser' |Out-Null
        if($LASTEXITCODE -ne 0){throw 'Failed to unload default profile'}
    }
}
function Configure-Machine {
    Set-DefaultValue 'LONGPATH' 'SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 1 $false
    Set-DefaultValue 'DELIVERY' 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0
    if((Read-MachineValue 'SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry') -eq 0){
        Record 'DIAGNOSTICS' 'KeptStricterPolicy' 0
    }else{Set-DefaultValue 'DIAGNOSTICS' 'SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 1}
    $edge='SOFTWARE\Policies\Microsoft\Edge'
    foreach($field in 'StartupBoostEnabled','BackgroundModeEnabled','EdgeShoppingAssistantEnabled'){
        if($null -eq (Read-MachineValue $edge $field)){Set-DefaultValue $field "$edge\Recommended" $field 0}
        else{Record $field 'ExistingPolicy' $null}
    }
    try{
        $core=Join-Path $installed 'WidgetFix\PolicyCore.ps1'
        foreach($file in $core,(Split-Path -Parent $core)){
            if([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint){throw 'Redirected policy helper.'}
        }
        . $core
        Set-EdgeDefaults
    }catch{
        Record 'EdgePolicies' 'NeedsReview' $_.Exception.GetType().Name
    }
}
function Initialize-Features {
    # These two preselected optional clients are only considered during a verified first login.
    # Keep the print spooler, PDF, networking and ordinary file sharing. No /Remove, no restart.
    $map=[ordered]@{WORKFOLDERS='WorkFolders-Client';INTERNETPRINT='Printing-Foundation-InternetPrinting-Client'}
    $dism=Join-Path $sys 'dism.exe'
    foreach($id in $map.Keys){
        $feature=$map[$id]
        $f=Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name='$feature'" -Property Name,InstallState -OperationTimeoutSec 20
        if(!$f -or $f.InstallState -ne 1){Record $id 'NotEnabledOrUnavailable' $null;continue}
        $before=@{}
        if($id -eq 'INTERNETPRINT'){
            foreach($n in 'Printing-Foundation-Features','Printing-PrintToPDFServices-Features'){
                $c=Get-CimInstance Win32_OptionalFeature -Filter "Name='$n'" -Property InstallState -OperationTimeoutSec 20
                if($c){$before[$n]=[int]$c.InstallState}
            }
            if($before.Count -ne 2 -or $before.Values -contains 2){Record $id 'NeedsReview' 'Check printing dependencies';continue}
        }
        Record $id 'Before' @{Name=$feature;Original='Enabled';Proposed='Disabled';Related=$before}
        $p=Start-Process -FilePath $dism -ArgumentList @('/Online','/Disable-Feature',"/FeatureName:$feature",'/NoRestart','/Quiet') -WorkingDirectory $sys -WindowStyle Hidden -PassThru -Wait
        Record 'OptionalClients' 'DismExit' $p.ExitCode
        if($p.ExitCode -notin 0,3010){Record $id 'NeedsReview' $p.ExitCode;throw "Optional client DISM failed $id ($($p.ExitCode))"}
        $r=Get-CimInstance Win32_OptionalFeature -Filter "Name='$feature'" -Property InstallState -OperationTimeoutSec 20
        foreach($n in $before.Keys){
            $c=Get-CimInstance Win32_OptionalFeature -Filter "Name='$n'" -Property InstallState -OperationTimeoutSec 20
            if(!$c -or $c.InstallState -ne $before[$n]){Record $id 'NeedsReview' $n;throw 'Related printing state changed'}
        }
        if($p.ExitCode -eq 3010){Record $id 'RebootRequired' $null}
        elseif($r -and $r.InstallState -eq 2){Record $id 'Verified' 'Disabled'}
        else{Record $id 'NeedsReview' $null}
    }
}
try{
    Record $Phase 'Started' '1.4.1'
    $current='SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    if((Read-MachineValue $current 'EditionID') -ne 'Professional' -or (Read-MachineValue $current 'DisplayVersion') -ne '26H2' -or (Read-MachineValue $current 'CurrentBuildNumber') -ne '26300'){
        Record $Phase 'UnsupportedEditionOrBuild' $null;return
    }
    if($Phase -eq 'Specialize'){
        Configure-NewProfile
        Configure-Machine
        [IO.File]::WriteAllText((Join-Path $dir 'Specialize.ready'),'1.4.1')
    }else{
        # Always apply personal shell settings first. No user-writable file is used as a command.
        Invoke-Desktop 'User'
        $pc=Get-CimInstance -ClassName Win32_ComputerSystem -Property PartOfDomain -OperationTimeoutSec 25
        if(!$pc -or $pc.PartOfDomain -ne $false){Record 'OptionalClients' 'NotStandalone' $null;return}
        Initialize-Features
        Record 'HYPERV-SANDBOX' 'HardwareCheckRequired' 'Windows optional features (optionalfeatures.exe)'
        Record 'HIBERNATE' 'RetainHardwareDefault' 'Check full hibernation before changing the power policy'
    }
    Record $Phase 'Completed' 'Verify in Windows'
}catch{
    $reason="$($_.Exception.GetType().Name) at line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)"
    Record $Phase 'Stopped' $reason
    [Console]::Error.WriteLine($reason)
    # These are optional customizations. Keep Windows installable; record a failure, not a successful deployment.
}
