#requires -Version 5.1
# Test the production decision functions in memory. Never import the International module,
# execute the native refresh, use a real RegistryKey or persist a user-operation record.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
class TestInputLanguage141 {
    [string]$LanguageTag
    [string[]]$InputMethodTips
    TestInputLanguage141([string]$tag){
        $this.LanguageTag=$tag
        if($tag -in 'zh-CN','zh-Hans-CN'){
            $this.InputMethodTips=@('0804:{81D4E9C9-1D3B-41BC-9E6C-4B40BF79E35E}{FA550B04-5AD7-411F-A5AC-CA038EC515D7}')
        }elseif($tag -eq 'en-US'){$this.InputMethodTips=@('0409:00000409')}
        else{$this.InputMethodTips=@('0411:00000411')}
    }
}
class TestInputStore141 {
    [string]$Name='MOCK_PROFILE'
    [hashtable]$Data=@{}
    [bool]$Exists=$true
    [bool]$IncorrectType=$false
    [int]$Writes=0
    [object]OpenSubKey([string]$path,[bool]$writable){
        if($path -cne 'Keyboard Layout\Toggle' -or $writable){throw 'Unexpected mock read'}
        if(!$this.Exists){return $null}
        return $this
    }
    [object]CreateSubKey([string]$path,[bool]$writable){
        if($path -cne 'Keyboard Layout\Toggle' -or !$writable){throw 'Unexpected mock write'}
        $this.Exists=$true
        return $this
    }
    [string[]]GetValueNames(){return [string[]]$this.Data.Keys}
    [object]GetValue([string]$name){return $this.Data[$name]}
    [Microsoft.Win32.RegistryValueKind]GetValueKind([string]$name){
        if($this.IncorrectType -and $name -eq 'Hotkey'){return [Microsoft.Win32.RegistryValueKind]::DWord}
        return [Microsoft.Win32.RegistryValueKind]::String
    }
    [void]SetValue([string]$name,[object]$value,[Microsoft.Win32.RegistryValueKind]$type){
        if($value -isnot [string] -or $type -ne 'String' -or $name -cnotin 'Language Hotkey','Hotkey','Layout Hotkey'){throw 'Unexpected mock value'}
        if($name -eq 'Hotkey'){$this.IncorrectType=$false}
        $this.Data[$name]=$value
        $this.Writes++
    }
    [void]DeleteValue([string]$name,[bool]$failOnMissing){$this.Data.Remove($name);$this.Writes++}
    [void]Flush(){}
    [void]Dispose(){}
}
$script:Checks=0
function Assert-Input141([bool]$ok,[string]$why){
    if(!$ok){throw "FAIL $why"}
    $script:Checks++
}
$script:Folder='MEMORY\FahaOS\Personal'
$script:Image='FahaOS.Personal.1.4.1'
$script:Owner='A'*64
function Join-MemoryInputPath($base,$name){return $base+'\'+$name}
function Assert-FahaPath($p){
    if($p -cnotin $script:Folder,($script:Folder+'\Input-User.json')){throw 'Not a memory profile'}
}
function Save-FahaDesktop($p,$record){
    Assert-FahaPath $p
    $script:History=ConvertTo-Json -InputObject $record -Compress -Depth 4
    $script:Saved+=@($record.Status)
}
function Get-TestInputList {
    $result=[System.Collections.Generic.List[TestInputLanguage141]]::new()
    foreach($item in $script:Languages){
        $lang=[TestInputLanguage141]::new($item.LanguageTag)
        $lang.InputMethodTips=$item.InputMethodTips.Clone()
        $result.Add($lang)
    }
    return ,$result
}
function Set-TestInputList([object]$LanguageList,[switch]$Force){
    if(!$Force -or $LanguageList -isnot [System.Collections.Generic.List[TestInputLanguage141]]){throw 'Expected typed list'}
    if(!$script:History){throw 'Missing original settings'}
    if($script:FailureAt -eq 'BeforeLanguage'){throw 'Simulated language failure'}
    $script:Updates++
    $script:Languages=$LanguageList
    if($script:FailureAt -eq 'AfterLanguage'){throw 'Simulated shortcut failure'}
}
function Get-TestInputOverride {return $script:Override}
function Invoke-TestInputRefresh {
    if($script:FailureAt -eq 'AfterKeys'){throw 'Simulated refresh failure'}
    $script:Reloads++
    return $true
}
function Reset-Input141([string]$Keys='113',[string[]]$Tags=@('zh-Hans-CN')){
    $script:Languages=[System.Collections.Generic.List[TestInputLanguage141]]::new()
    foreach($lang in $Tags){$script:Languages.Add($lang)}
    $script:RootKey=[TestInputStore141]::new()
    $script:FailureAt=''
    $script:History=''
    $script:Override=$null
    $script:Saved=@()
    $script:Updates=0
    $script:Reloads=0
    $switches='Language Hotkey','Hotkey','Layout Hotkey'
    for($i=0;$i -lt 3;$i++){
        if($Keys[$i] -ne '-'){$script:RootKey.Data[$switches[$i]]=$Keys.Substring($i,1)}
    }
}

# Extract only the four named definitions. A changed command, dynamic command, native
# method, new registry/file reference or unexpected type stops this test before import.
$source=Join-Path $PSScriptRoot 'Payload\Input.ps1'
$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($source,[ref]$null,[ref]$errors)
if($errors.Count){throw $errors}
$allow='Get-KeyboardShape','Read-InputSwitches','Set-InputSwitches','Invoke-ProfileKeyboard'
$calls=$allow+@('Join-MemoryInputPath','Assert-FahaPath','Get-TestInputList','Set-TestInputList','Get-TestInputOverride',
               'ConvertFrom-Json','Write-Output','Save-FahaDesktop','Invoke-TestInputRefresh')
$all=@($ast.EndBlock.Statements)
Assert-Input141 ($all.Count -eq 4) 'unexpected source definition count'
$parsed=@()
foreach($node in $all){
    Assert-Input141 ($node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -cin $allow) 'source definitions'
    $text=$node.Extent.Text
    if($node.Name -eq 'Set-InputSwitches'){
        $i=$text.IndexOf("if(!('Faha.Personal.KeyboardReload'")
        Assert-Input141 ($i -gt 0 -and $text.Contains('SPI(0x005B,0,IntPtr.Zero,0)')) 'refresh must be SPI_SETLANGTOGGLE'
        $text=$text.Substring(0,$i)+'return Invoke-TestInputRefresh }'
    }
    if($node.Name -eq 'Invoke-ProfileKeyboard'){
        $text=$text.Replace('HKEY_CURRENT_USER','MOCK_PROFILE').
            Replace("[Environment]::GetFolderPath('LocalApplicationData')","'MEMORY'").
            Replace('[Diagnostics.Process]::GetCurrentProcess().SessionId','1').
            Replace('$PSVersionTable.PSEdition',"'Desktop'").
            Replace('Join-Path','Join-MemoryInputPath').
            Replace('Get-WinUserLanguageList','Get-TestInputList').
            Replace('Set-WinUserLanguageList','Set-TestInputList').
            Replace('Get-WinDefaultInputMethodOverride','Get-TestInputOverride').
            Replace('[IO.File]::Exists($path)','[bool]$script:History').
            Replace('[IO.FileInfo]::new($path).Length','$script:History.Length').
            Replace('[IO.File]::ReadAllText($path)','$script:History')
        $text=$text -replace '(?m)^\s*Import-Module [^\r\n]*International\.psd1[^\r\n]*',''
    }
    if($text -match 'KeyboardReload|user32|Add-Type|Import-Module|Registry\]|HKCU|HKEY_CURRENT_USER|WinUserLanguageList|InputMethodOverride|GetFolderPath|IO\.File|SystemParametersInfo|DllImport'){throw 'OS access denied'}
    $checked=[Management.Automation.Language.Parser]::ParseInput($text,[ref]$null,[ref]$errors)
    if($errors.Count){throw $errors}
    foreach($part in $checked.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)){
        if($part.GetCommandName() -cnotin $calls -or $part.Redirections.Count -or $part.InvocationOperator -ne 'Unknown'){throw "Unexpected command $($part.Extent.Text)"}
    }
    foreach($part in $checked.FindAll({param($n) $n -is [Management.Automation.Language.TypeExpressionAst] -or $n -is [Management.Automation.Language.TypeConstraintAst]},$true)){
        if($part.TypeName.FullName -notin 'string','bool','void','pscustomobject','ordered','Microsoft.Win32.RegistryValueKind'){throw "Unexpected type $($part.Extent.Text)"}
    }
    $parsed+=@($checked.GetScriptBlock())
}
foreach($def in $parsed){. $def}

