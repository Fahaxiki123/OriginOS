# 1.4.1 新装复查

此目录仅用于 QEMU 验收，不随系统安装。用户入口见 [Release141](../Release141/README.md)。工程保留本机已有的 7-Zip、ADK、WHPX、QEMU 和测试固件。控制器只接受 tmp\InstallCheck\standalone141，拒绝替换已有虚拟盘，不接入网络或共享目录。测试机无物理设备直通。

1. 安装用只读兼容盘由 [VMSetup](../Release141/VMSetup/Build.ps1) 生成，ASCII 路径为 tmp\InstallCheck\winpe141.iso。运行 [Build-Probe.ps1](Build-Probe.ps1) 生成另一张独立只读验收光盘。脚本不覆盖已有文件。
2. [console.mjs](console.mjs) 用参数 standalone141 whpx cd secwhpx 和发布摘要、ISO 字节数启动独立空盘。[send.mjs](send.mjs) 只把指令送至当前实验机，按键和截图不作用于宿主。用中国地区、微软拼音、跳过第二键盘创建断网测试账户。退出两张安装光盘。
3. 截图桌面及任务栏键盘列表，接入验收光盘并在已安装来宾执行 sample.cmd。测试窗只读取活动键盘布局，向虚拟串口报告读值。连续两次发送 Ctrl+Shift，各等待界面刷新。关闭测试窗后重启并重复。该窗口不会出现在正常安装中。
4. 从仓库根目录运行 python -B -X utf8 Tests/Lab141/verify_input.py --final 核实两个独立开机时段的主题、输入法标识和活动布局往返记录。关机后运行 pwsh -NoProfile -File Tests/Lab141/Verify-Installed.ps1 独占只读核对桌面和个人文件。已有验收盘时不重跑空盘创建。
5. [独立介质检查](../Input141/verify_media.py)另核对 USB 分片、镜像和正式启动器。真实 USB 启动仍需单独确认。