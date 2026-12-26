# 1.4.1 浅色桌面和中英键盘

新装 Windows 的界面仍是简体中文。任务栏、开始菜单和应用使用浅色。默认账户只带微软拼音时，首次登录会添加英语（美国）美式键盘。按 Ctrl + Shift 在两个输入语言间切换。Win + 空格可以查看列表。中文输入法单独按 Shift 的行为仍由微软拼音管理。

- [Desktop.ps1](Payload/Desktop.ps1) 负责桌面模板与首登，SystemUsesLightTheme 和 AppsUseLightTheme 均设为 1。设置记录由默认模板和个人账户分别保存。
- [Input.ps1](Payload/Input.ps1) 只在已验证的登录用户上下文中调用。通过 [Windows 用户语言列表](https://learn.microsoft.com/en-us/powershell/module/international/set-winuserlanguagelist?view=windowsserver2025-ps)添加美式键盘，保留原来的微软拼音对象、顺序与 Windows 显示语言。快捷键采用 Language Hotkey、Hotkey、Layout Hotkey 三项字符串 2、2、3，并调用 [SPI_SETLANGTOGGLE](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-systemparametersinfow) 通知 Windows 重读快捷键。遇到其他语言、自定义输入法、默认输入法覆盖或不能确认的组合时保留已有设置。
- 个人键盘记录与 Desktop-User.json 同目录，文件名为 Input-User.json。首次登录或后建用户主动建档时处理一次。打开 Undo-Desktop.cmd 撤回时，代码会核对账户归属、当前语言和快捷键是否仍与原操作匹配。用户已修改过的值优先保留。具体使用方式见 [个人说明](Payload/Readme.md)。

## 构建与复验

使用 [Build-Input141.ps1](../Build/Build-Input141.ps1) 从已核验的 1.4.0 纯净树重新封装。Payload 下 10 个同名文件更新，新增 Input.ps1，另外 6 个个人文件和 15 个软件原件保持不变。构建默认不部署控制中心。忽略的 Faha.json 由 [Ensure-Profile.ps1](Ensure-Profile.ps1) 从 48 项内置的公开预设生成。使用 PowerShell 7 核对，文件缺失时加 -CreateIfMissing。

Verify-Desktop.ps1、Verify-Input.ps1、Verify-Stages.ps1 和 Verify-Policy.ps1 均使用隔离模拟对象。正式来宾的键盘与外观证据见空盘试装（本机构建产物）。