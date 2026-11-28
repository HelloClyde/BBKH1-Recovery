# H1 宠物金币工具

适用机型为步步高 H1 / Y100，系统版本为官方 V1.41。系统恢复完成并正常进入桌面后，可用普通 USB 磁盘模式安装。

## 快速开始

1. 从[金币工具 Release](https://github.com/HelloClyde/BBKH1-Recovery/releases/tag/pet-coins-v1.0.0)下载 `H1PetCoins.bda`，或解压安装 ZIP。
2. 把 `H1PetCoins.bda` 复制到 H1 内置盘的 `应用/程序/`，然后安全弹出。
3. 从桌面「其它」打开「宠物金币」。触屏或用方向键和确认键操作，按返回键退出。

| 按钮 | 作用 |
| --- | --- |
| 设为 21 亿 | 把余额设为 2,100,000,000，并写档 |
| 设为 999,999,999 | 把余额设为九个 9，并写档 |
| 撤销上次 | 恢复本次打开工具后最近一次修改前的余额，并写档 |
| 保存当前 | 把当前内存余额写档，适合保存刚在原版商店赚到的金币 |
| 退出 | 返回桌面 |

工具同时显示运行余额和存档余额。写档并回读校验成功后，原版商店即可读取新余额。21 亿低于固件的有符号整数上限 47,483,647，继续加金币超过该余量时原版仍会溢出。

已有存档记录原样保留，最近一次替换前的文件备份为同目录下的 `H1PETOLD.BAK`。首次在空档写入会创建一条「金币工具」零时长记录，使 V1.41 开机时能读取该存档。

## 截图与验证

![21 亿预设写入后，运行余额与磁盘余额均为 2,100,000,000](screenshot.png)

截图来自官方 V1.41 固件的 QEMU bbkh1 模拟器。实际验证了两档写入、撤销、原版商店买卖和重启读档。从 21 亿卖出价值 10 的物品后，重启读回 2,100,000,010。实体机尚未验证。

发布的 BDA 为 39,892 字节，SHA-256 为 `242834789bb4d1f4b7b5f4f126073748d061b2a03ce212c4ba6617082045671c`。

## 构建依赖

安装成品只需要对应的 H1 和 USB 数据连接。开发构建使用 Python 3.11、Pillow 12.3.0、MIPS 小端 GNU 工具链，验证时使用 GCC 15.2.0。工具链的 `bin` 目录须提供 `mipsel-none-elf-gcc`、`mipsel-none-elf-ld` 和 `mipsel-none-elf-objcopy`。

从恢复仓库根目录开始：

```powershell
cd extras/pet-coins
git clone --config core.autocrlf=false https://github.com/MrDefinition1999/bbk-h1-bda-sdk.git sdk
git -C sdk checkout --detach 067fe072477861dfc8949d7b1a55279fb92d2548
git -C sdk apply ../sdk-v141-power.patch
python -m pip install Pillow==12.3.0
python build.py --toolchain C:/toolchains/mipsel-none-elf/bin
```

将工具链目录换成本机路径。输出为 `extras/pet-coins/dist/H1PetCoins.bda`。PNG 和点阵字形已随源码收录，构建时直接使用。

## 感谢与许可

感谢 MrDefinition1999 和 H1 BDA SDK 贡献者，以及 TakWolf 和 Fusion Pixel Font 贡献者。工具自有代码沿用仓库的 [GPL-3.0-or-later](../../LICENSE)。SDK 和随附的 SDK 补丁采用 [Apache-2.0](SDK-LICENSE.txt)，版权声明见 [SDK-NOTICE.txt](SDK-NOTICE.txt)。界面采用 Fusion Pixel 12px 2026.11.10 的字形子集，见 [SIL OFL 1.1](FONT-LICENSE.txt)。
