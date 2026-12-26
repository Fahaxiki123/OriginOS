#requires -Version 5.1
[CmdletBinding()]param()
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$desktop=Join-Path $PSScriptRoot 'Payload'
$src=Join-Path $desktop 'Desktop.ps1'
$token=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($src,[ref]$token,[ref]$errors)
if($errors){throw $errors[0].Message}
$names=@('Assert-FahaPath','Read-FahaPreferences','New-FahaField','Get-FahaFields','Get-FahaTarget','Save-FahaDesktop','Read-FahaDesktop','New-FahaDesktopPlan','Invoke-FahaApply','Invoke-FahaUndo')
# Treat only the enumerated pure and file-backed functions as test subjects. No production registry functions.
foreach($fn in $ast.FindAll({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){
    if($fn.Name -in $names){
        if($fn.Extent.Text -match '(?i)Registry|RootKey|cmd\.exe|Get-ItemProperty|Start-Process|Invoke-Expression'){throw 'Unsafe test subject.'}
        . ([scriptblock]::Create($fn.Extent.Text))
    }
}
function Test-FahaPolicy([string]$Id){return $script:Policies.ContainsKey($Id)}
function Read-FahaCurrent($Field){if($script:store.ContainsKey($Field.Slot)){return $script:store[$Field.Slot]};if($Field.Kind -eq 'Empty'){return 'NoClass'};return 'Absent'}
function Set-FahaCurrent($Field,[string]$From,[string]$To){
    if((Read-FahaCurrent $Field) -cne $From){return $false}
    if($script:fail -eq $Field.Slot){throw 'write failure'}
    if($script:deny -eq $Field.Slot){throw [UnauthorizedAccessException]::new('protected setting')}
    $script:store[$Field.Slot]=$To
    return $true
}
$script:n=0
function Confirm-FahaTest([bool]$Pass,[string]$Message){if(!$Pass){throw $Message};$script:n++}
$script:Image='FahaOS.Personal.1.4.1'
$script:Digest='1A403777802B2C2AB518EBD9C65B9F82B1C1F02BF82AC380BB2ABDAE447DE689'
$script:fields=@(Get-FahaFields)
$script:prefs=Read-FahaPreferences (Join-Path $desktop 'Faha.json')
$script:fail=''
$script:deny=''
$script:policies=@{}
$script:store=@{SHIFT='S:510';MOUSE='S:1';FILTER='S:126'}
$dir=Join-Path $PSScriptRoot ('Trials\sample-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$d=Join-Path $dir 'default.json'
$u=Join-Path $dir 'user.json'
$id=[guid]::NewGuid().ToString('N')
$plan=New-FahaDesktopPlan Default $null $id
Confirm-FahaTest ($plan.Items.Count -eq 42 -and $script:prefs.Count -eq 48) 'field count'
Confirm-FahaTest (@($plan.Items | Where-Object Result -eq 'UserOnly').Count -eq 2) 'expected two deferred menu items'
Invoke-FahaApply $d $plan
$plan=Read-FahaDesktop $d Default
Confirm-FahaTest ($script:store.ALIGN -eq 'D:0' -and $script:store.EXT -eq 'D:0') 'taskbar and suffix'
Confirm-FahaTest ($script:store.NEWAPPS -ceq 'D:1') 'recently installed apps must be visible'
$rulesForApps=$script:fields | Where-Object Id -eq NEWAPPS
Confirm-FahaTest ($rulesForApps.Path -ceq 'Software\Microsoft\Windows\CurrentVersion\Start' -and $rulesForApps.ValueName -ceq 'ShowRecentList') 'NEWAPPS key'
Confirm-FahaTest ($script:store.'D02.Spotlight' -eq 'D:1' -and $script:store.'D02.Bin' -eq 'D:0' -and $script:store.'D02.Computer' -eq 'D:0') 'icons'
Confirm-FahaTest ($script:store.'D07.Apps' -eq 'D:1' -and $script:store.'D07.System' -eq 'D:1') 'theme'
Confirm-FahaTest ($script:store.SHIFT -eq 'S:506') 'sticky bits'
Confirm-FahaTest ($script:store.FILTER -eq 'S:122') 'filter hotkey only'
Confirm-FahaTest ($script:store.MOUSE -eq 'S:0') 'mouse acceleration'
Confirm-FahaTest ($script:store.COMPACT -eq 'D:1' -and $script:store.FULLPATH -eq 'D:1' -and $script:store.PROVIDER -eq 'D:0') 'explorer signs'
foreach($source in '338393','353694','353696'){
    Confirm-FahaTest ($script:store["SETTINGSADS.$source"] -eq 'D:0') 'hide settings suggestions'
}
$script:store.SEARCH='D:2'
$userplan=New-FahaDesktopPlan User $plan $id
Invoke-FahaApply $u $userplan
$userplan=Read-FahaDesktop $u User
Confirm-FahaTest ($script:store.'D01.Legacy' -eq 'Blank' -and $script:store.'D01.Updated' -eq 'Blank') 'menu must use empty strings'
Confirm-FahaTest ($script:store.SEARCH -eq 'D:1') 'search'
foreach($row in $userplan.Items){
    if($row.Id -eq 'WIDGETS'){
        Confirm-FahaTest ($row.Result -eq 'Manual' -and !$script:store.ContainsKey('WIDGETS')) 'settings UI only'
        continue
    }
    Confirm-FahaTest ($row.Result -in 'Applied','Unchanged','Inherited') ("bad apply "+$row.Slot)
}
$script:store.ALIGN='D:1'
$script:store.'D01.Legacy'='Foreign'
Invoke-FahaUndo $u $userplan
$undo=Read-FahaDesktop $u User
Confirm-FahaTest ($undo.Status -eq 'ReviewUndo') 'drift'
Confirm-FahaTest ($script:store.'D01.Legacy' -eq 'Foreign') 'protect later changes'
Confirm-FahaTest ($script:store.'D01.Updated' -eq 'NoClass') 'remove own marker'
Confirm-FahaTest ($script:store.EXT -eq 'Absent' -and $script:store.D06 -eq 'Absent') 'restore template values including absent'
Confirm-FahaTest ($script:store.SHIFT -eq 'S:510' -and $script:store.SEARCH -eq 'D:2') 'restore pre-change state'
Confirm-FahaTest ($script:store.NEWAPPS -ceq 'Absent') 'restore absence of ShowRecentList'
Confirm-FahaTest ($script:store.MOUSE -eq 'S:1' -and $script:store.FILTER -eq 'S:126') 'restore original input defaults'
Confirm-FahaTest ($script:store.COMPACT -eq 'Absent' -and $script:store.FULLPATH -eq 'Absent' -and $script:store.PROVIDER -eq 'Absent') 'restore explorer defaults'
$script:store=@{MOUSE='S:2';FILTER='S:127';SHIFT='S:511';SEARCH='D:0';COMPACT='D:0';PROVIDER='D:1';FULLPATH='D:0'}
$custom=New-FahaDesktopPlan Default $null $id
foreach($slot in $script:store.Keys){
    Confirm-FahaTest (($custom.Items|Where-Object Slot -eq $slot).Result -eq 'Skipped') "preserve personal value $slot"
}
$script:store=@{SEARCH='D:2';MOUSE='S:0';FILTER='S:122';SHIFT='S:506'}
$denied=New-FahaDesktopPlan User $plan $id
$script:deny='SEARCH'
$deniedPath=Join-Path $dir 'denied.json'
Invoke-FahaApply $deniedPath $denied
Confirm-FahaTest ($denied.Status -eq 'Review' -and ($denied.Items|Where-Object Id -eq SEARCH).Result -eq 'Skipped' -and $script:store.SEARCH -eq 'D:2') 'protected search write'
Confirm-FahaTest ($script:store.PROMO -eq 'D:0') 'continue after refusal'
$script:deny='MOUSE'
Invoke-FahaUndo $deniedPath $denied
Confirm-FahaTest ($denied.Status -eq 'ReviewUndo' -and ($denied.Items|Where-Object Id -eq MOUSE).Result -eq 'Protected' -and $script:store.MOUSE -eq 'S:0') 'protected undo'
Confirm-FahaTest ($script:store.FILTER -eq 'S:126') 'continue undo after refusal'
$script:deny=''
$script:policies.CLIPSYNC=$true
$script:policies.NEWAPPS=$true
$script:store=@{CLIPSYNC='D:1';SHIFT='Foreign';EXT='D:2'}
$plan2=New-FahaDesktopPlan Default $null $id
Invoke-FahaApply (Join-Path $dir 'skip.json') $plan2
Confirm-FahaTest (!$script:store.ContainsKey('D06')) 'must not enable history while cloud sync may be on'
Confirm-FahaTest (!$script:store.ContainsKey('NEWAPPS')) 'respect managed recently added apps'
Confirm-FahaTest ($script:store.SHIFT -eq 'Foreign' -and $script:store.EXT -eq 'D:2') 'unsafe formats'
$script:fail='ALIGN';$script:store=@{}
$plan3=New-FahaDesktopPlan Default $null $id
$blocked=$false
try{Invoke-FahaApply (Join-Path $dir 'error.json') $plan3}catch{if($_.Exception.Message -eq 'write failure'){$blocked=$true}else{throw}}
Confirm-FahaTest ($blocked -and $plan3.Status -eq 'Interrupted' -and $script:store.Count -eq 0) 'stop on failure'
$plan2.Items[0].Original='unexpected'
$bad=Join-Path $dir 'bad.json'
Save-FahaDesktop $bad $plan2
$refused=$false;try{$null=Read-FahaDesktop $bad Default}catch{$refused=$true}
Confirm-FahaTest $refused 'unsupported restore value'
$changed=$userplan.Items|Where-Object Id -eq WIDGETS
$changed.Result='Applied'
Save-FahaDesktop $bad $userplan
$refused=$false;try{$null=Read-FahaDesktop $bad User}catch{$refused=$true}
Confirm-FahaTest $refused 'no forged automatic widget change'
$refused=$false;try{$null=Read-FahaPreferences $bad}catch{$refused=$true}
Confirm-FahaTest $refused 'reject modified settings source'
[pscustomobject]@{Suite='Desktop';PS=$PSVersionTable.PSVersion.ToString();Assertions=$script:n;Fields=$script:fields.Count;Ids=@($script:fields.Id|Sort-Object -Unique).Count;Store='Simulated';Result='Passed'}
