#requires -Version 5.1
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Probe.ps1')

function Test-WidgetManaged {
    foreach($root in [Microsoft.Win32.Registry]::LocalMachine,[Microsoft.Win32.Registry]::CurrentUser){
        foreach($pair in 'Software\Microsoft\Windows\CurrentVersion\Policies\Explorer|NoSetTaskbar',
            'Software\Microsoft\Windows\CurrentVersion\Policies\Explorer|TaskbarLockAll',
            'Software\Policies\Microsoft\Dsh|AllowNewsAndInterests'){
            $path,$value=$pair.Split('|')
            if($null -ne (Read-WidgetValue $root $path $value)){return $true}
        }
    }
    return $false
}
function Select-WidgetSwitch([object[]]$Nodes) {
    $matchesById=@($Nodes|Where-Object {$_.Id -ceq ($script:widgetId+'_ToggleSwitch')})
    if($matchesById.Count -ne 1){return $null}
    $node=$matchesById[0]
    if($node.Name -cne $script:widgetName -or $null -eq $node.Pattern -or !$node.RuntimeId -or
        $node.Parent -cne ($script:widgetId+'_EntityItem') -or $node.Class -cne 'ToggleSwitch' -or $node.Type -cne 'ControlType.Button' -or
        $node.Offscreen -ne $false -or $node.Enabled -ne $true -or $node.State -cnotin 'On','Off'){return $null}
    return $node
}
function Request-WidgetConfirmation {
    Add-Type -AssemblyName System.Windows.Forms
    $reply=[System.Windows.Forms.MessageBox]::Show(
        "检测到任务栏的「小组件」处于开启状态。是否仅为此账户关闭它？`r`n`r`n只操作当前设置页的这一个开关。请选择「否」以保留现状。请勿同时手动切换。",
        'FahaOS 自用版 · 隐藏小组件',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question,
        [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
    return ($reply -eq [System.Windows.Forms.DialogResult]::Yes)
}
function Invoke-WidgetFix {
    Assert-WidgetInstall
    Open-WidgetPage
    $before=Select-WidgetSwitch @(Wait-WidgetNodes)
    if(!$before){return 'Manual'}
    if($before.State -ceq 'Off'){return 'AlreadyOff'}
    if(Test-WidgetManaged){return 'Managed'}
    if(!(Request-WidgetConfirmation)){return 'Cancelled'}
    # Never reuse stale UI state after a human has been interacting with the window.
    Assert-WidgetInstall
    if(Test-WidgetManaged){return 'Managed'}
    $current=Select-WidgetSwitch @(Get-WidgetNodes)
    if(!$current -or $before.ProcessId -ne $current.ProcessId -or $before.RuntimeId -cne $current.RuntimeId){return 'Manual'}
    if($current.State -ceq 'Off'){return 'AlreadyOff'}
    $live=$current.Element.Current
    if($live.Name -cne $script:widgetName -or $live.AutomationId -cne ($script:widgetId+'_ToggleSwitch') -or
       $live.ProcessId -ne $current.ProcessId -or $live.IsOffscreen -ne $false -or $live.IsEnabled -ne $true -or
       $current.Pattern.Current.ToggleState.ToString() -cne 'On'){return 'Manual'}
    # One native Toggle at most. No retries on stale state, timeouts or ambiguous results.
    $current.Pattern.Toggle()
    for($i=0;$i -lt 8;$i++){
        Start-Sleep -Milliseconds 400
        $after=Select-WidgetSwitch @(Get-WidgetNodes)
        if(!$after -or $after.ProcessId -ne $current.ProcessId){return 'Unverified'}
        if($after.State -ceq 'Off'){return 'TurnedOff'}
    }
    return 'Unverified'
}

try{
    $outcome=Invoke-WidgetFix
    Write-Output ('HKCU TaskbarDa = '+(Read-WidgetRegistry))
    switch($outcome){
        'TurnedOff' {Write-Output '设置页已回读「小组件」为关闭。请查看任务栏，再次登录后复核。'}
        'AlreadyOff' {Write-Output '「小组件」已经关闭，未操作开关。'}
        'Managed' {Write-Output '检测到任务栏策略，保留现状。';exit 2}
        'Cancelled' {Write-Output '已取消，未操作开关。'}
        'Unverified' {Write-Output '已请求一次切换，未确认结果。请查看设置页，不会再次自动切换。';exit 2}
        default {Write-Output '未能确认唯一可操作的「小组件」开关。请在已打开的任务栏设置页手动关闭。';exit 2}
    }
}catch{
    Write-Output ('未能确认结果。'+$_.Exception.Message)
    Write-Output '如任务栏设置页已打开，请直接核对「小组件」开关。'
    exit 1
}
