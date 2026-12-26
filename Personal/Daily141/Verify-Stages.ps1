#requires -Version 5.1
# Exercise Default, User, Undo using a simulated principal, OS and stores below an isolated temporary subdirectory.
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
. (Join-Path $PSScriptRoot 'Adapter.ps1')
$script:Program=Join-Path $PSScriptRoot ('Trials\sample-'+[guid]::NewGuid().ToString('N'))
$personal=Join-Path $script:Program 'FahaOS\Personal'
$script:Local=Join-Path $script:Program 'new profile\AppData\Local'
[void][IO.Directory]::CreateDirectory($script:Local)
[void][IO.Directory]::CreateDirectory((Join-Path $personal 'Logs'))
$script:Machine=[FahaMemoryStore]::new()
$script:Users=[FahaMemoryStore]::new()
$script:Client=[FahaMemoryStore]::new()
$script:Default=$script:Users.CreateSubKey('FahaNewUser',$true)
$os=$script:Machine.CreateSubKey('Software\Microsoft\Windows NT\CurrentVersion',$true)
$os.SetValue('EditionID','Professional',[Microsoft.Win32.RegistryValueKind]::String)
$os.SetValue('DisplayVersion','26H2',[Microsoft.Win32.RegistryValueKind]::String)
$os.SetValue('CurrentBuild','26300',[Microsoft.Win32.RegistryValueKind]::String)
$os.Dispose()
$script:Identity=[pscustomobject]@{IsSystem=$false;IsAnonymous=$false;User=[pscustomobject]@{Value='S-1-5-21-123-456-789-1001'}}
$script:Identity | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
$script:Session=1
$script:Elevated=$false
$script:Image='FahaOS.Personal.1.4.1'
$script:Digest='1A403777802B2C2AB518EBD9C65B9F82B1C1F02BF82AC380BB2ABDAE447DE689'
$script:Marker='Software\FahaOS\Personal'
$script:MarkerName='DefaultProfileId'
$script:RootKey=$null
function Invoke-ProfileKeyboard([string]$Mode,[string]$Location,[string]$Tag){
    if($Mode -notin 'User','Enroll','Undo' -or !$Location.StartsWith($script:Local) -or $Tag -notmatch '^[A-F0-9]{64}$'){throw 'Invalid input-profile invocation'}
}
function Send-FahaRefresh {return 'simulated'}
$names='Assert-FahaPath','Read-FahaPreferences','Save-FahaDesktop','Read-FahaDesktop','New-FahaDesktopPlan','Invoke-FahaApply','Invoke-FahaUndo','Invoke-FahaDesktop'
foreach($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){
    if($fn.Name -in $names){
        $text=$fn.Extent.Text.Replace('[Microsoft.Win32.Registry]::LocalMachine','$script:Machine').
            Replace('[Microsoft.Win32.Registry]::Users','$script:Users').
            Replace('[Microsoft.Win32.Registry]::CurrentUser','$script:Client').
            Replace('[Security.Principal.WindowsIdentity]::GetCurrent()','$script:Identity').
            Replace('[Security.Principal.WindowsPrincipal]::new($who).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)','$script:Elevated').
            Replace('[Diagnostics.Process]::GetCurrentProcess().SessionId','$script:Session').
            Replace("[Environment]::GetFolderPath('ProgramFiles')",'$script:Program').
            Replace("[Environment]::GetFolderPath('LocalApplicationData')",'$script:Local')
        if($text -match 'Registry\]::|GetFolderPath|GetCurrent\(|Start-Process|Invoke-Expression|Add-Type'){throw 'OS access denied'}
        . ([scriptblock]::Create($text))
    }
}
function Test-Stage([string]$Action){
    try{
        Invoke-FahaDesktop $Action $personal
    }finally{
        if($Action -eq 'Default' -and $script:RootKey){$script:RootKey.Dispose()}
        $script:RootKey=$null
    }
}
function Reject-Stage([string]$Action,[string]$Reason){
    try{ Test-Stage $Action }catch{
        if($_.Exception.Message -notlike "*$Reason*"){throw}
        return
    }
    throw "Unexpected acceptance $Action"
}
$profile=Join-Path (Split-Path $src -Parent) 'Faha.json'
[IO.File]::Copy($profile,(Join-Path $personal 'Faha.json'))
$stamp=Join-Path $personal 'Personal.id'
[IO.File]::WriteAllText($stamp,'unverified')
Reject-Stage Default '自用标记不符'
[IO.File]::WriteAllText($stamp,$script:Image)
$os=$script:Machine.OpenSubKey('Software\Microsoft\Windows NT\CurrentVersion',$true)
try{
    $os.SetValue('CurrentBuild','26200',[Microsoft.Win32.RegistryValueKind]::String)
    Reject-Stage Default '只适用于目标 26H2'
    $os.SetValue('CurrentBuild','26300',[Microsoft.Win32.RegistryValueKind]::String)
}finally{$os.Dispose()}
Reject-Stage Default '仅由新装系统阶段'
Reject-Stage User '不是来自自用模板'
$script:Identity.IsSystem=$true
$sticky=$script:Default.CreateSubKey('Control Panel\Accessibility\StickyKeys',$true)
try{$sticky.SetValue('Flags','510',[Microsoft.Win32.RegistryValueKind]::String)}finally{$sticky.Dispose()}
$filter=$script:Default.CreateSubKey('Control Panel\Accessibility\Keyboard Response',$true)
try{$filter.SetValue('Flags','126',[Microsoft.Win32.RegistryValueKind]::String)}finally{$filter.Dispose()}
$mouse=$script:Default.CreateSubKey('Control Panel\Mouse',$true)
try{
    $mouse.SetValue('MouseSpeed','1',[Microsoft.Win32.RegistryValueKind]::String)
    $mouse.SetValue('MouseThreshold1','6',[Microsoft.Win32.RegistryValueKind]::String)
    $mouse.SetValue('MouseThreshold2','10',[Microsoft.Win32.RegistryValueKind]::String)
}finally{$mouse.Dispose()}
Test-Stage Default
Test-Stage Default
Reject-Stage User '只为已登录的本地用户'
$script:Identity.IsSystem=$false
Reject-Stage User '不是来自自用模板'
$wrongKey=$script:Client.CreateSubKey('Software\FahaOS\Personal',$true)
try{$wrongKey.SetValue('DefaultProfileId','incorrect',[Microsoft.Win32.RegistryValueKind]::String)}finally{$wrongKey.Dispose()}
Reject-Stage User '新装模板记录不一致'
$script:Client=$script:Default
$script:Session=0
Reject-Stage User '只为已登录的本地用户'
$script:Session=1
Reject-Stage Undo '没有可撤回的本地记录'
Test-Stage User
$log=Join-Path $script:Local 'FahaOS\Personal\Desktop-User.json'
$state=Read-FahaDesktop $log 'User'
if($state.Status -cne 'Recorded' -or $state.Refresh -cne 'simulated'){throw 'Unconfirmed simulated initialization'}
if(@($state.Items|Where-Object Result -eq Inherited).Count -ne 39){throw 'Incomplete inherited preferences'}
if(($state.Items|Where-Object Id -eq WIDGETS).Result -ne 'Manual'){throw 'Widgets must use the settings UI'}
if(@($state.Items|Where-Object Result -eq Applied).Count -ne 2){throw 'Missing per-user menu change'}
$script:RootKey=$script:Client
$recent=$script:Fields|Where-Object Id -eq NEWAPPS
$alignment=$script:Fields|Where-Object Id -eq ALIGN
if((Read-FahaCurrent $recent) -ne 'D:1' -or (Read-FahaCurrent $alignment) -ne 'D:0'){throw 'Desktop preferences missed'}
if(!(Set-FahaCurrent $alignment 'D:0' 'D:1')){throw 'Mock user change'}
Test-Stage User
$script:Identity.User.Value='S-1-5-21-123-456-789-1002'
Reject-Stage Undo '本地记录不属于当前账户'
$script:Identity.User.Value='S-1-5-21-123-456-789-1001'
$os=$script:Machine.OpenSubKey('Software\Microsoft\Windows NT\CurrentVersion',$true)
try{
    $os.SetValue('DisplayVersion','unknown',[Microsoft.Win32.RegistryValueKind]::String)
    Reject-Stage Undo '只适用于目标'
    $os.SetValue('DisplayVersion','27H2',[Microsoft.Win32.RegistryValueKind]::String)
    $os.SetValue('CurrentBuild','28000',[Microsoft.Win32.RegistryValueKind]::String)
    Reject-Stage Enroll '只适用于目标'
    Reject-Stage User '只适用于目标'
    Test-Stage Undo
    $os.SetValue('DisplayVersion','26H2',[Microsoft.Win32.RegistryValueKind]::String)
    $os.SetValue('CurrentBuild','26300',[Microsoft.Win32.RegistryValueKind]::String)
}finally{$os.Dispose()}
Test-Stage Undo
Test-Stage User
$state=Read-FahaDesktop $log 'User'
if($state.Status -cne 'ReviewUndo' -or ($state.Items | Where-Object Id -eq ALIGN).Result -ne 'Protected'){throw 'Unexpected conflict handling'}
$script:RootKey=$script:Client
if((Read-FahaCurrent $recent) -ne 'Absent' -or (Read-FahaCurrent $alignment) -ne 'D:1'){throw 'Unexpected replay or overwrite'}
$script:Identity.User.Value='S-1-5-21-123-456-789-1002'
$script:Local=Join-Path $script:Program 'second profile\AppData\Local'
[void][IO.Directory]::CreateDirectory($script:Local)
$script:Client=[FahaMemoryStore]::new()
$script:RootKey=$script:Client
$secondKey=$script:Client.CreateSubKey($script:Marker,$true)
try{$secondKey.SetValue($script:MarkerName,$state.TemplateId,[Microsoft.Win32.RegistryValueKind]::String)}finally{$secondKey.Dispose()}
if(!(Set-FahaCurrent $recent 'Absent' 'D:1')){throw 'Second user setup'}
$search=$script:Fields|Where-Object Id -eq SEARCH
if(!(Set-FahaCurrent $search 'Absent' 'D:2')){throw 'Second user search setup'}
$script:Elevated=$true
Reject-Stage Enroll '不要使用管理员权限'
$script:Elevated=$false
Reject-Stage Undo '没有可撤回的本地记录'
Test-Stage Enroll
Test-Stage Enroll
$second=Read-FahaDesktop (Join-Path $script:Local 'FahaOS\Personal\Desktop-User.json') 'User'
if($second.AccountTag -ceq $state.AccountTag -or ($second.Items | Where-Object Id -eq NEWAPPS).Result -ne 'Unchanged' -or
    @($second.Items | Where-Object {$_.Id -ceq 'D01' -and $_.Result -eq 'Applied'}).Count -ne 2){throw 'Second user isolation'}
Test-Stage Undo
$script:RootKey=$script:Client
if((Read-FahaCurrent $recent) -ne 'D:1' -or (Read-FahaCurrent $alignment) -ne 'Absent'){throw 'Did not restore late enrollment baseline'}
if((Read-FahaCurrent $search) -ne 'D:2' -or ($second.Items|Where-Object Id -eq SEARCH).Result -ne 'Skipped'){throw 'Changed existing search preference'}
$script:Default.Dispose()
if([FahaMemoryStore]::OpenHandles){throw 'Handle leak'}
"PASS simulated Default, User, Undo, guard rejection, replay, template rollback, first-run folder, open handles"
