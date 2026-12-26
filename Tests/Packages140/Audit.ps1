#requires -Version 7
[CmdletBinding()]param([switch]$Sample)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$source=Join-Path $root 'output\VM-Media\Desktop-Packages-135.json'
$digest=(Get-FileHash -LiteralPath $source).Hash
if($digest -cne 'FECE835896D8FE2CE6E89DA050308D7C21798DAA84D76C0B11CE0B1DFCEE835E'){throw 'Unexpected desktop manifest'}
$folder=Join-Path $root 'output\常用软件安装包'
$ref=(Get-Content -LiteralPath $source -Raw -Encoding UTF8|ConvertFrom-Json).Files
if($ref.Count -ne 15 -or (Compare-Object $ref.Name (Get-ChildItem -LiteralPath $folder -Force).Name -CaseSensitive)){throw 'Unexpected desktop files'}
$catalog=(Get-Content -LiteralPath (Join-Path $root 'Software\Catalog.lock.json') -Raw -Encoding UTF8|ConvertFrom-Json).items
$records=foreach($app in $ref){
 if($Sample -and $app.Id -notin '7zip','qq','node'){continue}
 $f=Get-Item -LiteralPath (Join-Path $folder $app.Name)
 if($f.Length -ne $app.Length -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw $app.Id}
 $hash=(Get-FileHash -LiteralPath $f.FullName).Hash
 if($hash -cne $app.SHA256){throw $app.Id}
 $sig=Get-AuthenticodeSignature -LiteralPath $f.FullName
 $signer=if($sig.SignerCertificate){$sig.SignerCertificate.GetNameInfo('SimpleName',$false)}else{''}
 $item=$catalog | Where-Object id -CEQ $app.Id
 $expected=if($app.Id -eq 'qq'){'Tencent Technology (Shenzhen) Company Limited'}else{$item.signer}
 $state=if($expected){'Valid'}else{'NotSigned'}
 if($sig.Status.ToString() -ne $state -or $expected -ine $signer){throw ('{0} signature {1} signer {2}' -f $app.Name,$sig.Status,$signer)}
 [pscustomobject][ordered]@{Name=$app.Name;Id=$app.Id;Version=$app.Version;Bytes=$f.Length;SHA256=$hash;Status=$sig.Status.ToString();Signer=$signer;Homepage=$item.homepage}
}
$records|Format-Table Name,Status,Signer
if(!$Sample){
 $result=Join-Path $root 'output\日常自用版验收\软件'
 [void][IO.Directory]::CreateDirectory($result)
 [ordered]@{ManifestHash=$digest;At=(Get-Date).ToString('o');Count=$records.Count;TotalBytes=[long]($records|Measure-Object Bytes -Sum).Sum;Files=$records} |
   ConvertTo-Json -Depth 5|Out-File -LiteralPath (Join-Path $result '文件核验.json') -Encoding utf8 -NoClobber
}
