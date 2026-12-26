#requires -Version 5.1
# Functions only. Desktop.ps1 validates the installation, signed-in account and ownership first.
function Get-KeyboardShape($List) {
    if(!$List -or $List.Count -notin 1,2){return 'Custom'}
    $ime='0804:{81D4E9C9-1D3B-41BC-9E6C-4B40BF79E35E}{FA550B04-5AD7-411F-A5AC-CA038EC515D7}'
    if($List[0].LanguageTag -notin 'zh-Hans-CN','zh-CN' -or ($List[0].InputMethodTips -join '|') -ine $ime){return 'Custom'}
    if($List.Count -eq 1){return 'Pinyin'}
    if($List[1].LanguageTag -eq 'en-US' -and ($List[1].InputMethodTips -join '|') -eq '0409:00000409'){return 'Pair'}
    return 'Custom'
}

function Read-InputSwitches {
    $key=$script:RootKey.OpenSubKey('Keyboard Layout\Toggle',$false)
    try{
        $list=@()
        foreach($name in 'Language Hotkey','Hotkey','Layout Hotkey'){
            if(!$key -or $key.GetValueNames() -notcontains $name){$list+='-';continue}
            $v=$key.GetValue($name)
            if($key.GetValueKind($name) -ne [Microsoft.Win32.RegistryValueKind]::String -or $v -cnotmatch '^[123]$'){return 'Custom'}
            $list+=$v
        }
        return ($list -join '')
    }finally{if($key){$key.Dispose()}}
}

function Set-InputSwitches([string]$Keys) {
    if($Keys -cnotmatch '^[123-]{3}$'){throw 'Invalid switch state.'}
    $key=$script:RootKey.CreateSubKey('Keyboard Layout\Toggle',$true)
    try{
        $i=0
        foreach($name in 'Language Hotkey','Hotkey','Layout Hotkey'){
            $val=$Keys.Substring($i,1)
            if($val -eq '-'){$key.DeleteValue($name,$false)}
            else{$key.SetValue($name,$val,[Microsoft.Win32.RegistryValueKind]::String)}
            $i++
        }
        $key.Flush()
    }finally{$key.Dispose()}
    if((Read-InputSwitches) -cne $Keys){throw 'Shortcut readback mismatch.'}
    if(!('Faha.Personal.KeyboardReload' -as [type])){
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace Faha.Personal {
 public static class KeyboardReload {
    [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", ExactSpelling=true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern bool SPI(uint action, uint param, IntPtr value, uint flags);
    public static bool Refresh(){return SPI(0x005B,0,IntPtr.Zero,0);}
 }
}
"@
    }
    return [Faha.Personal.KeyboardReload]::Refresh()
}

function Invoke-ProfileKeyboard([string]$Mode,[string]$Folder,[string]$Tag) {
    try{
        if($Mode -notin 'User','Enroll','Undo' -or $Tag -cnotmatch '^[0-9A-F]{64}$' -or
            $script:Image -cne 'FahaOS.Personal.1.4.1' -or $script:RootKey.Name -ne 'HKEY_CURRENT_USER' -or
            $Folder -ine (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'FahaOS\Personal') -or
            $PSVersionTable.PSEdition -ne 'Desktop' -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0){throw 'Not a validated user profile.'}
        Assert-FahaPath $Folder
        $path=Join-Path $Folder 'Input-User.json'
        Import-Module (Join-Path $PSHOME 'Modules\International\International.psd1') -ErrorAction Stop
        # Windows PowerShell preserves this generic List as a single pipeline object.
        $current=Get-WinUserLanguageList
        $shape=Get-KeyboardShape $current
        $keys=Read-InputSwitches
        if($Mode -eq 'Undo'){
            if(![IO.File]::Exists($path)){return}
            Assert-FahaPath $path
            if([IO.FileInfo]::new($path).Length -gt 4096){throw 'Unexpected input history.'}
            $r=([IO.File]::ReadAllText($path) | ConvertFrom-Json)
            if($r.AccountTag -cne $Tag -or $r.Image -cne $script:Image){throw 'Input history ownership mismatch.'}
            if($r.Status -notin 'Applied','Prepared'){return}
            # Never use registry paths or executable content from the user record.
            $onlyLanguage=($r.Status -eq 'Prepared' -and $r.Before -eq 'Pinyin' -and $keys -ceq $r.Keys)
            if($shape -ne 'Pair' -or (!$onlyLanguage -and $keys -cne '223') -or $r.Before -notin 'Pinyin','Pair' -or
                $r.Keys -cnotmatch '^[123-]{3}$' -or (Get-WinDefaultInputMethodOverride)){
                Write-Output '输入设置已变更，保留当前选择。';return
            }
            if($r.Before -eq 'Pinyin'){
                $current.RemoveAt(1)
                Set-WinUserLanguageList -LanguageList $current -Force
            }
            $r.Refreshed=Set-InputSwitches $r.Keys
            $verify=Get-WinUserLanguageList
            if((Get-KeyboardShape $verify) -ne $r.Before){throw 'Restore requires review.'}
            $r.Status='Restored'
            Save-FahaDesktop $path $r
            return
        }
        if([IO.File]::Exists($path)){return}
        $r=[pscustomobject][ordered]@{Image=$script:Image;AccountTag=$Tag;Before=$shape;Keys=$keys;Status='Prepared';Refreshed=$false}
        $foreign=($shape -eq 'Custom' -or [string]$keys -cnotmatch '^[123-]{3}$' -or (Get-WinDefaultInputMethodOverride))
        if($foreign -or $keys -notin '---','1--','-1-','11-','113','112','223'){
            $r.Status='KeptExisting';Save-FahaDesktop $path $r;return
        }
        if($shape -eq 'Pair' -and $keys -eq '223'){$r.Status='AlreadySet';Save-FahaDesktop $path $r;return}
        Save-FahaDesktop $path $r
        if($shape -eq 'Pinyin'){
            [void]$current.Add('en-US')
            if((Get-KeyboardShape $current) -ne 'Pair'){throw 'US keyboard unavailable.'}
            Set-WinUserLanguageList -LanguageList $current -Force
        }
        $r.Refreshed=Set-InputSwitches '223'
        $verify=Get-WinUserLanguageList
        if((Get-KeyboardShape $verify) -ne 'Pair'){throw 'Input method readback mismatch.'}
        $r.Status='Applied'
        Save-FahaDesktop $path $r
        Write-Output ('简体中文（微软拼音）和英语（美国）美式键盘。Ctrl+Shift 切换输入语言。即时刷新：'+$r.Refreshed)
    }catch{
        Write-Output ('输入语言需核对。请在「设置 → 时间和语言 → 输入 → 高级键盘设置」确认 Ctrl+Shift。'+$_.Exception.Message)
    }
}
