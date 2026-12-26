#requires -Version 5.1
# Parse the real policy logic. Never run its launcher, CIM queries, prompts or registry adapter.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$script:checks=0
function Assert-Case([bool]$Success,[string]$Label){
    if(!$Success){throw "Policy test failed: $Label"}
    $script:checks++
}
foreach($item in 'Probe.ps1','PolicyCore.ps1','Policy.ps1'){
    $tokens=$null;$errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path (Join-Path $PSScriptRoot 'Payload\WidgetFix') $item),[ref]$tokens,[ref]$errors)
    if($errors){throw $errors[0].Message}
    foreach($fn in $ast.FindAll({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){
        if($fn.Name -in 'Get-WidgetImage','Get-WidgetArguments','Read-WidgetDword','Get-WidgetPair','Invoke-WidgetPolicy','Test-PolicyBuild','Get-EdgeDefaults','Get-EdgePolicyMask','Set-EdgeDefaults','Restore-EdgeDefaults'){
            if($fn.Extent.Text -match 'Registry\]::|Get-CimInstance|Start-Process|Add-Type|::RootElement|MessageBox'){throw 'Unexpected OS dependency'}
            . ([scriptblock]::Create($fn.Extent.Text))
        }
        if($fn.Name -eq 'Initialize-WidgetTransaction'){
            # Compile the production adapter to catch unsupported syntax on Windows PowerShell 5.1.
            # No transaction is opened. Only simulated objects are instantiated below.
            $csharp=$fn.Body.Find({param($node) $node -is [Management.Automation.Language.StringConstantExpressionAst] -and $node.Value -like '*public sealed class FahaWidgetTransaction*'},$false)
            if(!$csharp){throw 'No transaction adapter found'}
            Add-Type -TypeDefinition $csharp.Value
        }
    }
}
foreach($v in '1.4.1'){
    Assert-Case ((Get-WidgetImage "FahaOS.Personal.$v" $v) -ceq "FahaOS.Personal.$v") "accept matching $v"
}
foreach($bad in '1.3.3','1.3.5',''){
    $refused=$false
    try{$null=Get-WidgetImage 'FahaOS.Personal.1.3.4' $bad}catch{$refused=$true}
    Assert-Case $refused "reject inconsistent install marker $bad"
}
$path='C:\Program Files\FahaOS\Personal\WidgetFix\Policy.ps1'
foreach($action in 'Disable','Restore'){
    $cmd=[IO.File]::ReadAllText((Join-Path (Join-Path $PSScriptRoot '..\WidgetFix') "$action-WidgetsFeature.cmd"))
    Assert-Case ($cmd.Contains('-File "%~dp0Policy.ps1" -Mode '+$action) -and $cmd.Contains('exit /b %rc%') -and $cmd -notmatch '(-Command|RunAs|Start-Process)') "$action CMD quoting and exit"
    $line=Get-WidgetArguments $path $action
    Assert-Case ($line -ceq ('-NoLogo -NoProfile -STA -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$path+'" -Mode '+$action+' -Elevated')) "$action elevation quoting"
}
function New-FakeKey($Name,$Data){
    $key=[pscustomobject]@{Name=$Name;Data=$Data;Kind='DWord';Other=777}
    $key | Add-Member ScriptMethod GetValueNames {if($null -ne $this.Data){$this.Name};'Unrelated'}
    $key | Add-Member ScriptMethod GetValueKind {param($name) if($name -cne $this.Name){throw 'Unknown query'};return $this.Kind}
    $key | Add-Member ScriptMethod GetValue {param($name,$default) if($name -cne $this.Name){throw 'Unknown query'};return $this.Data}
    $key | Add-Member ScriptMethod SetValue {
        param($name,$data,$kind)
        if($name -cne $this.Name -or $kind -ne [Microsoft.Win32.RegistryValueKind]::DWord -or $null -ne $this.Data){throw 'Invalid write'}
        if($script:case -eq 'FailSecond' -and $name -eq 'WidgetsPolicyOwned'){throw 'simulated second write failure'}
        if($script:case -ne 'StagedMismatch'){$this.Data=$data}
    }
    $key | Add-Member ScriptMethod DeleteValue {
        param($name,$required)
        if($name -cne $this.Name -or !$required -or $null -eq $this.Data){throw 'Invalid delete'}
        if($script:case -eq 'FailSecond' -and $name -eq 'WidgetsPolicyOwned'){throw 'simulated second delete failure'}
        $this.Data=$null
    }
    return $key
}
function Read-WidgetPair {
    if($script:committed -and $script:case -eq 'FinalMismatch'){return 'Conflict'}
    return Get-WidgetPair $script:key $script:mark
}
function Test-WidgetPolicyManaged {
    return $script:case -eq 'Managed' -or ($script:asked -and $script:case -eq 'ManagedLater')
}
function Request-WidgetPolicy($Action) {
    $script:asked=$true
    if($script:case -eq 'ChangedLater'){$script:key.Data=1}
    return $script:case -ne 'Cancel'
}
function New-WidgetTransaction {
    $script:started=$true
    $tx=[pscustomobject]@{Policy=(New-FakeKey $script:key.Name $script:key.Data);Owner=(New-FakeKey $script:mark.Name $script:mark.Data)}
    $tx | Add-Member ScriptMethod Commit {
        if($script:case -eq 'CommitFailed'){throw 'simulated commit failure'}
        $script:key.Data=$this.Policy.Data
        $script:mark.Data=$this.Owner.Data
        $script:committed=$true
    }
    $tx | Add-Member ScriptMethod Dispose {$script:disposed=$true}
    return $tx
}
function Test-WidgetCase($Action,$CaseName,$Value,$Marker,$Expected,$NewValue,$NewMarker,[bool]$Ask=$false,[bool]$Commit=$false){
    $script:case=$CaseName
    $script:key=New-FakeKey AllowNewsAndInterests $Value
    $script:mark=New-FakeKey WidgetsPolicyOwned $Marker
    if($CaseName -eq 'WrongType'){$script:key.Kind='String'}
    if($CaseName -eq 'WrongOwnerType'){$script:mark.Kind='String'}
    $script:asked=$false;$script:committed=$false;$script:started=$false;$script:disposed=$false
    try{$result=Invoke-WidgetPolicy $Action}catch{
        if($Expected -ne 'Error'){throw}
        $result='Error'
    }
    $unchanged=$script:key.Other -eq 777 -and $script:mark.Other -eq 777
    Assert-Case ($result -ceq $Expected -and $script:key.Data -eq $NewValue -and $script:mark.Data -eq $NewMarker -and
        $script:asked -eq $Ask -and $script:committed -eq $Commit -and $script:disposed -eq $script:started -and $unchanged) "$Action $CaseName result=$result / asked=$script:asked / committed=$script:committed"
}
Test-WidgetCase Disable Write $null $null 0 0 1 $true $true
Test-WidgetCase Restore Write 0 1 0 $null $null $true $true
Test-WidgetCase Disable Already 0 1 0 0 1
Test-WidgetCase Restore Already $null $null 0 $null $null
foreach($action in 'Disable','Restore'){
    Test-WidgetCase $action ForeignOn 1 $null 4 1 $null
    Test-WidgetCase $action ForeignOff 0 $null 4 0 $null
    Test-WidgetCase $action StaleMarker $null 1 4 $null 1
    Test-WidgetCase $action UnexpectedMarker 0 2 4 0 2
    Test-WidgetCase $action Overwritten 1 1 4 1 1
    Test-WidgetCase $action WrongType 0 1 Error 0 1
    Test-WidgetCase $action WrongOwnerType 0 1 Error 0 1
    if($action -eq 'Disable'){$v=$null;$m=$null;$after=0;$stamp=1}
    else{$v=0;$m=1;$after=$null;$stamp=$null}
    Test-WidgetCase $action Managed $v $m 2 $v $m
    Test-WidgetCase $action Cancel $v $m 3 $v $m $true
    Test-WidgetCase $action ManagedLater $v $m 2 $v $m $true
    Test-WidgetCase $action ChangedLater $v $m 4 1 $m $true
    Test-WidgetCase $action FailSecond $v $m Error $v $m $true
    Test-WidgetCase $action CommitFailed $v $m Error $v $m $true
    Test-WidgetCase $action FinalMismatch $v $m Error $after $stamp $true $true
}
Test-WidgetCase Disable StagedMismatch $null $null Error $null $null $true
foreach($mode in 'Disable','Restore','RestoreEdge'){
    Assert-Case (Test-PolicyBuild 'Professional' '26H2' '26300' $mode) "$mode target OS"
    Assert-Case ((Test-PolicyBuild 'Professional' '27H2' '28000' $mode) -eq ($mode -ne 'Disable')) "$mode future OS"
    Assert-Case (!(Test-PolicyBuild 'Professional' '27H2' 'unknown' $mode)) "$mode unknown build"
    Assert-Case (!(Test-PolicyBuild 'Professional' '25H2' '26200' $mode)) "$mode downgrade"
    Assert-Case (!(Test-PolicyBuild 'Education' '27H2' '28000' $mode)) "$mode changed edition"
}
function New-EdgeKey([hashtable]$Values){
    $key=[pscustomobject]@{Values=$Values}
    $key | Add-Member ScriptMethod GetValueNames {return @($this.Values.Keys)}
    $key | Add-Member ScriptMethod GetValueKind {param($name) if($this.Values[$name] -is [int]){return 'DWord'};return 'String'}
    $key | Add-Member ScriptMethod GetValue {param($name,$fallback) return $this.Values[$name]}
    $key | Add-Member ScriptMethod SetValue {param($name,$value,$kind) if($this.Values.ContainsKey($name)){throw 'Overwrite'};$this.Values[$name]=$value}
    $key | Add-Member ScriptMethod DeleteValue {param($name,$required) if(!$this.Values.ContainsKey($name)){throw 'Missing'};$this.Values.Remove($name)}
    return $key
}
function Record($name,$status,$detail){$script:logged[$name]=$status}
function Read-EdgePolicyMask([int]$Removed=0){return Get-EdgePolicyMask (New-EdgeKey $script:edge) (New-EdgeKey $script:owner)}
function New-EdgeTransaction {
    $tx=[pscustomobject]@{Policy=(New-EdgeKey $script:edge.Clone());Owner=(New-EdgeKey $script:owner.Clone())}
    $tx|Add-Member ScriptMethod Commit {
        if($script:case -eq 'CommitFailed'){throw 'simulated failure'}
        $script:edge=$this.Policy.Values;$script:owner=$this.Owner.Values;$script:committed=$true
    }
    $tx|Add-Member ScriptMethod Dispose {$script:disposed=$true}
    return $tx
}
function Request-WidgetPolicy($Action) {
    if($Action -cne 'RestoreEdge'){throw 'Unexpected action'}
    $script:asked=$true
    if($script:case -eq 'ChangedLater'){$script:edge.NewTabPageContentEnabled=1}
    return $script:case -ne 'Cancel'
}
foreach($scenario in 'Success','Managed','ManagedLater','Cancel','ChangedLater','CommitFailed','WrongType','WrongOwner','MissingOwner','MissingPolicy'){
    $script:edge=@{HubsSidebarEnabled=0;Other=777};$script:owner=@{WidgetsPolicyOwned=1};$script:logged=@{}
    $script:asked=$false;$script:committed=$false;$script:disposed=$false
    $script:case='Install'
    Set-EdgeDefaults
    Assert-Case ($committed -and $disposed -and $owner.EdgePolicyOwned141 -eq 14 -and $logged.HubsSidebarEnabled -eq 'SkippedExistingPolicy' -and $logged.NewTabPageContentEnabled -eq 'Verified') 'install claims only missing value'
    Assert-Case ($edge.AutoImportAtFirstRun -eq 4 -and $edge.HideFirstRunExperience -eq 1) 'first run without automatic import'
    $script:case=$scenario
    $script:committed=$false
    $expected=4
    switch($case){
        Success {$expected=0}
        Managed {$expected=2}
        ManagedLater {$expected=2}
        Cancel {$expected=3}
        WrongType {$script:edge.NewTabPageContentEnabled='0';$expected='Error'}
        WrongOwner {$script:owner.EdgePolicyOwned141=55}
        MissingOwner {$script:owner.Remove('EdgePolicyOwned141');$expected=0}
        MissingPolicy {$script:edge.Remove('NewTabPageContentEnabled')}
        CommitFailed {$expected='Error'}
    }
    try{$outcome=Restore-EdgeDefaults}catch{if($expected -ne 'Error'){throw};$outcome='Error'}
    Assert-Case ($outcome -ceq $expected -and $script:committed -eq ($case -eq 'Success') -and $edge.Other -eq 777 -and $edge.HubsSidebarEnabled -eq 0 -and $owner.WidgetsPolicyOwned -eq 1) "edge $case $outcome"
    if($case -eq 'Success'){Assert-Case (!$owner.ContainsKey('EdgePolicyOwned141') -and !$edge.ContainsKey('NewTabPageContentEnabled') -and !$edge.ContainsKey('AutoImportAtFirstRun') -and !$edge.ContainsKey('HideFirstRunExperience')) 'edge removed'}
}
foreach($value in 0,1,2,3,4,5){
    $script:edge=@{AutoImportAtFirstRun=$value};$script:owner=@{};$script:logged=@{}
    $script:case='Install'
    Set-EdgeDefaults
    Assert-Case ($edge.AutoImportAtFirstRun -eq $value -and $edge.ContainsKey('HideFirstRunExperience') -eq ($value -eq 4)) 'preserve first run consent'
    $script:case='Success'
    Assert-Case ((Restore-EdgeDefaults) -eq 0 -and $edge.Count -eq 1 -and $edge.AutoImportAtFirstRun -eq $value) 'retain existing import policy'
}
$script:edge=@{};$script:owner=@{};$script:logged=@{}
Set-EdgeDefaults
Assert-Case ($owner.EdgePolicyOwned141 -eq 15 -and $edge.Count -eq 4) 'clean install owns four settings'
$script:edge.HideFirstRunExperience=0
Assert-Case ((Restore-EdgeDefaults) -eq 4 -and $edge.Count -eq 4) 'preserve later first-run policy'
"PASS $script:checks widget and Edge policy checks on $($PSVersionTable.PSVersion) (simulated storage, no elevation)"
