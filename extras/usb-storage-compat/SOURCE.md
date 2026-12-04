# 来源和验证边界

行为分析输入为用户提供的 `BBK-H1-USB兼容脚本.zip`，SHA-256：

`7e4fb1af97d124a89752a9583ded3696cb17121d4b395099017873ab42b86eb7`

附件只有 README 和 PowerShell 脚本，没有 README 提到的测试文件或原始抓包，也没有作者/许可证文件。因此不能从附件确认上游许可、独立复现其抓包统计或把其硬件测试写成本仓库已通过。原始文件不原样纳入仓库；这里的新命令入口、状态规划、原子备份、回读校验及内存测试是重新实现的代码，采用本仓库 GPL-3.0-or-later。

原 README 报告的试验环境为 H1 V1.41、Windows 10 x64 19045、USBSTOR 10.0.19041.4355，范围是约三分钟抓包、两次初始化和同一文件六次读取；没有验证写入、刷机或长期运行。这些作为输入报告保留，不等同于本次验证。

本次另行只读检查了本机 USBSTOR **10.0.19041.4355**（139,632 字节，SHA-256 `36ea09506f72d305e56d4d20a23042fe1df7abf2c8b505501afefcecba860e74`）：读取 `DeviceHackFlags` 的值存入设备标志字段；探测函数检查 `0x30000000`，其中第 29 位（`0x20000000`）使相应探测路径被跳过；被跳过的路径会调用构造 SCSI `0xA2` 的函数。该发现支持兼容设置的方向，但不是微软承诺的跨版本配置接口。没有修改或重新分发驱动二进制。1.0.0 文档将此版本误记为 10.0.19041.1；1.0.1 已更正，脚本代码没有变化。

微软文档说明 USBSTOR 是 USB 大容量存储驱动，以及增强存储和 IEEE 1667/设备存储安全功能的关系；文档本身不证明此私有兼容位在所有版本中的语义：

- https://learn.microsoft.com/en-us/windows-hardware/drivers/install/identifiers-generated-by-usbstor-sys
- https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/ehstor-driver

本次功能检查使用内存注册表适配器及临时备份文件；Windows 真实入口只运行了只读 Status。没有实际启用/还原 HKLM 设置、触发管理员弹窗、安装驱动或访问 H1。UAC 交互和设备效果尚待单独验收。工具没有独立图形界面，暂未收录运行截图。
