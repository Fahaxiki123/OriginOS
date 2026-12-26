# 关机后提取来宾验收结果

工具只读取本次 QEMU 测试卷中的 C:\FahaTest。读取期间独占打开磁盘文件。禁止在虚拟机、电源状态保存或其他程序仍持有该文件时运行。**不挂载映像、不接入物理设备、不解密，也不进行文件系统修复。**

## 提取

在 D:\Win11 下的普通 PowerShell 运行。把变量值改成已关机的测试目录名（仅 ASCII 字母、数字、点、连字符和下划线，不接受路径）。

```powershell
$vm = 'VM目录名'
$tool = '.\Tests\GuestRead\bin\Release\net10.0\GuestRead.dll'
dotnet $tool extract $vm
```

输入严格固定为 `D:\Win11\tmp\InstallCheck\<name>\system.qcow2`。输出严格固定为 `D:\Win11\tmp\InstallCheck\extracted\<name>`。只导出 FahaTest 第一层由 GuestCheck 产生的 User-年月日-时分秒-毫秒 或 Admin-年月日-时分秒-毫秒 文件，扩展名仅能为 json 或 txt，单个上限 1 MiB，总量上限 16 MiB。严格校验 UTF-8 编码（有无 BOM 均可）、角色、格式和报告字段，拒绝明显的标识与敏感文字。安装日志信号仅允许指定 Panther 项的四种行数计数，不接受原始内容。输出与输入比对，打印各文件 SHA-256。重跑时仅允许保留内容完全相同的已存在文件。

标准方式通过 DiscUtils.Ntfs 0.16.13 只读访问。如果 Windows 生成的 NTFS 元数据不受支持，或者 DiscUtils 把 8.3 别名识别为重复链接，可使用独立的针对性 NTFS 索引读取器。

```powershell
dotnet $tool extract $vm --direct
```

这一模式只沿 NTFS 根目录和 FahaTest 的活动目录索引访问目标。检查 FILE/INDX 修复数组、父目录与记录序号、非驻留数据运行列表、文件路径与链接。拒绝稀疏、压缩、重定向或加密报告。两个读取器都对同一组报告名称和内容执行检查，不会导出其他目录，不扫描用户数据或日志。不得通过指向宿主文件系统的路径替代虚拟工作卷。

## 适用条件

- 标准无父盘、无快照的 96 GiB QCOW2 v3，64 KiB 簇、默认 L2、无外部数据、非加密、无损坏标志。
- GPT 512 字节逻辑扇区、128 项分区表，主表与备份均通过 CRC 校验，具有 EFI、MSR、Windows、恢复四个分区。选择唯一大于 80 GiB 的基本数据分区，并报告其是否与实验安装器的 96,237 MiB 目标一致。
- 支持未加密 NTFS。若磁盘加密、分区布局或文件不符，停止并在隔离来宾内核对。程序不读取保护器或恢复密钥。
- 提取成功只代表报告可读。还须核实 User 与 Admin 是否齐全、ProblemCount、Control 中各项步骤、加密的转换状态和实际安装录像。

## 仅合成样本验证

```powershell
dotnet restore .\Tests\GuestRead\GuestRead.csproj --source "$HOME\.nuget\packages"
dotnet build .\Tests\GuestRead\GuestRead.csproj -c Release --no-restore
dotnet .\Tests\GuestRead\bin\Release\net10.0\GuestRead.dll selftest
```

selftest 仅在 Tests\GuestRead 新建随机名称工作目录。生成独立 144 MiB GPT/NTFS 磁盘，调用已验证的本地 qemu-img.exe 将该文件转换为默认 QCOW2。测试完成后释放本轮样本。包含正常报告、跨簇、分配空洞、目录索引扩展页、嵌套及外部同名文件、文件共享冲突、输入格式和覆盖拦截。测试不触碰 InstallCheck 目录。

格式依据见 [QEMU QCOW2 格式](https://www.qemu.org/docs/master/interop/qcow2.html)、[微软 MFT 说明](https://learn.microsoft.com/en-us/windows/win32/devnotes/master-file-table) 和 [NTFS 属性记录](https://learn.microsoft.com/en-us/windows/win32/devnotes/attribute-record-header)。
