#requires -Version 5.1
function Read-WidgetDword($Key,[string]$Name) {
    if(!$Key -or $Key.GetValueNames() -notcontains $Name){return $null}
    if($Key.GetValueKind($Name) -ne [Microsoft.Win32.RegistryValueKind]::DWord){throw '已有值类型与预期不符，未覆盖。'}
    $n=$Key.GetValue($Name,$null)
    if($n -isnot [int]){throw '无法确认原始值。'}
    return $n
}
function Initialize-WidgetTransaction {
    # The two values must commit together. Dispose without commit rolls back even a new key.
    Add-Type -TypeDefinition @'
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
public sealed class FahaWidgetTransaction : IDisposable {
    [DllImport("KtmW32.dll", ExactSpelling=true, SetLastError=true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern SafeFileHandle CreateTransaction(IntPtr attrs, IntPtr id, uint opt, uint iso, uint flags, uint timeout, IntPtr desc);
    [DllImport("KtmW32.dll", ExactSpelling=true, SetLastError=true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern bool CommitTransaction(SafeFileHandle tx);
    [DllImport("Advapi32.dll", ExactSpelling=true, CharSet=CharSet.Unicode)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern int RegCreateKeyTransactedW(IntPtr root, string path, uint reserved, string cls,
        uint options, uint access, IntPtr security, out SafeRegistryHandle result, out uint disposition,
        SafeFileHandle tx, IntPtr ext);
    readonly SafeFileHandle tx;
    public RegistryKey Policy { get; private set; }
    public RegistryKey Owner { get; private set; }
    public FahaWidgetTransaction() : this(false) {}
    public FahaWidgetTransaction(bool edge) {
        tx = CreateTransaction(IntPtr.Zero,IntPtr.Zero,0,0,0,10000,IntPtr.Zero);
        if (tx.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
        try {
            Policy = Open(edge ? @"SOFTWARE\Policies\Microsoft\Edge" : @"SOFTWARE\Policies\Microsoft\Dsh");
            Owner = Open(@"SOFTWARE\FahaOS\Personal");
        } catch { Dispose(); throw; }
    }
    RegistryKey Open(string path) {
        SafeRegistryHandle key;
        uint disposition;
        int error = RegCreateKeyTransactedW(new IntPtr(unchecked((int)0x80000002)),path,0,null,0,
            0x0103,IntPtr.Zero,out key,out disposition,tx,IntPtr.Zero); // 64-bit query and set
        if (error != 0) throw new Win32Exception(error);
        return RegistryKey.FromHandle(key, RegistryView.Registry64);
    }
    public void Commit() {
        if (!CommitTransaction(tx)) throw new Win32Exception(Marshal.GetLastWin32Error());
    }
    public void Dispose() {
        if (Owner != null) Owner.Dispose();
        if (Policy != null) Policy.Dispose();
        tx.Dispose();
    }
}
'@
}

# Claim only values created at specialize. The fixed order defines ownership bits for 1.4.1.
function Get-EdgeDefaults {
    return [ordered]@{HubsSidebarEnabled=0;NewTabPageContentEnabled=0;AutoImportAtFirstRun=4;HideFirstRunExperience=1}
}
function Get-EdgePolicyMask($Policy,$Owner) {
    $mask=Read-WidgetDword $Owner 'EdgePolicyOwned141'
    if($null -eq $mask){return 0}
    $defaults=Get-EdgeDefaults
    $names=@($defaults.Keys)
    if($mask -lt 1 -or $mask -ge (1 -shl $names.Count)){return -1}
    for($i=0;$i -lt $names.Count;$i++){
        if(($mask -band (1 -shl $i)) -and (Read-WidgetDword $Policy $names[$i]) -ne $defaults[$names[$i]]){return -1}
    }
    return $mask
}
function New-EdgeTransaction {
    Initialize-WidgetTransaction
    return [FahaWidgetTransaction]::new($true)
}
function Set-EdgeDefaults {
    $defaults=Get-EdgeDefaults
    $names=@($defaults.Keys)
    $tx=New-EdgeTransaction
    try{
        if($tx.Owner.GetValueNames() -contains 'EdgePolicyOwned141'){throw 'Existing Edge policy marker.'}
        $mask=0
        for($i=0;$i -lt $names.Count;$i++){
            $name=$names[$i]
            if($tx.Policy.GetValueNames() -contains $name){Record $name 'SkippedExistingPolicy' $null;continue}
            if($name -eq 'HideFirstRunExperience' -and
               (Read-WidgetDword $tx.Policy 'AutoImportAtFirstRun') -ne 4){
                Record $name 'SkippedExistingPolicy' 'Keep first-run consent with existing import policy'
                continue
            }
            Record $name 'Before' @{Original=$null;Proposed=$defaults[$name]}
            $tx.Policy.SetValue($name,$defaults[$name],[Microsoft.Win32.RegistryValueKind]::DWord)
            $mask=$mask -bor (1 -shl $i)
        }
        if(!$mask){return}
        $tx.Owner.SetValue('EdgePolicyOwned141',$mask,[Microsoft.Win32.RegistryValueKind]::DWord)
        if((Get-EdgePolicyMask $tx.Policy $tx.Owner) -ne $mask){throw 'Unconfirmed staged Edge default.'}
        $tx.Commit()
    }finally{$tx.Dispose()}
    if((Read-EdgePolicyMask) -ne $mask){throw 'Unconfirmed Edge default.'}
    for($i=0;$i -lt $names.Count;$i++){
        if($mask -band (1 -shl $i)){Record $names[$i] 'Verified' $defaults[$names[$i]]}
    }
}
function Read-EdgePolicyMask([int]$Removed=0) {
    $policy=$script:machine.OpenSubKey('SOFTWARE\Policies\Microsoft\Edge',$false)
    try{
        $owner=$script:machine.OpenSubKey('SOFTWARE\FahaOS\Personal',$false)
        try{
            if($Removed -and $policy){
                $names=@((Get-EdgeDefaults).Keys)
                for($i=0;$i -lt $names.Count;$i++){
                    if(($Removed -band (1 -shl $i)) -and $policy.GetValueNames() -contains $names[$i]){return -1}
                }
            }
            return Get-EdgePolicyMask $policy $owner
        }finally{if($owner){$owner.Dispose()}}
    }finally{if($policy){$policy.Dispose()}}
}
function Restore-EdgeDefaults {
    if(Test-WidgetPolicyManaged){return 2}
    $mask=Read-EdgePolicyMask
    if($mask -lt 0){return 4}
    if(!$mask){return 0}
    if(!(Request-WidgetPolicy 'RestoreEdge')){return 3}
    if(Test-WidgetPolicyManaged){return 2}
    $tx=New-EdgeTransaction
    try{
        if((Get-EdgePolicyMask $tx.Policy $tx.Owner) -ne $mask){return 4}
        $names=@((Get-EdgeDefaults).Keys)
        for($i=0;$i -lt $names.Count;$i++){
            if($mask -band (1 -shl $i)){
                $tx.Policy.DeleteValue($names[$i],$true)
                if($tx.Policy.GetValueNames() -contains $names[$i]){throw 'Unconfirmed staged Edge removal.'}
            }
        }
        $tx.Owner.DeleteValue('EdgePolicyOwned141',$true)
        if($tx.Owner.GetValueNames() -contains 'EdgePolicyOwned141'){throw 'Unconfirmed Edge marker removal.'}
        $tx.Commit()
    }finally{$tx.Dispose()}
    if((Read-EdgePolicyMask $mask) -ne 0){throw 'Unconfirmed Edge removal.'}
    return 0
}