function Test-Keyboard141([string]$Stage,[string]$Result){
    $msg=@(Invoke-ProfileKeyboard $Stage $script:Folder $script:Owner) -join ' '
    $record=$script:History|ConvertFrom-Json
    Assert-Input141 ($record.Status -ceq $Result) "$Stage expected $Result, received $($record.Status) for $($record.Before) with $($record.Keys) $msg"
    Assert-Input141 ($record.AccountTag -ceq $script:Owner -and $record.Image -ceq $script:Image) "$Stage ownership"
}
# Smoke test the adapter and a complete first sign-in before the other cases.
Reset-Input141 '113'
Assert-Input141 ((Read-InputSwitches) -ceq '113') 'read three separate switches'
Test-Keyboard141 User Applied
Assert-Input141 ((Get-KeyboardShape $script:Languages) -eq 'Pair' -and $script:Updates -eq 1) 'append US only once'
Assert-Input141 (($script:Saved -join ',') -ceq 'Prepared,Applied') 'history before writes'
Assert-Input141 ((Read-InputSwitches) -ceq '223' -and $script:Reloads -eq 1) 'Ctrl+Shift and no layout toggle'
Test-Keyboard141 User Applied
Assert-Input141 ($script:Updates -eq 1 -and $script:RootKey.Writes -eq 3) 'no replay'
Test-Keyboard141 Undo Restored
Assert-Input141 ((Read-InputSwitches) -ceq '113' -and (Get-KeyboardShape $script:Languages) -eq 'Pinyin') 'undo on pristine state'
Test-Keyboard141 Undo Restored
Assert-Input141 ($script:Updates -eq 2 -and $script:Reloads -eq 2) 'no repeated undo'

