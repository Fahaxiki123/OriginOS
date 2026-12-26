# FahaOS 1.4.1 虚拟机

启动我的系统（本机构建产物） · 体验全新系统（本机构建产物） · 高级选项（本机构建产物） · [使用说明](使用说明.txt)

日常入口保留原有个人盘。预览使用独立的 1.4.1 验收盘，三个日常入口均禁用网卡和剪贴板共享。软件安装文件已在来宾公共桌面，启动时无需加载旧版软件光盘。

| 入口 | 虚拟盘与固件 | 安装光盘 |
|---|---|---|
| 启动我的系统 | 选择已有的 self135、self140 或 self141 系列。只有一块时直接启动，多块时按序号选择 | 无 |
| 体验全新系统 | standalone141 的临时快照，每次复制独立的 nvram.fd，关闭后移除副本 | 无 |
| 高级选项中的重新安装系统 | 只新建 self141 或带序号的新目录。已有个人盘时，先输入 Y，再输入新盘名称。原盘不接入 | 1.4.1 安装 ISO 和来宾辅助盘，只读 |

## 安装保护

[磁盘选择](vm-disks.mjs)在确认后才校验介质。创建新盘前再次检查个人目录列表，独占创建目录和文件。原有个人目录即使缺少文件也会保留。没有从安装模式指向已有盘的参数。找不到预览盘时停止启动。

[启动器](launcher.mjs)使用本地固定的 QEMU、WHPX 和 GTK，关闭 OpenGL 和悬停捕获。开机前暂停虚拟 CPU，用 QMP 核验虚拟介质、访问权限及预览快照链。系统盘要求无外部依赖、容量为 96 GiB 的 QCOW2 v3 映像。安装和预览不访问个人盘内容。

仅安装分支识别中文 WinPE 画面并发送按键。[辅助盘脚本](VMSetup/go.cmd)检查 MiniNT、QEMU、卷标、安装文件、1.4.1 标记和固定文件大小，只在来宾 WinPE 内临时处理 TPM 与安全启动检查。停在许可页，由使用者自行确认许可、目标虚拟盘和后续设置。页面不符或检测到重启时停止自动输入。辅助盘不进入实体机镜像。

## 构建与复测

保留项目目录结构。在仓库根目录使用 PowerShell 7、本机 Node.js 26 和现有便携 QEMU。重制辅助盘使用 [VMSetup/Build.ps1](VMSetup/Build.ps1)，该命令拒绝覆盖已有光盘。重新封装后须独立核验两张光盘，更新启动器中的固定 SHA-256，再运行 [Publish.ps1](Publish.ps1)。发布脚本只创建缺失的入口并校验已有文件，不覆盖有差异的版本。

| 在仓库根目录执行 | 范围 |
|---|---|
| `node --test Tests/Release141/launcher.test.mjs` | 独立夹具。校验取消、二次确认、目录竞争、旧盘选择、预览隔离和异常磁盘 |
| `node Tests/Release141/launcher.mjs boot --test` | 独立新建空盘，只做暂停状态下的设备检查，不启动个人盘 |
| `node Tests/Release141/launcher.mjs setup --test` | 独立空盘和两张只读光盘，暂停检查 |
| `node Tests/Release141/launcher.mjs setup --test-license` | 独立空盘，无窗口启动至许可页，截图后自动退出 |
| `node Tests/Release141/launcher.mjs setup --test-window` | 同一许可检查，使用可见 GTK 窗口，测试中请勿输入 |
| `node Tests/Release141/launcher.mjs view --test` | 暂停检查独立预览快照，需要已关机的 standalone141 |
| `node Tests/Release141/launcher.mjs view --test-snapshot` | 无窗口运行预览 90 秒，留取四张截图，前后复算验收盘与固件大小、修改时间和 SHA-256。需另看截图判断是否到达桌面 |
| `node Tests/Release141/launcher.mjs view --test-layout` | 在同样的无窗口隔离快照中打开“运行”输入框，记录两次 Ctrl+Shift 前后的任务栏，再按 Win+空格记录键盘列表。没有执行命令，需人工核对截图。日常入口不发送这些按键 |

复测在 tmp/InstallCheck 下新建独立测试目录，日志记录设备、页面和退出状态。无窗口许可截图不能证明 GTK 窗口响应或实机安装兼容性。详见本轮实测（本机构建产物）。
