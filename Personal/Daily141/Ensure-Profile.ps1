#requires -Version 7.2
# 起源OS 1.4.1 通用设置。默认只验证，加 -CreateIfMissing 可补齐缺少的发布预设。
# 此命令仅处理相邻的 Payload/Faha.json，不应用桌面设置。
[CmdletBinding()]
param([switch]$CreateIfMissing)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$expected='1A403777802B2C2AB518EBD9C65B9F82B1C1F02BF82AC380BB2ABDAE447DE689'

function Assert-ProfileDirectory([string]$Path){
    for($folder=[IO.DirectoryInfo]::new($Path);$folder;$folder=$folder.Parent){
        $folder.Refresh()
        if(!$folder.Exists -or $folder.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or $null -ne $folder.LinkTarget){
            throw '设置目录不存在或路径含重定向，已停止。'
        }
    }
}

# 固定 48 个发布条目，仅包含标识、说明和预设值。
$items=@(
    [ordered]@{id='EXT'; name='已知文件的后缀'; value='显示'}
    [ordered]@{id='D01'; name='右键菜单打开哪一层'; value='一步展开完整菜单'}
    [ordered]@{id='D02'; name='桌面上要哪些系统图标'; value='此电脑和回收站'}
    [ordered]@{id='E06'; name='Edge 浏览器入口与 WebView2'; value='保留桌面快捷方式'}
    [ordered]@{id='D06'; name='Win + V 是否显示复制历史'; value='开启'}
    [ordered]@{id='CLIPSYNC'; name='剪贴板跨设备同步'; value='关闭'}
    [ordered]@{id='D07'; name='主题使用浅色还是深色'; value='系统浅色、应用浅色'}
    [ordered]@{id='ALIGN'; name='任务栏图标位置'; value='靠左'}
    [ordered]@{id='SEARCH'; name='任务栏搜索入口'; value='只留图标'}
    [ordered]@{id='WIDGETS'; name='天气和小组件'; value='隐藏'}
    [ordered]@{id='TASKVIEW'; name='任务视图按钮'; value='隐藏'}
    [ordered]@{id='COPILOT'; name='Copilot 任务栏入口'; value='隐藏'}
    [ordered]@{id='OPEN'; name='Win + E 默认打开位置'; value='此电脑'}
    [ordered]@{id='PROMO'; name='开始菜单技巧与推广'; value='关闭'}
    [ordered]@{id='RECENT'; name='最近打开的文档'; value='显示'}
    [ordered]@{id='NEWAPPS'; name='最近添加的应用'; value='显示'}
    [ordered]@{id='HIGHLIGHTS'; name='搜索要点'; value='隐藏'}
    [ordered]@{id='WEBSEARCH'; name='搜索结果范围'; value='优先本机'}
    [ordered]@{id='LOCKSCREEN'; name='锁屏背景'; value='固定图片'}
    [ordered]@{id='LOCKTIPS'; name='锁屏花絮与提示'; value='关闭'}
    [ordered]@{id='TIPS'; name='使用 Windows 时的技巧与建议'; value='关闭'}
    [ordered]@{id='WELCOME'; name='更新后的欢迎介绍'; value='关闭'}
    [ordered]@{id='G01'; name='游戏时是否自动静音普通通知'; value='游戏时少打扰'}
    [ordered]@{id='GAMEMODE'; name='Windows 游戏模式'; value='开启'}
    [ordered]@{id='REPLAY'; name='Windows 后台回录'; value='关闭'}
    [ordered]@{id='CAPTURE'; name='Windows 手动录屏'; value='开启'}
    [ordered]@{id='SHIFT'; name='连按五次 Shift 快捷键'; value='关闭'}
    [ordered]@{id='LONGPATH'; name='长路径支持'; value='开启'}
    [ordered]@{id='SSH'; name='Windows SSH 客户端'; value='开启'}
    [ordered]@{id='HYPERV'; name='Hyper-V'; value='开启'}
    [ordered]@{id='SANDBOX'; name='Windows 沙盒'; value='开启'}
    [ordered]@{id='WSL'; name='适用于 Linux 的 Windows 子系统'; value='维持原版'}
    [ordered]@{id='SPOOLER'; name='打印后台处理服务'; value='可启动'}
    [ordered]@{id='PDF'; name='Microsoft Print to PDF'; value='开启'}
    [ordered]@{id='C19'; name='Microsoft XPS 文档写入器'; value='维持原版'}
    [ordered]@{id='INTERNETPRINT'; name='Internet 打印客户端'; value='关闭'}
    [ordered]@{id='WORKFOLDERS'; name='工作文件夹客户端'; value='关闭'}
    [ordered]@{id='HIBERNATE'; name='休眠方式'; value='完整休眠'}
    [ordered]@{id='DELIVERY'; name='Windows 更新对等共享'; value='关闭'}
    [ordered]@{id='DIAGNOSTICS'; name='可选诊断数据'; value='关闭'}
    [ordered]@{id='ADID'; name='广告 ID'; value='关闭'}
    [ordered]@{id='TAILORED'; name='使用诊断数据的个性化推荐'; value='关闭'}
    [ordered]@{id='FILTER'; name='长按右 Shift 触发筛选键'; value='关闭快捷键'}
    [ordered]@{id='MOUSE'; name='提高指针精确度'; value='关闭加速'}
    [ordered]@{id='COMPACT'; name='文件资源管理器'; value='紧凑视图'}
    [ordered]@{id='FULLPATH'; name='文件夹标题栏'; value='显示完整路径'}
    [ordered]@{id='PROVIDER'; name='文件资源管理器同步提供程序通知'; value='隐藏'}
    [ordered]@{id='SETTINGSADS'; name='设置中的建议内容'; value='减少推荐'}
)
if($items.Count -ne 48 -or @($items.id | Sort-Object -Unique).Count -ne 48){throw '发布条目数量错误或标识重复。'}
$profile=[ordered]@{schema='FahaOS.profile.1.4';items=$items}
# 规范为无 BOM 的 UTF-8、CRLF 和无末尾换行，保持 1.4.1 的字节摘要。
$json=(ConvertTo-Json -InputObject $profile -Depth 5).Replace([Environment]::NewLine,[string][char]13+[char]10)
$bytes=[Text.Encoding]::UTF8.GetBytes($json)
if([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -cne $expected){
    throw '预设内容与 1.4.1 发布摘要不匹配。未创建文件。'
}

Assert-ProfileDirectory $PSScriptRoot
$scriptFile=Get-Item -LiteralPath $PSCommandPath -Force
if($scriptFile.LinkType -or $scriptFile.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)){throw '请使用本地脚本原件。'}
$destination=Join-Path $PSScriptRoot 'Payload'
$folder=[IO.DirectoryInfo]::new($destination)
if($null -ne $folder.LinkTarget){throw '拒绝使用重定向的 Payload 目录。'}
if(!$folder.Exists -and $CreateIfMissing){[void][IO.Directory]::CreateDirectory($destination)}
Assert-ProfileDirectory $destination
$path=Join-Path $destination 'Faha.json'
$file=[IO.FileInfo]::new($path)
if($null -ne $file.LinkTarget -or [IO.Directory]::Exists($path)){throw '拒绝使用重定向文件或同名目录。'}
if(!$file.Exists){
    if(!$CreateIfMissing){throw '缺少 Payload/Faha.json。使用 -CreateIfMissing 创建通用预设。'}
    $writer=[IO.File]::Open($path,'CreateNew','Write','None')
    try{$writer.Write($bytes,0,$bytes.Length);$writer.Flush($true)}finally{$writer.Dispose()}
}
Assert-ProfileDirectory $destination
$actual=Get-Item -LiteralPath $path -Force
if($actual.PSIsContainer -or $actual.LinkType -or $actual.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)){
    throw '拒绝重定向或硬链接。'
}
if($actual.Length -ne $bytes.Length -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $expected){
    throw '已保留原文件。现有配置不同于 1.4.1 通用预设。'
}
Write-Output "PASS 48 profile entries, SHA-256 $expected"
