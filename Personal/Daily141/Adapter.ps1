#requires -Version 5.1
# Memory-only test double for RegistryKey. No OS registry access and no window messages.
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$src=Join-Path $PSScriptRoot 'Payload\Desktop.ps1'
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($src,[ref]$tokens,[ref]$errors)
if($errors){throw $errors[0].Message}
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using Microsoft.Win32;
public sealed class FahaMemoryStore {
  private readonly Dictionary<string,FahaMemoryStore> children = new Dictionary<string,FahaMemoryStore>(StringComparer.OrdinalIgnoreCase);
  private readonly Dictionary<string,object> values = new Dictionary<string,object>(StringComparer.OrdinalIgnoreCase);
  private readonly Dictionary<string,RegistryValueKind> kinds = new Dictionary<string,RegistryValueKind>(StringComparer.OrdinalIgnoreCase);
  private static int open=0;
  public static int OpenHandles {get{return open;}}
  public int ValueCount {get{return values.Count;}}
  public int SubKeyCount {get{return children.Count;}}
  private FahaMemoryStore Node(string path,bool add){
     FahaMemoryStore current=this;
     foreach(var segment in path.Split('\\')){
        if(!current.children.ContainsKey(segment)){
            if(!add)return null;
            current.children[segment]=new FahaMemoryStore();
        }
        current=current.children[segment];
     }
     return current;
  }
  public FahaMemoryStore CreateSubKey(string path,bool writable){open++;return Node(path,true);}
  public FahaMemoryStore OpenSubKey(string path,bool writable){var r=Node(path,false);if(r!=null)open++;return r;}
  public string[] GetValueNames(){return new List<string>(values.Keys).ToArray();}
  public object GetValue(string name){return GetValue(name,null);}
  public object GetValue(string name,object absent){return values.ContainsKey(name)?values[name]:absent;}
  public object GetValue(string name,object absent,RegistryValueOptions opts){return GetValue(name,absent);}
  public RegistryValueKind GetValueKind(string name){return kinds[name];}
  public void SetValue(string name,object value,RegistryValueKind kind){values[name]=value;kinds[name]=kind;}
  public void DeleteValue(string name,bool check){if(!values.Remove(name)&&check)throw new Exception("Missing value");kinds.Remove(name);}
  public void DeleteSubKey(string path,bool check){
     var i=path.LastIndexOf('\\');
     var parent=i<0?this:Node(path.Substring(0,i),false);
     if(!parent.children.Remove(path.Substring(i+1))&&check)throw new Exception("Missing key");
  }
  public void Dispose(){open--;}
  public void Flush(){}
}
'@
$script:Machine=[FahaMemoryStore]::new()
$script:RootKey=[FahaMemoryStore]::new()
$names='Get-FahaFields','New-FahaField','Test-FahaPolicy','Read-FahaCurrent','Set-FahaCurrent','Get-FahaTarget'
foreach($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){
    if($fn.Name -in $names){
        $text=$fn.Extent.Text.Replace('[Microsoft.Win32.Registry]::LocalMachine','$script:Machine')
        if($text -match 'Registry\]::|CurrentUser|HKEY_|HKCU:|HKLM:|Start-Process|Invoke-Expression|Add-Type'){throw 'OS access denied in simulated test.'}
        . ([scriptblock]::Create($text))
    }
}
$count=0
$rules=@(Get-FahaFields)
foreach($f in $rules){
    if($f.Id -eq 'WIDGETS'){
        if($f.Kind -ne 'Manual' -or $f.Path -or $f.ValueName -or $null -ne (Get-FahaTarget $f 'Absent')){throw 'Widgets must not expose a writable field'}
        $refused=$false
        try{[void](Set-FahaCurrent $f 'Absent' 'D:0')}catch{if($_.Exception.Message -notmatch '设置页'){throw};$refused=$true}
        if(!$refused){throw 'Unexpected direct widget write'}
        $count+=2
        continue
    }
    if(Test-FahaPolicy $f.Id){throw 'Unexpected policy'}
    if($f.Id -in 'SHIFT','FILTER','MOUSE'){
        $k=$script:RootKey.CreateSubKey($f.Path,$true)
        try{
            $factory=@{MOUSE='1';SHIFT='510';FILTER='126'}
            $k.SetValue($f.ValueName,$factory[$f.Id],[Microsoft.Win32.RegistryValueKind]::String)
            if($f.Id -eq 'MOUSE'){
                $k.SetValue('MouseThreshold1','6',[Microsoft.Win32.RegistryValueKind]::String)
                $k.SetValue('MouseThreshold2','10',[Microsoft.Win32.RegistryValueKind]::String)
            }
        }finally{$k.Dispose()}
    }
    $old=Read-FahaCurrent $f
    $target=Get-FahaTarget $f $old
    if(!(Set-FahaCurrent $f $old $target) -or (Read-FahaCurrent $f) -cne $target){throw "Failed apply $($f.Slot)"}
    if(Set-FahaCurrent $f $old $target){throw 'Unconditional overwrite'}
    if(!(Set-FahaCurrent $f $target $old) -or (Read-FahaCurrent $f) -cne $old){throw "Failed undo $($f.Slot)"}
    if([FahaMemoryStore]::OpenHandles){throw 'Leaked handles'}
    $count+=4
}
$mouse=$rules|Where-Object Id -eq MOUSE
$mouseKey=$script:RootKey.OpenSubKey($mouse.Path,$true)
try{
    $mouseKey.SetValue('MouseThreshold1','5',[Microsoft.Win32.RegistryValueKind]::String)
    if((Read-FahaCurrent $mouse) -ne 'Foreign'){throw 'Custom mouse thresholds must inhibit writes'}
    $mouseKey.SetValue('MouseThreshold1',6,[Microsoft.Win32.RegistryValueKind]::DWord)
    if((Read-FahaCurrent $mouse) -ne 'Foreign'){throw 'Foreign mouse threshold type'}
    $count+=2
}finally{$mouseKey.Dispose()}
$policy=$script:Machine.CreateSubKey('Software\Policies\Microsoft\Windows\System',$true)
try{$policy.SetValue('AllowClipboardHistory',0,[Microsoft.Win32.RegistryValueKind]::DWord)}finally{$policy.Dispose()}
if(!(Test-FahaPolicy 'CLIPSYNC') -or !(Test-FahaPolicy 'D06')){throw 'Ignored policy'}
foreach($store in $script:Machine,$script:RootKey){
    $policy=$store.CreateSubKey('Software\Policies\Microsoft\Windows\Explorer',$true)
    try{
        foreach($value in 0,1){
            $policy.SetValue('HideRecentlyAddedApps',$value,[Microsoft.Win32.RegistryValueKind]::DWord)
            if(!(Test-FahaPolicy 'NEWAPPS')){throw 'Ignored recently added app policy'}
            $count++
        }
        $policy.DeleteValue('HideRecentlyAddedApps',$true)
        if(Test-FahaPolicy 'NEWAPPS'){throw 'Unexpected policy'}
        $count++
    }finally{$policy.Dispose()}
}
$menu=$rules | Where-Object Slot -eq 'D01.Legacy'
$k=$script:RootKey.CreateSubKey($menu.Path,$true)
try{$k.SetValue('','foreign',[Microsoft.Win32.RegistryValueKind]::String)}finally{$k.Dispose()}
if((Read-FahaCurrent $menu) -ne 'Foreign' -or (Set-FahaCurrent $menu 'Blank' 'NoClass')){throw 'Unsafe cleanup'}
if([FahaMemoryStore]::OpenHandles){throw 'Leaked simulated handles'}
# Only compile, never invoke, the notification class.
$body=($tokens|Where-Object {$_.Kind -eq 'HereStringLiteral'}|Select-Object -First 1).Value
if($body -notmatch 'class Notifications'){throw 'Missing refresh helper'}
Add-Type -TypeDefinition $body
"PASS $($count+5) adapter assertions ($($rules.Count) fields), simulated handles closed, WM_SETTINGCHANGE compiled only. Windows PowerShell $($PSVersionTable.PSVersion)"
