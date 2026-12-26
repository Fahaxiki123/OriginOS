#requires -Version 5.1
# FahaOS 1.4.1 自用新装。此入口不读取脚本参数以外的命令，不安装扩展，不接管策略。
[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('Default','User','Enroll','Undo')][string]$Stage)
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$script:Image='FahaOS.Personal.1.4.1'
$script:Digest='1A403777802B2C2AB518EBD9C65B9F82B1C1F02BF82AC380BB2ABDAE447DE689'
$script:Marker='Software\FahaOS\Personal'
$script:MarkerName='DefaultProfileId'

function Assert-FahaPath([string]$Path) {
    if($Path -notmatch '^[a-zA-Z]:\\' -or [IO.DriveInfo]::new($Path.Substring(0,3)).DriveType -ne 'Fixed'){throw '需要本地固定磁盘。'}
    for($item=[IO.FileInfo]::new($Path);$item;){
        $flags=[IO.File]::GetAttributes($item.FullName)
        if(($flags -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw '不使用重定向路径。'}
        $item=if($item -is [IO.FileInfo]){$item.Directory}else{$item.Parent}
    }
}
function Read-FahaPreferences([string]$Path) {
    Assert-FahaPath $Path
    $inputData=[IO.File]::ReadAllBytes($Path)
    $alg=[Security.Cryptography.SHA256]::Create()
    try{$actual=[BitConverter]::ToString($alg.ComputeHash($inputData)).Replace('-','')}finally{$alg.Dispose()}
    if($actual -cne $script:Digest){throw '自用配置与本次发行审核记录不符。'}
    $profile=[Text.Encoding]::UTF8.GetString($inputData)|ConvertFrom-Json
    if($profile.schema -cne 'FahaOS.profile.1.4' -or $profile.items.Count -ne 48){throw '自用配置版本或数量不符。'}
    $map=@{}
    foreach($item in $profile.items){
        if($map.ContainsKey($item.id)){throw '重复的偏好编号。'}
        $map[$item.id]=$item
    }
    return $map
}
function New-FahaField([string]$Id,[string]$Path,[string]$ValueName,[int]$Target,[string]$Slot=$Id,[string]$Kind='DWord'){
    [pscustomobject]@{Id=$Id;Slot=$Slot;Path=$Path;ValueName=$ValueName;Target=$Target;Kind=$Kind}
}
function Get-FahaFields {
    $current='Software\Microsoft\Windows\CurrentVersion'
    $adv="$current\Explorer\Advanced"
    $icons="$current\Explorer\HideDesktopIcons\NewStartPanel"
    $theme="$current\Themes\Personalize"
    $content="$current\ContentDeliveryManager"
    $clip='Software\Microsoft\Clipboard'
    # 先配置高频桌面项目。任务栏用小写 L 结尾的 TaskbarAl。
    New-FahaField ALIGN $adv TaskbarAl 0
    New-FahaField EXT $adv HideFileExt 0
    New-FahaField OPEN $adv LaunchTo 1
    New-FahaField COMPACT $adv UseCompactMode 1
    New-FahaField FULLPATH "$current\Explorer\CabinetState" FullPath 1
    New-FahaField PROVIDER $adv ShowSyncProviderNotifications 0
    New-FahaField D07 $theme SystemUsesLightTheme 1 D07.System
    New-FahaField D07 $theme AppsUseLightTheme 1 D07.Apps
    New-FahaField D02 $adv HideIcons 0 D02.Visible
    New-FahaField D02 $icons '{20D04FE0-3AEA-1069-A2D8-08002B30309D}' 0 D02.Computer
    New-FahaField D02 $icons '{645FF040-5081-101B-9F08-00AA002F954E}' 0 D02.Bin
    New-FahaField D02 $icons '{2cc5ca98-6485-489a-920e-b3e88a6ccce3}' 1 D02.Spotlight
    # 仅当前用户的两个空默认值。绝不设置 DLL、改权限或替换外壳文件。
    New-FahaField D01 'Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' '' 0 D01.Legacy Empty
    New-FahaField D01 'Software\Classes\CLSID\{51668040-5e31-4023-bbe3-149163bd80f1}\InprocServer32' '' 0 D01.Updated Empty
    New-FahaField SEARCH "$current\Search" SearchboxTaskbarMode 1
    # Keep a visible audit slot without registering a writable value.
    New-FahaField WIDGETS '' '' 0 WIDGETS Manual
    New-FahaField TASKVIEW $adv ShowTaskViewButton 0
    New-FahaField COPILOT $adv ShowCopilotButton 0
    New-FahaField PROMO $adv Start_IrisRecommendations 0
    New-FahaField RECENT $adv Start_TrackDocs 1
    New-FahaField NEWAPPS "$current\Start" ShowRecentList 1
    New-FahaField HIGHLIGHTS "$current\SearchSettings" IsDynamicSearchBoxEnabled 0
    New-FahaField WEBSEARCH 'Software\Policies\Microsoft\Windows\Explorer' DisableSearchBoxSuggestions 1
    New-FahaField LOCKSCREEN $content RotatingLockScreenEnabled 0 LOCKSCREEN.Spotlight
    New-FahaField LOCKSCREEN "$current\Lock Screen" SlideshowEnabled 0 LOCKSCREEN.Slideshow
    New-FahaField LOCKTIPS $content RotatingLockScreenOverlayEnabled 0
    New-FahaField TIPS $content 'SubscribedContent-338389Enabled' 0
    New-FahaField WELCOME $content 'SubscribedContent-310093Enabled' 0
    foreach($source in '338393','353694','353696'){
        New-FahaField SETTINGSADS $content "SubscribedContent-${source}Enabled" 0 "SETTINGSADS.$source"
    }
    # 先禁用同步。只在同步关闭且无策略限制时启用本机历史。
    New-FahaField CLIPSYNC $clip EnableCloudClipboard 0
    New-FahaField D06 $clip EnableClipboardHistory 1
    New-FahaField GAMEMODE 'Software\Microsoft\GameBar' AutoGameModeEnabled 1
    New-FahaField REPLAY "$current\GameDVR" HistoricalCaptureEnabled 0
    New-FahaField CAPTURE "$current\GameDVR" AppCaptureEnabled 1 CAPTURE.App
    New-FahaField CAPTURE 'System\GameConfigStore' GameDVR_Enabled 1 CAPTURE.DVR
    New-FahaField SHIFT 'Control Panel\Accessibility\StickyKeys' Flags 0 SHIFT Sticky
    New-FahaField FILTER 'Control Panel\Accessibility\Keyboard Response' Flags 0 FILTER Filter
    New-FahaField MOUSE 'Control Panel\Mouse' MouseSpeed 0 MOUSE Acceleration
    New-FahaField ADID "$current\AdvertisingInfo" Enabled 0
    New-FahaField TAILORED "$current\Privacy" TailoredExperiencesWithDiagnosticDataEnabled 0
}

function Test-FahaPolicy([string]$Id){
    $pol='Software\Policies\Microsoft\Windows'
    $exp='Software\Microsoft\Windows\CurrentVersion\Policies\Explorer'
    $rules=switch($Id){
        {$_ -in 'ALIGN','SEARCH','WIDGETS','TASKVIEW','COPILOT'} {"$exp|NoSetTaskbar";"$exp|TaskbarLockAll"}
        'TASKVIEW' {"$pol\Explorer|HideTaskViewButton"}
        'WIDGETS' {'Software\Policies\Microsoft\Dsh|AllowNewsAndInterests'}
        'COPILOT' {"$pol\WindowsCopilot|TurnOffWindowsCopilot"}
        'SEARCH' {"$pol\Windows Search|ConfigureSearchOnTaskbarMode"}
        {$_ -in 'EXT','OPEN','COMPACT','FULLPATH','PROVIDER'} {"$exp|NoFolderOptions";"$pol\Explorer|NoFolderOptions"}
        'D02' {"$exp|NoDesktop"}
        'D07' {"$pol\Personalization|NoChangingColor";"$pol\Personalization|NoChangingTheme"}
        'RECENT' {"$exp|NoRecentDocsHistory";"$exp|NoRecentDocsMenu"}
        'NEWAPPS' {"$pol\Explorer|HideRecentlyAddedApps";'Software\Microsoft\PolicyManager\current\device\Start|HideRecentlyAddedApps'}
        'HIGHLIGHTS' {"$pol\Windows Search|EnableDynamicContentInWSB"}
        'WEBSEARCH' {"$pol\Windows Search|ConnectedSearchUseWeb";"$pol\Windows Search|DisableWebSearch"}
        {$_ -in 'D06','CLIPSYNC'} {"$pol\System|AllowClipboardHistory";"$pol\System|AllowCrossDeviceClipboard"}
        {$_ -in 'TIPS','WELCOME','PROMO','LOCKSCREEN','LOCKTIPS','TAILORED','SETTINGSADS','PROVIDER'} {
            "$pol\CloudContent|DisableWindowsSpotlightFeatures";"$pol\CloudContent|DisableWindowsConsumerFeatures"
            "$pol\CloudContent|DisableTailoredExperiencesWithDiagnosticData";"$pol\Personalization|NoChangingLockScreen"
        }
        'ADID' {"$pol\AdvertisingInfo|DisabledByGroupPolicy"}
        {$_ -in 'GAMEMODE','CAPTURE','REPLAY'} {"$pol\GameDVR|AllowGameDVR"}
        {$_ -in 'SHIFT','FILTER'} {'Software\Microsoft\Windows\CurrentVersion\Policies\System|DisableAccessibility'}
        'MOUSE' {"$exp|NoControlPanel"}
    }
    foreach($rule in $rules){
        $path,$key=$rule.Split('|')
        foreach($store in @([Microsoft.Win32.Registry]::LocalMachine,$script:RootKey)){
            $node=$store.OpenSubKey($path,$false)
            if($node){try{if($node.GetValueNames() -contains $key){return $true}}finally{$node.Dispose()}}
        }
    }
    if($Id -eq 'WEBSEARCH'){
        $node=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$pol\Explorer",$false)
        if($node){try{if($node.GetValueNames() -contains 'DisableSearchBoxSuggestions'){return $true}}finally{$node.Dispose()}}
    }
    return $false
}

# 只保存缺失标记、受限整数、输入设备数字串和空字符串。任意既有字符串不得写入日志。
function Read-FahaCurrent($Field){
    $node=$script:RootKey.OpenSubKey($Field.Path,$false)
    if(!$node){
        if($Field.Kind -eq 'Empty'){
            $parent=$script:RootKey.OpenSubKey([IO.Path]::GetDirectoryName($Field.Path),$false)
            if($parent){$parent.Dispose();return 'Foreign'}
            return 'NoClass'
        }
        return 'Absent'
    }
    try{
        if($node.GetValueNames() -notcontains $Field.ValueName){
            if($Field.Kind -eq 'Empty'){return 'Foreign'}
            return 'Absent'
        }
        $kind=$node.GetValueKind($Field.ValueName)
        $raw=$node.GetValue($Field.ValueName,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if($kind -eq 'DWord' -and $Field.Kind -eq 'DWord' -and $raw -is [int] -and $raw -ge 0 -and $raw -le 3){return "D:$raw"}
        if($kind -eq 'String' -and $Field.Kind -eq 'Empty' -and $raw -ceq ''){return 'Blank'}
        if($kind -eq 'String' -and $Field.Kind -in 'Sticky','Filter' -and $raw -cmatch '^(0|[1-9][0-9]{0,3})$'){return "S:$raw"}
        if($kind -eq 'String' -and $Field.Kind -eq 'Acceleration' -and $raw -cin '0','1'){
            # Leave both acceleration thresholds, sensitivity and the raw-input path untouched.
            foreach($pair in @{'MouseThreshold1'='6';'MouseThreshold2'='10'}.GetEnumerator()){
                if($node.GetValueNames() -notcontains $pair.Key -or $node.GetValueKind($pair.Key) -ne 'String' -or
                    $node.GetValue($pair.Key,$null) -cne $pair.Value){return 'Foreign'}
            }
            return "S:$raw"
        }
        return 'Foreign'
    }finally{$node.Dispose()}
}
function Get-FahaTarget($Field,[string]$Value){
    if($Field.Kind -eq 'Manual'){return $null}
    if($Value -eq 'Foreign'){return $null}
    if($Field.Kind -eq 'Empty'){
        if($Value -in 'NoClass','Blank'){return 'Blank'}
        return $null
    }
    if($Field.Kind -eq 'Acceleration'){
        if($Value -cin 'S:0','S:1'){return 'S:0'}
        return $null
    }
    if($Field.Kind -in 'Sticky','Filter'){
        if(($Field.Kind -eq 'Sticky' -and $Value -cnotin 'S:510','S:506') -or
           ($Field.Kind -eq 'Filter' -and $Value -cnotin 'S:126','S:122')){return $null}
        # SKF_HOTKEYACTIVE and FKF_HOTKEYACTIVE are bit 2. Never change the feature enable flag.
        return 'S:'+([int]$Value.Substring(2) -band (-bnot 4))
    }
    if($Value -cnotmatch '^(Absent|D:[01])$' -and
        !($Field.Id -eq 'SEARCH' -and $Value -cmatch '^D:[23]$') -and
        !($Field.Id -eq 'OPEN' -and $Value -cmatch '^D:[23]$')){return $null}
    return 'D:'+$Field.Target
}

function Set-FahaCurrent($Field,[string]$From,[string]$To){
    if($Field.Kind -eq 'Manual'){throw '该项只允许通过系统设置页操作。'}
    if((Read-FahaCurrent $Field) -cne $From){return $false}
    if($To -eq 'NoClass'){
        # 只处理本工具新建且至今仍仅含那个空值的 InprocServer32。
        $path=[IO.Path]::GetDirectoryName($Field.Path)
        $parent=$script:RootKey.OpenSubKey($path,$true)
        if(!$parent){return $false}
        try{
            $node=$parent.OpenSubKey('InprocServer32',$false)
            if(!$node){return $false}
            try{
                if($node.ValueCount -ne 1 -or $node.SubKeyCount -ne 0 -or $node.GetValue('',$null) -cne '' -or
                    $parent.ValueCount -ne 0 -or $parent.SubKeyCount -ne 1){return $false}
            }finally{$node.Dispose()}
            $parent.DeleteSubKey('InprocServer32',$true)
        }finally{$parent.Dispose()}
        $cls=$script:RootKey.OpenSubKey($path,$false)
        if($cls){
            try{$empty=($cls.ValueCount -eq 0 -and $cls.SubKeyCount -eq 0)}finally{$cls.Dispose()}
            if($empty){$script:RootKey.DeleteSubKey($path,$true)}
        }
        return $true
    }
    $node=$script:RootKey.CreateSubKey($Field.Path,$true)
    try{
        switch -CaseSensitive ($To){
            'Absent' {$node.DeleteValue($Field.ValueName,$true)}
            'Blank' {$node.SetValue('','',[Microsoft.Win32.RegistryValueKind]::String)}
            {$_ -cmatch '^D:[0-3]$'} {$node.SetValue($Field.ValueName,[int]$To.Substring(2),[Microsoft.Win32.RegistryValueKind]::DWord)}
            {$_ -cmatch '^S:[0-9]{1,4}$'} {$node.SetValue($Field.ValueName,$To.Substring(2),[Microsoft.Win32.RegistryValueKind]::String)}
            default {throw '不支持的原值或目标类型。'}
        }
        $node.Flush()
    }finally{$node.Dispose()}
    return $true
}

function Save-FahaDesktop([string]$Path,$Record) {
    $temp=Join-Path ([IO.Path]::GetDirectoryName($Path)) ([guid]::NewGuid().ToString('N')+'.pending')
    $body=[Text.UTF8Encoding]::new($false).GetBytes(($Record|ConvertTo-Json -Depth 6 -Compress))
    $stream=[IO.File]::Open($temp,'CreateNew','Write','None')
    try{$stream.Write($body,0,$body.Length);$stream.Flush($true)}finally{$stream.Dispose()}
    if([IO.File]::Exists($Path)){
        Assert-FahaPath $Path
        [IO.File]::Replace($temp,$Path,[System.Management.Automation.Language.NullString]::Value)
    }else{[IO.File]::Move($temp,$Path)}
}
function Read-FahaDesktop([string]$Path,[string]$Kind) {
    Assert-FahaPath $Path
    $info=[IO.FileInfo]::new($Path)
    if($info.Length -gt 128KB){throw '记录大小异常。'}
    $record=[IO.File]::ReadAllText($Path,[Text.Encoding]::UTF8)|ConvertFrom-Json
    if($record.Stage -cne $Kind -or $record.Image -cne $script:Image -or $record.Profile -cne $script:Digest -or
       $record.TemplateId -cnotmatch '^[a-f0-9]{32}$' -or $record.Items.Count -ne $script:Fields.Count){throw '记录版本不符。'}
    if($record.Status -cnotin 'Prepared','Recorded','Review','Interrupted','Reverting','ReviewUndo','Restored'){throw '无法识别桌面记录状态。'}
    $i=0
    foreach($field in $script:Fields){
        $row=$record.Items[$i++]
        if($row.Id -cne $field.Id -or $row.Slot -cne $field.Slot){throw '记录的项目或顺序不符。'}
        if($row.Result -cnotin 'UserOnly','Manual','Policy','Skipped','Conflict','Unconfirmed','Applied','Inherited','Planned','Unchanged','Protected','Restored' -or
           ($field.Kind -eq 'Manual') -ne ($row.Result -ceq 'Manual')){throw '无法识别项目状态。'}
        if($row.Result -in 'Applied','Inherited','Planned','Unchanged'){
            $want=Get-FahaTarget $field $row.Before
            if($null -eq $want -or $want -cne $row.After -or (Get-FahaTarget $field $row.Original) -cne $want){throw '记录的原值或目标无效。'}
            if($row.Result -ne 'Inherited' -and $row.Original -cne $row.Before){throw '原值来源不符。'}
            if($row.Result -eq 'Applied' -and $row.Before -ceq $row.After){throw '未写入的项目不能标为已应用。'}
        }
    }
    return $record
}
function New-FahaDesktopPlan($Kind,$Template,$Id){
    $rows=[Collections.Generic.List[object]]::new()
    $i=0
    foreach($f in $script:Fields){
        $pref=$script:Prefs[$f.Id]
        if(!$pref){throw '找不到已审核的个人目标。'}
        $r=[pscustomobject][ordered]@{Id=$f.Id;Slot=$f.Slot;Name=$pref.name;Target=$pref.value;Original=$null;Before=$null;After=$null;Result='Pending';Note=''}
        [void]$rows.Add($r)
        $index=$i++
        if($f.Kind -eq 'Manual'){
            $r.Result='Manual';$r.Note='需在设置的任务栏页确认，或运行 WidgetFix\Fix.cmd。';continue
        }
        if($Kind -eq 'Default' -and $f.Id -eq 'D01'){$r.Result='UserOnly';$r.Note='首次登录写入独立的用户类注册表。';continue}
        try{
            if(Test-FahaPolicy $f.Id){$r.Result='Policy';$r.Note='存在策略，未更改。';continue}
            $before=Read-FahaCurrent $f
            $after=Get-FahaTarget $f $before
            if($null -eq $after){$r.Result='Skipped';$r.Note='原值格式不符，或已有自定义注册。';continue}
            if($f.Id -eq 'WEBSEARCH' -and $before -ne 'Absent' -and $before -ne $after){
                $r.Result='Policy';$r.Note='保留已有搜索策略。';continue
            }
            if($before -cne $after -and $before -cnotin 'Absent','NoClass'){
                # Only known factory input settings or shell values re-created at first login
                # may replace a present value. A later account is opt-in and fills gaps only.
                $factory=($Kind -eq 'Default' -and $f.Id -in 'MOUSE','SHIFT','FILTER') -or
                    ($Kind -eq 'User' -and (($f.Id -eq 'SEARCH' -and $before -ceq 'D:2') -or
                    ($f.Slot -eq 'D07.System' -and $before -ceq 'D:0')))
                if(!$factory){
                    $r.Result='Skipped';$r.Note='保留已有设置。'
                    if($f.Id -eq 'SEARCH'){$r.Note='保留已有搜索样式，请从设置的任务栏页选择仅搜索图标。'}
                    continue
                }
            }
            $r.Before=$before;$r.After=$after;$r.Original=$before
            $r.Result=if($before -ceq $after){'Unchanged'}else{'Planned'}
            # Late opt-in accounts can have intentional preferences identical to the template.
            # Only Setup's first logon can claim a template value as inherited.
            if($Kind -eq 'User'){
                $origin=$Template.Items[$index]
                if($origin.Result -eq 'Applied' -and $origin.After -ceq $before -and $before -ceq $after){
                    $r.Original=$origin.Original;$r.Result='Inherited'
                }
            }
        }catch [UnauthorizedAccessException]{$r.Result='Skipped';$r.Note='无读取权限。'}
    }
    return [pscustomobject][ordered]@{
        Image=$script:Image;Profile=$script:Digest;TemplateId=$Id;Stage=$(if($Kind -eq 'Enroll'){'User'}else{$Kind});Status='Prepared'
        Started=[DateTimeOffset]::Now.ToString('o');Finished=$null;Items=$rows.ToArray()
        Notices=@('配置回读只验证保存的值。主题、任务栏和菜单请在首次登录及重启后实测。'
            '右键采用兼容方式，若仍需点显示更多选项，应记未通过。不会安装第三方扩展。'
            '保留镜像内的 Edge 桌面快捷方式和游戏勿扰规则，需人工核对 E06、G01。另查开始菜单的最近添加应用是否显示。'
            '搜索、Copilot 独立固定、锁屏卡片和通知取决于版本。请核对网页结果、锁屏背景和实际游戏通知。')
    }
}
function Invoke-FahaApply([string]$Path,$Record) {
    Save-FahaDesktop $Path $Record
    $i=0
    foreach($f in $script:Fields){
        $r=$Record.Items[$i++]
        if($r.Result -ne 'Planned'){continue}
        try{
            if(Test-FahaPolicy $f.Id){$r.Result='Policy';$r.Note='策略已变化。';continue}
            if($f.Id -eq 'D06' -and (Read-FahaCurrent ($script:Fields|Where-Object Id -eq 'CLIPSYNC')) -ne 'D:0'){
                $r.Result='Skipped';$r.Note='未核实跨设备同步关闭，不开历史。';continue
            }
            if(!(Set-FahaCurrent $f $r.Before $r.After)){$r.Result='Conflict';$r.Note='保存原值后发生变化，保留当前值。';continue}
            if((Read-FahaCurrent $f) -cne $r.After){throw '写入后的值与目标不一致。'}
            $r.Result='Applied'
        }catch [UnauthorizedAccessException]{
            $r.Result='Skipped';$r.Note='访问受限，不改变注册表权限。'
            if($f.Id -eq 'SEARCH'){$r.Note='Windows 拒写，请从设置的任务栏页选择仅搜索图标。'}
        }catch{
            $r.Result='Unconfirmed';$r.Note='操作未获确认，请重新核对。'
            $Record.Status='Interrupted'
            Save-FahaDesktop $Path $Record
            throw
        }
        Save-FahaDesktop $Path $Record
    }
    foreach($f in $script:Fields){
        $r=$Record.Items[$script:Fields.IndexOf($f)]
        if($r.Result -in 'Inherited','Unchanged','Applied'){
            if((Read-FahaCurrent $f) -cne $r.After){$r.Result='Conflict';$r.Note='保存后读值发生变化，已停止覆盖。'}
        }
    }
    $Record.Status=if(@($Record.Items|Where-Object {$_.Result -in 'Policy','Skipped','Conflict'}).Count){'Review'}else{'Recorded'}
    $Record.Finished=[DateTimeOffset]::Now.ToString('o')
    Save-FahaDesktop $Path $Record
    $null=Read-FahaDesktop $Path $Record.Stage
}
function Invoke-FahaUndo([string]$Path,$Record){
    if($Record.Status -eq 'Restored'){return}
    $Record.Status='Reverting'
    Save-FahaDesktop $Path $Record
    for($i=$script:Fields.Count-1;$i -ge 0;$i--){
        $f=$script:Fields[$i]
        $r=$Record.Items[$i]
        if($r.Result -notin 'Applied','Inherited'){continue}
        if(Test-FahaPolicy $f.Id){$r.Result='Protected';$r.Note='现有策略限制撤回。';continue}
        $present=Read-FahaCurrent $f
        if($present -ceq $r.Original){$r.Result='Restored';continue}
        try{
            $restored=$present -ceq $r.After -and (Set-FahaCurrent $f $r.After $r.Original)
        }catch [UnauthorizedAccessException]{
            $r.Result='Protected';$r.Note='Windows 限制撤回，保留当前值。';continue
        }
        if(!$restored){
            $r.Result='Protected';$r.Note='发现后续修改，已保留。';continue
        }
        if((Read-FahaCurrent $f) -cne $r.Original){$r.Result='Unconfirmed';Save-FahaDesktop $Path $Record;throw '撤回后读值不同。'}
        $r.Result='Restored'
        Save-FahaDesktop $Path $Record
    }
    $Record.Status=if(@($Record.Items|Where-Object {$_.Result -in 'Protected','Conflict','Unconfirmed','Planned','Skipped','Policy'}).Count){'ReviewUndo'}else{'Restored'}
    $Record.Finished=[DateTimeOffset]::Now.ToString('o')
    Save-FahaDesktop $Path $Record
}
function Send-FahaRefresh {
    # No shell restarts. Notify only after all write-ahead records are durable.
    try{
        if(!('Faha.Personal.Notifications' -as [type])){
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Faha.Personal {
    public static class Notifications {
        [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW", ExactSpelling=true, CharSet=CharSet.Unicode)]
        static extern IntPtr Update(IntPtr hwnd, uint msg, UIntPtr wp, string text, uint flags, uint timeout, out UIntPtr result);
        [DllImport("shell32.dll", ExactSpelling=true)]
        static extern void SHChangeNotify(int id, uint flags, IntPtr first, IntPtr second);
        public static int Refresh() {
            int timedOut=0; UIntPtr unused;
            foreach(string value in new[]{"ImmersiveColorSet","ShellState","TraySettings","Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced","Control Panel\\Desktop"}) {
                if(Update(new IntPtr(0xffff),26,UIntPtr.Zero,value,0x22,120,out unused)==IntPtr.Zero)timedOut++;
            }
            SHChangeNotify(0x08000000,0x2000,IntPtr.Zero,IntPtr.Zero);
            return timedOut;
        }
    }
}
'@
        }
        if([Faha.Personal.Notifications]::Refresh() -gt 0){return 'Some notifications could not be confirmed. Check after sign-in.'}
        return 'Preference change broadcast sent. Visual confirmation required.'
    }catch{return 'Notification unavailable. Check after sign-in. '+$_.Exception.GetType().Name}
}
function Invoke-FahaDesktop([string]$Kind,[string]$Personal){
    if(![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -ne 'Desktop' -or
       $Personal -ine (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'FahaOS\Personal')){
        throw '只适用于自用镜像安装目录和 64 位 Windows PowerShell。'
    }
    $stamp=Join-Path $Personal 'Personal.id'
    Assert-FahaPath $stamp
    if([IO.File]::ReadAllText($stamp,[Text.Encoding]::ASCII).Trim() -cne $script:Image){throw '自用标记不符。'}
    $os=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('Software\Microsoft\Windows NT\CurrentVersion',$false)
    try{
        $release=$os.GetValue('DisplayVersion')
        $build=$os.GetValue('CurrentBuild')
        $known=$release -is [string] -and $release -cmatch '^(26H2|(?:2[7-9]|[3-9][0-9])H[12])$' -and
               $build -is [string] -and $build -cmatch '^[1-9][0-9]{4}$' -and [int]$build -ge 26300
        $upgraded=($release -cne '26H2' -or $build -cne '26300')
        if($os.GetValue('EditionID') -cne 'Professional' -or !$known -or
           ($Kind -ne 'Undo' -and $upgraded)){throw '新配置只适用于目标 26H2 专业版。撤回要求可识别的同版别后续构建。'}
    }finally{$os.Dispose()}
    $script:Prefs=Read-FahaPreferences (Join-Path $Personal 'Faha.json')
    $script:Fields=@(Get-FahaFields)
    $default=Join-Path $Personal 'Logs\Desktop-Default.json'
    $who=[Security.Principal.WindowsIdentity]::GetCurrent()
    try{
        if($Kind -eq 'Default'){
            if(!$who.IsSystem){throw '默认模板仅由新装系统阶段写入。'}
            $script:RootKey=[Microsoft.Win32.Registry]::Users.OpenSubKey('FahaNewUser',$true)
            if(!$script:RootKey){throw '未找到本次专用的默认用户配置单。'}
            Assert-FahaPath ([IO.Path]::GetDirectoryName($default))
            $path=$default
        }else{
            if($who.IsSystem -or $who.IsAnonymous -or $who.User.Value -notmatch '^S-1-5-21-' -or
               [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0){throw '只为已登录的本地用户操作。'}
            if($Kind -eq 'Enroll' -and [Security.Principal.WindowsPrincipal]::new($who).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
                throw '请回到当前账户的普通桌面运行，不要使用管理员权限。'
            }
            $script:RootKey=[Microsoft.Win32.Registry]::CurrentUser
            $account=$who.User.Value
            $marker=$script:RootKey.OpenSubKey($script:Marker,$false)
            if(!$marker){throw '不是来自自用模板的用户。'}
            try{$id=$marker.GetValue($script:MarkerName)}finally{$marker.Dispose()}
            $template=Read-FahaDesktop $default 'Default'
            if($template.TemplateId -cne $id -or $template.Status -notin 'Recorded','Review'){throw '新装模板记录不一致。'}
            $alg=[Security.Cryptography.SHA256]::Create()
            try{$owner=[BitConverter]::ToString($alg.ComputeHash([Text.Encoding]::UTF8.GetBytes($id+'|'+$account))).Replace('-','')}finally{$alg.Dispose()}
            $userDir=[Environment]::GetFolderPath('LocalApplicationData')
            if(!$userDir){throw '用户数据目录不可用。'}
            Assert-FahaPath $userDir
            foreach($part in 'FahaOS','Personal'){
                $userDir=Join-Path $userDir $part
                if(![IO.Directory]::Exists($userDir)){
                    if($Kind -eq 'Undo'){throw '没有可撤回的本地记录。'}
                    [void][IO.Directory]::CreateDirectory($userDir)
                }
                Assert-FahaPath $userDir
            }
            $path=Join-Path $userDir 'Desktop-User.json'
        }
    }finally{$who.Dispose()}
    if([IO.File]::Exists($path)){
        $mode=if($Kind -eq 'Default'){'Default'}else{'User'}
        $state=Read-FahaDesktop $path $mode
        if($mode -eq 'User'){
            if($state.TemplateId -cne $id -or $state.AccountTag -cne $owner){throw '本地记录不属于当前账户或模板。'}
            for($i=0;$i -lt $state.Items.Count;$i++){
                $r=$state.Items[$i];$origin=$template.Items[$i]
                if($r.Result -eq 'Inherited' -and ($origin.Result -cne 'Applied' -or $origin.Original -cne $r.Original -or
                    $origin.After -cne $r.Before -or $r.Before -cne $r.After)){throw '继承记录与安装模板不符。'}
            }
        }
        if($Kind -eq 'Undo'){
            if($upgraded -and $state.Status -cnotin 'Recorded','Review','Restored','ReviewUndo'){throw '升级前的桌面操作尚未完成，不能推测原值。'}
            Invoke-FahaUndo $path $state
            Invoke-ProfileKeyboard 'Undo' $userDir $owner
            $state|Add-Member -NotePropertyName Refresh -NotePropertyValue (Send-FahaRefresh) -Force
            Save-FahaDesktop $path $state
        }
        elseif($state.Status -notin 'Recorded','Review','Restored','ReviewUndo'){throw '上次执行中断，禁止重放。'}
        Write-Output ("Desktop {0} / {1} / no replay" -f $Kind,$state.Status)
        return
    }
    if($Kind -eq 'Undo'){throw '没有原值备份，不推测原设置。'}
    if($Kind -eq 'Default'){
        $id=[guid]::NewGuid().ToString('N')
        $template=$null
        $key=$script:RootKey.CreateSubKey($script:Marker,$true)
        try{
            if($key.GetValueNames() -contains $script:MarkerName){throw '该模板已有标记，不重写。'}
            $key.SetValue($script:MarkerName,$id,[Microsoft.Win32.RegistryValueKind]::String)
            $key.Flush()
        }finally{$key.Dispose()}
    }
    $state=New-FahaDesktopPlan $Kind $template $id
    if($Kind -ne 'Default'){$state|Add-Member -NotePropertyName AccountTag -NotePropertyValue $owner}
    Invoke-FahaApply $path $state
    if($Kind -ne 'Default'){Invoke-ProfileKeyboard $Kind $userDir $owner}
    if($Kind -ne 'Default'){
        $state|Add-Member -NotePropertyName Refresh -NotePropertyValue (Send-FahaRefresh)
        Save-FahaDesktop $path $state
    }
    Write-Output ("Desktop {0} / {1} / {2}" -f $Kind,$state.Status,$path)
    if($Kind -ne 'Default'){
        Write-Output '请在「设置 → 个性化 → 任务栏」核对小组件和搜索。小组件可另用 WidgetFix\Fix.cmd 确认后切换。'
        if(@($state.Items|Where-Object {$_.Id -eq 'SEARCH' -and $_.Result -in 'Skipped','Conflict','Policy'}).Count){
            Write-Output '保留当前搜索外观。只显示图标可在任务栏项中选择「仅搜索图标」。'
        }
    }
}
$script:RootKey=$null
try{
    $helper=Join-Path $PSScriptRoot 'Input.ps1'
    Assert-FahaPath $helper
    . $helper
    Invoke-FahaDesktop $Stage $PSScriptRoot
}finally{
    if($Stage -eq 'Default' -and $script:RootKey){$script:RootKey.Dispose()}
    $script:RootKey=$null
}
