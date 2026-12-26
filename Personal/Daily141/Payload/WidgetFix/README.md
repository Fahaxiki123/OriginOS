# FahaOS 自用版 1.4.1 小组件工具

适用于 Windows 11 26H2 专业版。请从 `C:\Program Files\FahaOS\Personal\WidgetFix` 运行。工具会核对安装和系统阶段记录，支持版本标记相互匹配的自用版 1.4.1。新安装时不会自动切换。管理脚本依赖同目录的 `PolicyCore.ps1`。移除归属匹配的整机策略时允许可识别的后续专业版构建。

| 目标 | 双击运行 | 影响范围 |
| --- | --- | --- |
| 只隐藏任务栏按钮，保留 Win + W | **Fix.cmd** | 当前已建档账户，无需管理员权限 |
| 禁用小组件面板 | **Disable-WidgetsFeature.cmd** | 整台电脑，需管理员确认 |
| 撤回本工具的禁用策略 | **Restore-WidgetsFeature.cmd** | 整台电脑，保留各账户原先的任务栏开关 |

## 关闭小组件

1. 用已建档的账户双击 **Fix.cmd**。其他账户可直接在系统设置中手动切换。若要应用整套桌面偏好，请先阅读上级目录的说明并自行确认 `Apply-Desktop.cmd`。
2. 工具打开「设置 → 个性化 → 任务栏」。如果「小组件」已关闭，直接保留。只有确认框显示要关闭此账户的小组件并选择「是」，工具才会操作一次。默认选择「否」。确认期间请勿同时手动切换。
3. 查看控制台的回读结果。识别失败或结果未确认时，请在保留的任务栏设置页查看「小组件」，如仍开启可手动关闭。若有管理策略，请遵循系统限制。
4. 再次登录后复查此开关。要恢复显示，可在同一设置页手动开启。

工具仅通过[任务栏设置页](https://learn.microsoft.com/en-us/windows/apps/develop/launch/launch-settings#personalization)的 [UI Automation TogglePattern](https://learn.microsoft.com/en-us/dotnet/api/system.windows.automation.togglepattern.toggle) 操作。它不直接写注册表，不调整权限、保护服务或安全策略，不使用键盘模拟或屏幕坐标，不重启 Explorer。脚本不会修改原镜像或原有安装记录。

## 管理员策略

选择禁用或恢复后，按系统提示授权，再确认弹窗中的操作。默认选择「否」。在控制台查看回读结果，变更后注销或重启，并用 Win + W 复核。无需主动重启资源管理器。

禁用时，仅在策略和归属标记都不存在的情况下，将 `HKLM\SOFTWARE\Policies\Microsoft\Dsh\AllowNewsAndInterests` 设为 DWORD 0，将 `HKLM\SOFTWARE\FahaOS\Personal\WidgetsPolicyOwned` 设为 DWORD 1。恢复仅在两个值的类型和内容都相符时移除这两个值。两项通过同一注册表事务提交。工具不会删除整个策略键。其他管理员后来写入完全相同的两个值时，无法仅凭现值判断来源。

| 退出码 | 含义 |
| --- | --- |
| 0 | 已核对目标状态，或原本已符合 |
| 1 | 未确认结果，请检查版本、权限、值类型和安装记录 |
| 2 | 检测到组织管理或管理状态不明 |
| 3 | 已取消 |
| 4 | 已有其他策略、标记不匹配或确认期间状态发生变化 |