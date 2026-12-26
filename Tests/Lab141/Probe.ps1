#requires -Version 5.1
# Offline QEMU only. Sample HKL of a local test window, never send synthetic keys.
[CmdletBinding()]param([ValidateSet('sample')][string]$Mode)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$personal='C:\Program Files\FahaOS\Personal'
if([IO.DriveInfo]::new($PSScriptRoot.Substring(0,3)).DriveType -ne 'CDRom' -or
    [IO.DriveInfo]::new($PSScriptRoot.Substring(0,3)).VolumeLabel -ne 'CHECK141' -or
    (Get-CimInstance Win32_ComputerSystem).Manufacturer -ne 'QEMU' -or
    [IO.File]::ReadAllText("$personal\Personal.id") -cne 'FahaOS.Personal.1.4.1' -or
    $env:USERNAME -ne 'fahatest' -or (Get-CimInstance Win32_ComputerSystem).PartOfDomain){throw 'isolated guest only'}
$disk=@(Get-CimInstance Win32_DiskDrive)
if($disk.Count -ne 1 -or $disk[0].Model -notmatch 'QEMU HARDDISK' -or $disk[0].Size -lt 95GB -or $disk[0].Size -gt 97GB){throw 'wrong disk'}
$serial=New-Object System.IO.Ports.SerialPort COM1,115200,None,8,one
$serial.Open()
$serial.NewLine=[Environment]::NewLine
$serial.Encoding=[Text.Encoding]::UTF8
function Report($data){$serial.WriteLine((ConvertTo-Json -InputObject $data -Compress -Depth 5))}
try{
    $reg='HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $prefs=[ordered]@{Event='Settings';Time=(Get-Date).ToString('o');Boot=(Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('o');Display=(Get-UICulture).Name}
    foreach($name in 'SystemUsesLightTheme','AppsUseLightTheme'){$prefs[$name]=[Microsoft.Win32.Registry]::GetValue($reg,$name,$null)}
    $prefs.Toggle=@(foreach($name in 'Language Hotkey','Hotkey','Layout Hotkey'){[string][Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Keyboard Layout\Toggle',$name,'-')})
    $profile="$env:LOCALAPPDATA\FahaOS\Personal\Input-User.json"
    if(Test-Path -LiteralPath $profile){$prefs.History=Get-Content -Raw -Encoding utf8 -LiteralPath $profile|ConvertFrom-Json|Select-Object Status,Keys,Before,Refreshed}
    $ll=Get-WinUserLanguageList
    $prefs.Languages=@(foreach($l in $ll){[pscustomobject]@{Tag=$l.LanguageTag;Tips=($l.InputMethodTips -join '|')}})
    $prefs.Packages=@(Get-ChildItem -LiteralPath 'C:\Users\Public\Desktop\常用软件安装包' -Force).Count
    $prefs.Center=Test-Path 'C:\Program Files\FahaOS\FahaOS.exe'
    Report $prefs
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class CheckActiveLayout {
    [DllImport("user32.dll")] public static extern IntPtr GetKeyboardLayout(uint id);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
}
"@
    $form=[Windows.Forms.Form]::new()
    $form.Text='Windows 输入语言检查  ·  1.4.1'
    $form.Width=620;$form.Height=216
    $form.StartPosition='CenterScreen'
    $form.BackColor=[Drawing.Color]::White
    $label=[Windows.Forms.Label]::new()
    $label.AutoSize=$true;$label.Location=[Drawing.Point]::new(24,22)
    $label.Font=[Drawing.Font]::new('Microsoft YaHei UI',15)
    $form.Controls.Add($label)
    $box=[Windows.Forms.TextBox]::new()
    $box.Width=548;$box.Location=[Drawing.Point]::new(25,84)
    $box.Font=[Drawing.Font]::new('Microsoft YaHei UI',14)
    $form.Controls.Add($box)
    $script:prior=-1
    $timer=[Windows.Forms.Timer]::new()
    $timer.Interval=120
    $timer.Add_Tick({
        if([CheckActiveLayout]::GetForegroundWindow() -ne $form.Handle){return}
        $id=[CheckActiveLayout]::GetKeyboardLayout(0).ToInt64() -band 65535
        if($id -eq $script:prior){return}
        $script:prior=$id
        $code='{0:X4}' -f $id
        $label.Text="当前输入语言    $($code)    "+[Globalization.CultureInfo]::GetCultureInfo([int]$id).DisplayName
        Report @{Event='Foreground';LCID=$code;At=(Get-Date).ToString('o')}
    })
    $form.Add_Shown({$form.Activate();[void]$box.Focus();$timer.Start()})
    [void]$form.ShowDialog()
    $timer.Stop();$timer.Dispose();$form.Dispose()
    Report @{Event='Done'}
}catch{
    Report @{Event='Error';Message=$_.Exception.Message;Line=$_.InvocationInfo.ScriptLineNumber}
    throw
}finally{$serial.Close()}