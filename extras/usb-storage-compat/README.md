# H1 USB 磁盘兼容工具

用于 H1 进入普通 USB 磁盘模式后，电脑上的盘符反复出现、消失的特定兼容问题。它调整电脑的 USBSTOR 设备兼容位，跳过旧设备可能无法处理的一项初始化探测。

## 使用

从 [Releases](https://github.com/HelloClyde/BBKH1-Recovery/releases) 中独立的 `usb-storage-v*` 版本下载 `H1-USB-storage-compat-v1.0.1.zip`，不需要下载完整恢复固件。

将 ZIP **全部解压**到一个可长期保留的目录。先拔下 H1 的 USB，然后：

| 双击文件 | 作用 |
| --- | --- |
| **开启USB磁盘兼容.cmd** | 按 Windows 提示允许管理员操作，自动保存原设置并开启兼容位 |
| **恢复原设置.cmd** | 使用本目录的首次备份还原 |
| **查看当前状态.cmd** | 查看开关、驱动版本和备份是否存在；不提权、不改设置 |

开启或恢复后重新连接 H1。若 H1 仍停在连接界面，先按正常方式关机重启，再尝试 USB 磁盘连接。**保留整个工具目录，特别是 `h1-compatibility-original.json`，以后恢复需要它。**

无需手动打开管理员 PowerShell，也无需输入命令。管理员授权仍由 Windows 的 UAC 弹窗完成，取消则不会继续操作。

## 适用范围

- 匹配 **VID 07C4、PID A4A5 的 USBSTOR 设备**，同标识的其它设备也会匹配，不按序列号区分。
- 这是普通磁盘连接设置。USB Boot 的 `601A:4740`、烧录 BURN 的 `0888:A880` 使用另一套流程，仍使用仓库里的恢复工具。
- 不安装或替换驱动，不修改固件和设备文件，不格式化磁盘，也不会改变固件隐藏 A 盘的策略。
- 原附件报告在 **H1 V1.41 / Windows 10 x64 19045 / USBSTOR 10.0.19041.4355** 上验证了短时间读取和重连。原始抓包和测试文件未附在附件内，**本次没有重新验证设备读写、稳定性或其它固件版本**。
- 我们另外只读检查了本机 `10.0.19041.4355` 驱动，确认相应位可跳过相关探测分支。这是静态代码证据，不是实机测试通过。

## 备份与保护

首次备份自动保存在脚本旁，之后不覆盖。重复启用、重复恢复会识别已有状态。原值里的其它兼容位保留；外部改动、错误备份、另一套 Windows 的备份或冲突位会阻止自动修改。写入后再次读取核对。

兼容原脚本中**带 MachineId** 的备份。无安装标识的更早备份不自动接受，请保留并用原始工具处理。备份包含 Windows 安装标识，只保留在本机，不随源码或发布 ZIP 上传。

## 开发与预览

只预览操作，不写注册表或备份：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\h1-usb-compat.ps1 -Action Enable -WhatIf
```

测试使用内存中的假注册表和临时文件，不写 HKLM，也不访问 H1：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests.ps1
```

开发者打包（Python 3.11+，无第三方依赖）：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests.ps1 -OutputFile ps51.json
pwsh.exe -NoProfile -File .\tests.ps1 -OutputFile ps7.json
python .\package.py --report ps51.json --report ps7.json
```

从仓库构建时先进入 `extras/usb-storage-compat`。测试只在系统临时目录创建样例备份；打包使用固定文件清单，不收录任何真实设置备份。CI 同样测试两种 PowerShell，再发布同一份通过校验的 ZIP。下载包内 `SHA256.json` 列出文件散列，Release 的 `SHA256SUMS.txt` 校验最终 ZIP。

需要 64 位 Windows 和系统自带的 Windows PowerShell 5.1。CMD 会选择 64 位宿主。`ExecutionPolicy Bypass` 只作用于启动的 PowerShell 进程，不改变系统执行策略。

变更位置：`HKLM\SYSTEM\CurrentControlSet\Control\USBSTOR\07C4A4A5` 下的 DWORD `DeviceHackFlags`，按位合并 `0x20000000`。来源与证据边界见 [SOURCE.md](SOURCE.md)。新实现采用仓库的 GPL-3.0-or-later；原附件不随包重新分发。
