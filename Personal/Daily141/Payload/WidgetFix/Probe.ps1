#requires -Version 5.1
# Read-only helpers for installed personal editions. All paths are fixed.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$script:widgetId='SystemSettings_DesktopTaskbar_Da'
$script:widgetName='小组件'
$script:widgetKey='Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$script:widgetProfile='1A403777802B2C2AB518EBD9C65B9F82B1C1F02BF82AC380BB2ABDAE447DE689'
function Get-WidgetImage([string]$Identity,[string]$Ready){
    if($Ready -cne '1.4.1' -or $Identity -cne ('FahaOS.Personal.'+$Ready)){
        throw '未识别相互匹配的 FahaOS 自用版安装标记与系统阶段记录。'
    }
    return $Identity
}

function Read-WidgetFile([string]$Path) {
    $file=[IO.FileInfo]::new($Path)
    if(!$file.Exists -or $file.Length -gt 128KB -or $file.Attributes -band [IO.FileAttributes]::ReparsePoint){throw "缺少可信文件 $($file.Name)"}
    for($dir=$file.Directory;$dir;$dir=$dir.Parent){
        if($dir.Attributes -band [IO.FileAttributes]::ReparsePoint){throw '不支持重定向的配置目录。'}
    }
    return [IO.File]::ReadAllText($Path,[Text.Encoding]::UTF8)
}
function Read-WidgetValue($Root,[string]$Path,[string]$Name) {
    $key=$Root.OpenSubKey($Path,$false)
    if(!$key){return $null}
    try{return $key.GetValue($Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)}
    finally{$key.Dispose()}
}
function Read-WidgetRegistry {
    $value=Read-WidgetValue ([Microsoft.Win32.Registry]::CurrentUser) $script:widgetKey 'TaskbarDa'
    if($null -eq $value){return 'Absent'}
    if($value -is [int] -and $value -in 0,1){return "DWORD $value"}
    return 'Unexpected'
}
function Assert-WidgetInstall {
    $who=[Security.Principal.WindowsIdentity]::GetCurrent()
    try{
        if(!$([Environment]::Is64BitProcess) -or $PSVersionTable.PSEdition -ne 'Desktop' -or $who.IsSystem -or
           $who.IsAnonymous -or $who.User.Value -notmatch '^S-1-5-21-' -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0){
            throw '请使用自用版的登录账户在当前桌面运行。'
        }
        $account=$who.User.Value
    }finally{$who.Dispose()}
    $base=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'FahaOS\Personal'
    $image=Get-WidgetImage (Read-WidgetFile (Join-Path $base 'Personal.id')).Trim() (Read-WidgetFile (Join-Path $base 'Logs\Specialize.ready')).Trim()
    $os='Software\Microsoft\Windows NT\CurrentVersion'
    $machine=[Microsoft.Win32.Registry]::LocalMachine
    if((Read-WidgetValue $machine $os 'EditionID') -ne 'Professional' -or (Read-WidgetValue $machine $os 'CurrentBuild') -ne '26300' -or
       (Read-WidgetValue $machine $os 'DisplayVersion') -ne '26H2'){throw '只适用于目标 26H2 专业版。'}
    $id=Read-WidgetValue ([Microsoft.Win32.Registry]::CurrentUser) 'Software\FahaOS\Personal' 'DefaultProfileId'
    if($id -isnot [string] -or $id -cnotmatch '^[a-f0-9]{32}$'){throw '当前用户未继承此模板。'}
    $local=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'FahaOS\Personal'
    $template=Read-WidgetFile (Join-Path $base 'Logs\Desktop-Default.json')|ConvertFrom-Json
    $record=Read-WidgetFile (Join-Path $local 'Desktop-User.json')|ConvertFrom-Json
    if($template.Stage -cne 'Default' -or $record.Stage -cne 'User'){throw '未识别本账户新装记录。'}
    if($image -ceq 'FahaOS.Personal.1.4.1'){
        $alg=[Security.Cryptography.SHA256]::Create()
        try{$owner=[BitConverter]::ToString($alg.ComputeHash([Text.Encoding]::UTF8.GetBytes($id+'|'+$account))).Replace('-','')}finally{$alg.Dispose()}
        if($record.AccountTag -cne $owner){throw '本地记录不属于当前账户。'}
    }
    foreach($log in $template,$record){
        if($log.Image -cne $image -or $log.TemplateId -cne $id -or $log.Profile -cne $script:widgetProfile -or
            $log.Status -cnotin 'Recorded','Review'){throw '新装模板、当前账户或设置状态不匹配。'}
        $target=@($log.Items|Where-Object {$_.Id -ceq 'WIDGETS' -and $_.Slot -ceq 'WIDGETS'})
        if($target.Count -ne 1 -or $target[0].Target -cne '隐藏'){throw '此配置未指定隐藏小组件。'}
        if($image -ceq 'FahaOS.Personal.1.4.1' -and $target[0].Result -cne 'Manual'){throw '小组件核对记录不符。'}
    }
}
function Open-WidgetPage {
    Start-Process -FilePath 'ms-settings:taskbar'
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
}
function Get-WidgetNodes {
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $trusted=@{}
    $frames=@{}
    $win=[Environment]::GetFolderPath('Windows')
    foreach($p in @(Get-Process -Name SystemSettings,ApplicationFrameHost -ErrorAction SilentlyContinue)){
        if($p.SessionId -ne $session){continue}
        if($p.Path -ieq (Join-Path $win 'ImmersiveControlPanel\SystemSettings.exe')){$trusted[$p.Id]=$true}
        if($p.Path -ieq (Join-Path $win 'System32\ApplicationFrameHost.exe')){$frames[$p.Id]=$true}
    }
    $uia=[System.Windows.Automation.AutomationElement]
    $root=$uia::RootElement
    $windows=$root.FindAll([System.Windows.Automation.TreeScope]::Children,[System.Windows.Automation.Condition]::TrueCondition)
    $criteria=[System.Windows.Automation.OrCondition]::new([System.Windows.Automation.Condition[]]@(
        [System.Windows.Automation.PropertyCondition]::new($uia::IsTogglePatternAvailableProperty,$true)
        [System.Windows.Automation.PropertyCondition]::new($uia::AutomationIdProperty,$script:widgetId)
        [System.Windows.Automation.PropertyCondition]::new($uia::NameProperty,$script:widgetName)
    ))
    foreach($window in $windows){
        $w=$window.Current
        if(!$trusted.ContainsKey($w.ProcessId) -and !($frames.ContainsKey($w.ProcessId) -and $w.Name -ceq '设置')){continue}
        $elements=$window.FindAll([System.Windows.Automation.TreeScope]::Descendants,$criteria)
        foreach($element in $elements){
            $item=$element.Current
            if(!$trusted.ContainsKey($item.ProcessId)){continue}
            $pattern=$null
            $state='None'
            if($element.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern,[ref]$pattern)){
                $state=$pattern.Current.ToggleState.ToString()
            }
            $ancestor=[System.Windows.Automation.TreeWalker]::RawViewWalker.GetParent($element)
            $parentId=if($ancestor){$ancestor.Current.AutomationId}else{''}
            [pscustomobject]@{
                Id=$item.AutomationId;Name=$item.Name;Type=$item.ControlType.ProgrammaticName;Class=$item.ClassName
                Enabled=$item.IsEnabled;Offscreen=$item.IsOffscreen;State=$state;Parent=$parentId
                ProcessId=$item.ProcessId;RuntimeId=($element.GetRuntimeId() -join '.');Element=$element;Pattern=$pattern
            }
        }
    }
}
function Wait-WidgetNodes {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $result=@()
    do{
        Start-Sleep -Milliseconds 600
        try{$result=@(Get-WidgetNodes)}
        catch [System.Windows.Automation.ElementNotAvailableException]{$result=@();continue}
        if(@($result|Where-Object {$_.Name -like '*小组件*' -or $_.Id -like '*DesktopTaskbar_Da*'}).Count){break}
    }while($watch.Elapsed.TotalSeconds -lt 15)
    $result
}
