#requires -Version 5.1
# Optional machine policy. The taskbar-only Fix.cmd never calls this entry point.
[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('Disable','Restore','RestoreEdge')][string]$Mode,[switch]$Elevated)
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$script:dshPath='SOFTWARE\Policies\Microsoft\Dsh'
$script:ownerPath='SOFTWARE\FahaOS\Personal'

function Get-WidgetArguments([string]$Path,[ValidateSet('Disable','Restore','RestoreEdge')][string]$Action) {
    if($Path -match '["\r\n]'){throw '安装路径无效。'}
    # The launcher joins arrays with spaces. Preserve literal quotes around the -File value.
    return '-NoLogo -NoProfile -STA -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$Path+'" -Mode '+$Action+' -Elevated'
}
function Test-WidgetPolicyManaged {
    $hostInfo=@(Get-CimInstance -ClassName Win32_ComputerSystem -Property PartOfDomain -OperationTimeoutSec 15)
    if($hostInfo.Count -ne 1 -or $hostInfo[0].PartOfDomain -isnot [bool] -or $hostInfo[0].PartOfDomain){return $true}
    foreach($path in 'SYSTEM\CurrentControlSet\Control\CloudDomainJoin\JoinInfo','SOFTWARE\Microsoft\Provisioning\OMADM\Accounts'){
        $key=$script:machine.OpenSubKey($path,$false)
        if($key){try{if($key.SubKeyCount -gt 0){return $true}}finally{$key.Dispose()}}
    }
    return $false
}
function Get-WidgetPair($Policy,$Owner) {
    $value=Read-WidgetDword $Policy 'AllowNewsAndInterests'
    $marker=Read-WidgetDword $Owner 'WidgetsPolicyOwned'
    if($null -eq $value -and $null -eq $marker){return 'Clear'}
    if($marker -eq 1 -and $value -eq 0){return 'Owned'}
    return 'Conflict'
}
function Read-WidgetPair {
    $policy=$script:machine.OpenSubKey($script:dshPath,$false)
    try{
        $owner=$script:machine.OpenSubKey($script:ownerPath,$false)
        try{return Get-WidgetPair $policy $owner}finally{if($owner){$owner.Dispose()}}
    }finally{if($policy){$policy.Dispose()}}
}
function Request-WidgetPolicy([string]$Action) {
    Add-Type -AssemblyName System.Windows.Forms
    $prompt=if($Action -eq 'Disable'){
        '要为此电脑的所有用户禁用小组件面板和 Win + W 入口吗？仅隐藏任务栏图标请选「否」并改用 Fix.cmd。'
    }elseif($Action -eq 'RestoreEdge'){
        '要撤回本次安装写入的 Edge 侧栏、新标签页、首次启动与自动导入策略吗？仅移除有归属标记且仍匹配的整机策略。保留已有策略和推荐设置。'
    }else{
        '要移除 FahaOS 写入的小组件禁用策略和归属标记吗？恢复后任务栏图标仍由各账户自行设置。'
    }
    $reply=[System.Windows.Forms.MessageBox]::Show($prompt,'FahaOS 自用版 · 整机策略',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning,
        [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
    return $reply -eq [System.Windows.Forms.DialogResult]::Yes
}
function New-WidgetTransaction {
    Initialize-WidgetTransaction
    return [FahaWidgetTransaction]::new()
}
function Invoke-WidgetPolicy([ValidateSet('Disable','Restore')][string]$Action) {
    if(Test-WidgetPolicyManaged){return 2}
    $before=Read-WidgetPair
    $goal=if($Action -eq 'Disable'){'Owned'}else{'Clear'}
    if($before -eq 'Conflict'){return 4}
    if($before -eq $goal){return 0}
    if(!(Request-WidgetPolicy $Action)){return 3}
    if(Test-WidgetPolicyManaged){return 2}
    $tx=New-WidgetTransaction
    try{
        if((Get-WidgetPair $tx.Policy $tx.Owner) -ne $before){return 4}
        if($Action -eq 'Disable'){
            $tx.Policy.SetValue('AllowNewsAndInterests',0,[Microsoft.Win32.RegistryValueKind]::DWord)
            $tx.Owner.SetValue('WidgetsPolicyOwned',1,[Microsoft.Win32.RegistryValueKind]::DWord)
        }else{
            $tx.Policy.DeleteValue('AllowNewsAndInterests',$true)
            $tx.Owner.DeleteValue('WidgetsPolicyOwned',$true)
        }
        if((Get-WidgetPair $tx.Policy $tx.Owner) -ne $goal){throw '暂存回读不符，停止提交。'}
        $tx.Commit()
    }finally{$tx.Dispose()}
    if((Read-WidgetPair) -ne $goal){throw '未确认提交结果，请检查现有策略。'}
    return 0
}
function Test-PolicyBuild($Edition,$Release,$Build,[ValidateSet('Disable','Restore','RestoreEdge')][string]$Action){
    if($Edition -isnot [string] -or $Edition -cne 'Professional' -or $Release -isnot [string] -or $Build -isnot [string]){return $false}
    if($Action -eq 'Disable'){return $Release -ceq '26H2' -and $Build -ceq '26300'}
    return $Release -cmatch '^(26H2|(?:2[7-9]|[3-9][0-9])H[12])$' -and $Build -cmatch '^[1-9][0-9]{4}$' -and [int]$Build -ge 26300
}
function Start-WidgetPolicy {
    $installed=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'FahaOS\Personal'
    $tool=Join-Path $installed 'WidgetFix'
    if(![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -ne 'Desktop' -or
       $PSCommandPath -ine (Join-Path $tool 'Policy.ps1') -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0){
        throw '请在自用版安装目录使用 64 位 Windows PowerShell。'
    }
    foreach($path in $PSCommandPath,(Join-Path $tool 'Probe.ps1'),(Join-Path $tool 'PolicyCore.ps1'),$tool,$installed,(Split-Path -Parent $installed)){
        if([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint){throw '不接受重定向的脚本或目录。'}
    }
    . (Join-Path $tool 'Probe.ps1')
    . (Join-Path $tool 'PolicyCore.ps1')
    $image=Get-WidgetImage (Read-WidgetFile (Join-Path $installed 'Personal.id')).Trim() (Read-WidgetFile (Join-Path $installed 'Logs\Specialize.ready')).Trim()
    if($Mode -eq 'RestoreEdge' -and $image -cne 'FahaOS.Personal.1.4.1'){throw 'Edge 策略恢复仅支持带归属标记的 1.4.1 自用版。'}
    $script:machine=[Microsoft.Win32.Registry]::LocalMachine
    $os='Software\Microsoft\Windows NT\CurrentVersion'
    if(!(Test-PolicyBuild (Read-WidgetValue $script:machine $os 'EditionID') (Read-WidgetValue $script:machine $os 'DisplayVersion') (Read-WidgetValue $script:machine $os 'CurrentBuild') $Mode)){throw '系统版本不匹配或无法确认。'}
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try{
        if($identity.IsSystem -or $identity.IsAnonymous){throw '请使用本地桌面账户。'}
        $admin=[Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }finally{$identity.Dispose()}
    if($admin){
        if($Mode -eq 'RestoreEdge'){return Restore-EdgeDefaults}
        return Invoke-WidgetPolicy $Mode
    }
    if($Elevated){throw '未获得管理员权限。'}
    $arguments=Get-WidgetArguments $PSCommandPath $Mode
    try{
        $child=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -Verb RunAs -WorkingDirectory $PSHOME -PassThru -Wait
        try{
            if($child.ExitCode -isnot [int]){throw '无法读取管理员进程退出码。'}
            return $child.ExitCode
        }finally{$child.Dispose()}
    }catch{
        for($cause=$_.Exception;$cause;$cause=$cause.InnerException){
            if($cause -is [ComponentModel.Win32Exception] -and $cause.NativeErrorCode -eq 1223){return 3}
        }
        throw
    }
}

try{
    $env:PSModulePath=Join-Path $PSHOME 'Modules'
    $result=Start-WidgetPolicy
    switch($result){
        0 {if($Mode -eq 'RestoreEdge'){Write-Output '未再发现由本工具管理的 Edge 强制策略。请重启 Edge 后核对。';break}
           if($Mode -eq 'Disable'){Write-Output '回读确认：小组件策略已禁用，归属标记有效。'}else{Write-Output '回读确认：禁用策略与归属标记均已移除或原本不存在。'}
           Write-Output '如刚更改策略，请注销或重启后复核 Win + W。'}
        2 {Write-Output '检测到组织管理或无法确认管理状态，保留现有策略。'}
        3 {Write-Output '已取消，未更改策略。'}
        4 {Write-Output '已有其他策略、归属标记不匹配或确认期间发生变化，已保留现状。'}
        default {Write-Output '未完成或无法确认结果。请检查安装记录、权限与现有策略，勿反复执行。'}
    }
    exit $result
}catch{
    Write-Output ('整机策略操作未确认。'+$_.Exception.Message)
    exit 1
}
