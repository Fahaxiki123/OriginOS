# 起源OS

**Windows 11 中文桌面定制与装机工具 · 1.4.1**

首次登录就使用浅色任务栏和开始菜单。按 **Ctrl + Shift** 在微软拼音和美式键盘之间切换。日常操作都在 Windows 设置里完成，没有额外的控制中心。软件安装包可以随安装介质放到公共桌面，按需双击安装。

本项目基于 Windows 11 专业版 26H2 简体中文环境开发。公开仓库提供 PowerShell 脚本、安装目录生成工具、虚拟机启动器和测试源码。Windows 安装镜像、驱动、第三方安装包、虚拟硬盘和个人数据均需由使用者自行准备。旧项目名 **FahaOS** 保留在部分路径和校验标记里，便于核对历史版本。

## 从这里开始

在 Windows 上打开 PowerShell 7.2 或更高版本，在仓库根目录执行以下命令。生成目录和运行隔离测试无须管理员权限。

~~~powershell
pwsh -NoProfile -File .\New-InstallOverlay.ps1
~~~

这条命令会在 `out\OriginOS-1.4.1\` 下生成并核验 18 个文件，包括应答文件以及 17 个用于首次安装和设置撤回的文件。它只生成目录，不启动安装、不修改当前桌面、不写入启动盘。若目标已存在，使用另一个 `-BuildName`。

| 想做什么 | 查看 |
|---|---|
| 了解首登会改哪些设置及如何撤回 | [设置说明](Personal/Daily141/Payload/Readme.md) · [实现与边界](Personal/Daily141/README.md) |
| 查看中英输入切换实现 | [Input.ps1](Personal/Daily141/Payload/Input.ps1) · [隔离测试](Personal/Daily141/Verify-Input.ps1) |
| 检查安装应答与设备加密选项 | [Answer.xml](Personal/Setup/Answer.xml) |
| 准备桌面安装文件 | [本地安装包核对表](Software/desktop-packages.json) |
| 理解介质构建与发布校验 | [参考构建脚本](Personal/Build/Build-Input141.ps1) · [独立核验](Tests/Input141/verify_media.py) |
| 查看虚拟机及键盘验收方法 | [启动器](Tests/Release141/README.md) · [新装复查](Tests/Lab141/README.md) |

## 使用前请确认

**使用应答文件前请先阅读 [Answer.xml](Personal/Setup/Answer.xml)。** 其中保留了自用版的设备加密选项 `PreventDeviceEncryption=true`，请求在新装时不自动启用设备加密，并隐藏部分联网和在线账户引导。请按自己的安全需求审查，安装后核对实际加密状态。安装前先备份资料和恢复密钥。

- 保留手动许可、选盘、建账户和隐私选项。切勿在日常电脑上直接运行安装阶段脚本。
- 选择中国地区与微软拼音，第二个键盘布局可跳过。首次登录会给标准的单拼音配置补上美式键盘。已有其他语言、输入法或自定义快捷键时优先保留。Win + 空格可查看列表。
- 默认不自动安装软件。可指定 `-InstallerDirectory` 指向与核对表完全匹配的本地安装包目录。会先检查文件名和 SHA-256，再把 15 个原件复制到 `sources\$OEM$\$1\Users\Public\Desktop\常用软件安装包`。版本不一致时停止。没有准备安装包也可以只生成设置文件。
- 完整 ISO 构建脚本保留了对历史 1.4.0 本地构建树、清单、ADK 和 7-Zip 的校验。仅克隆源码无法直接复刻原版 ISO。虚拟机测试另依赖本地 QEMU、固件、独立空盘和自备介质。安装兼容辅助盘只限隔离的 QEMU 来宾。

## 运行隔离测试

先运行上面的生成命令。在 Windows PowerShell 5.1 和 Node.js 26 环境下，可分别检查桌面设置、快捷键、撤回逻辑和虚拟盘保护。

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Personal\Daily141\Verify-Desktop.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Personal\Daily141\Verify-Input.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Personal\Daily141\Verify-Policy.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Personal\Daily141\Verify-Stages.ps1
node --test Tests/Release141/launcher.test.mjs
~~~

1.4.1 的本地参考镜像经过断网空盘安装与重启验证。两次均实测中文 → 英语 → 中文，任务栏和开始菜单保持浅色。实体机驱动、游戏兼容性及录屏效果仍需在实际设备上验证。