foreach($keys in '---','1--','-1-','11-','113','112','223'){
    foreach($mode in 'User','Enroll'){
        Reset-Input141 $keys @('zh-CN')
        if($keys -eq '---'){$script:RootKey.Exists=$false}
        Test-Keyboard141 $mode Applied
        Assert-Input141 ($script:Languages.Count -eq 2 -and $script:Languages[0].LanguageTag -ceq 'zh-CN' -and $script:Languages[1].LanguageTag -ceq 'en-US') 'ordering, canonical zh-CN alias'
        Assert-Input141 ((Read-InputSwitches) -ceq '223') 'pair switches'
        Test-Keyboard141 Undo Restored
        Assert-Input141 ($script:Languages.Count -eq 1 -and (Read-InputSwitches) -ceq $keys) 'restore including missing values'
    }
}
Reset-Input141 '223' @('zh-Hans-CN','en-US')
Test-Keyboard141 User AlreadySet
Test-Keyboard141 Undo AlreadySet
Assert-Input141 (!$script:Updates -and !$script:RootKey.Writes -and !$script:Reloads) 'do not claim an existing exact match'
Reset-Input141 '113' @('zh-Hans-CN','en-US')
Test-Keyboard141 User Applied
Test-Keyboard141 Undo Restored
Assert-Input141 (!$script:Updates -and $script:Languages.Count -eq 2 -and (Read-InputSwitches) -ceq '113') 'do not remove prior English'
foreach($case in 'another','order','extraTip','foreignUS','override','optInCustom'){
    Reset-Input141
    switch($case){
        'another' {$script:Languages.Add('en-US');$script:Languages.Add('ja-JP')}
        'order' {Reset-Input141 '113' @('en-US','zh-Hans-CN')}
        'extraTip' {$script:Languages[0].InputMethodTips+=@('0804:00000804')}
        'foreignUS' {$script:Languages.Add('en-US');$script:Languages[1].InputMethodTips=@('0409:00010409')}
        'override' {$script:Override='0409:00000409'}
        'optInCustom' {Reset-Input141 '333'}
    }
    $mode=if($case -eq 'optInCustom'){'Enroll'}else{'User'}
    Write-Verbose "Case $case, initial shape $(Get-KeyboardShape $script:Languages), initial keys $(Read-InputSwitches)"
    Test-Keyboard141 $mode KeptExisting
    Assert-Input141 (!$script:Updates -and !$script:RootKey.Writes -and !$script:Reloads) "preserve $case"
}
foreach($case in 'switch','layout','override','owner','wrongImage','badOriginal'){
    Reset-Input141
    Test-Keyboard141 User Applied
    switch($case){
        'switch' {$script:RootKey.Data['Hotkey']='3'}
        'layout' {$script:Languages.Add('ja-JP')}
        'override' {$script:Override='0409:00000409'}
        'owner' {$script:History=$script:History.Replace($script:Owner,('B'*64))}
        'wrongImage' {$script:History=$script:History.Replace($script:Image,'old')}
        'badOriginal' {$script:History=$script:History.Replace('113','abc')}
    }
    $before=$script:History
    $null=Invoke-ProfileKeyboard Undo $script:Folder $script:Owner
    Assert-Input141 ($before -ceq $script:History -and $script:Updates -eq 1 -and $script:RootKey.Writes -eq 3 -and $script:Reloads -eq 1) "do not overwrite later changes $case"
}
foreach($mode in 'User','Enroll'){
    foreach($k in '333','313','211','1-3'){
        Reset-Input141 $k
        Test-Keyboard141 $mode KeptExisting
        Assert-Input141 (!$script:Updates -and !$script:RootKey.Writes -and (Read-InputSwitches) -ceq $k) "preserve $mode custom switches $k"
    }
}
foreach($point in 'BeforeLanguage','AfterLanguage','AfterKeys'){
    Reset-Input141
    $script:FailureAt=$point
    Test-Keyboard141 User Prepared
    $script:FailureAt=''
    if($point -eq 'BeforeLanguage'){
        Test-Keyboard141 Undo Prepared
        Assert-Input141 (!$script:Updates -and !$script:RootKey.Writes) 'nothing to restore before first mutation'
        continue
    }
    $want=if($point -eq 'AfterLanguage'){'113'}else{'223'}
    Assert-Input141 ($script:Languages.Count -eq 2 -and (Read-InputSwitches) -ceq $want) "checkpoint $point"
    Test-Keyboard141 Undo Restored
    Assert-Input141 ((Get-KeyboardShape $script:Languages) -eq 'Pinyin' -and (Read-InputSwitches) -ceq '113') "restored $point"
}
Reset-Input141 '112' @('zh-Hans-CN','en-US')
$script:FailureAt='AfterKeys'
Test-Keyboard141 User Prepared
$script:FailureAt=''
Test-Keyboard141 Undo Restored
Assert-Input141 (!$script:Updates -and $script:Languages.Count -eq 2 -and (Read-InputSwitches) -ceq '112') 'keep pre-existing pair on interrupted undo'
Reset-Input141
$script:FailureAt='AfterLanguage'
Test-Keyboard141 User Prepared
$script:FailureAt=''
$script:RootKey.Data['Hotkey']='3'
Test-Keyboard141 Undo Prepared
Assert-Input141 ($script:Updates -eq 1 -and !$script:RootKey.Writes -and (Read-InputSwitches) -ceq '133') 'partial apply followed by user edit'
Reset-Input141
$null=Invoke-ProfileKeyboard Default $script:Folder $script:Owner
$null=Invoke-ProfileKeyboard User 'untrusted' $script:Owner
$null=Invoke-ProfileKeyboard User $script:Folder 'invalid'
$null=Invoke-ProfileKeyboard Undo $script:Folder $script:Owner
Assert-Input141 (!$script:History -and !$script:Updates -and !$script:RootKey.Writes -and !$script:Reloads) 'reject invalid context or undo with no history'
# Check both malformed registry variants and report all failures together.
$defects=@()
foreach($case in 'badSwitch','badType'){
    Reset-Input141
    if($case -eq 'badSwitch'){$script:RootKey.Data['Hotkey']='x'}
    else{$script:RootKey.IncorrectType=$true;$script:RootKey.Data['Hotkey']=1}
    $initial=Read-InputSwitches
    $null=Invoke-ProfileKeyboard User $script:Folder $script:Owner
    $record=$script:History|ConvertFrom-Json
    if($initial -cne 'Custom' -or $record.Status -cne 'KeptExisting' -or $script:Updates -or $script:RootKey.Writes -or $script:Reloads){
        $defects+="${case}: initial=[$initial], status=$($record.Status), switches written=$($script:RootKey.Writes)"
    }
}
if($defects.Count){throw ("$($script:Checks) checks passed; malformed setting regression: "+($defects -join '; '))}
$script:Checks+=2
Write-Output ("PASS: {0} isolated input checks, PowerShell {1}. No real registry, international cmdlets, file history or SPI." -f $script:Checks,$PSVersionTable.PSVersion)
