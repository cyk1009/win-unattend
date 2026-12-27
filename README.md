# iVentoy 批量部署 Windows 11

自用操作单：UEFI/GPT 客户机 + 第三方 DHCP + Win11 Pro 全自动装机。

```text
加电 → PXE → 菜单 5s 自动进 ISO → 擦盘装系统 → 自动登录 Administrator
     → 首次登录下载并校验 tool.zip → 原子替换 C:\tool → 弹出驱动总裁
```

驱动总裁保留图形界面，要现场点一下，不是全自动。

## 服务端准备

iVentoy **1.0.43+**，解压路径不要有中文或空格。客户机需要 Windows 11 自带的
PowerShell 5.1 和 curl.exe。

推荐用仓库里的发布脚本部署，不要手工复制散件：

```powershell
.\server\publish-iventoy.ps1 `
  -IVentoyRoot 'C:\Users\cyk\Downloads\iventoy-1.0.43-win64-free\iventoy-1.0.43' `
  -RestartIventoy
```

发布脚本会完成以下工作：

- 检查 `unattend.xml` 的 BOM、XML 合法性，以及脚本是否保持纯 ASCII。
- 检查 `tool\` 内所有文件名是否为 ASCII 且不含空格。
- 把 `scripts/disable-builtin-administrator.ps1` 同步到 `tool\scripts\`，并一起打进工具包。
- 把 `tool\` 打包成 `tool.zip`，并生成 `tool.zip.sha256`。
- 复制 `unattend.xml`、`install-drivers.cmd`、`install-drivers.ps1` 到 iVentoy 对应目录。
- 对复制结果做 SHA-256 校验，并删除旧的 `tool_files.txt`。
- 传入 `-RestartIventoy` 时自动停止并重启 iVentoy。

部署后的目录应类似：

```text
<iVentoy>\
├── iso\<win11>.iso
├── user\scripts\unattend.xml
└── user\deploy\
    ├── install-drivers.cmd
    ├── install-drivers.ps1
    ├── tool.zip
    ├── tool.zip.sha256
    └── tool\                 ← 服务端源目录，客户端不逐文件读取
        └── scripts\disable-builtin-administrator.ps1
```

`tool.zip` 和 `tool.zip.sha256` 是部署产物，不提交到 Git。
每次 `tool\` 有增删或内容变化，都要重新运行发布脚本。

## 仓库检查

本地和 GitHub Actions 都运行：

```sh
./verify.sh
```

它检查文件编码、BOM、行尾、XML 结构、密码一致性、映像选择方式、磁盘变量、
电源设置以及首次登录命令。自动检查只能覆盖静态约束，不能替代真机装机。

## 改 unattend.xml

文件内共有三个 `EDIT ME` 标记：

| 位置 | 改成 |
|---|---|
| `/IMAGE/NAME` | 与 `install.wim` 中 Name 完全一致，换 ISO 后用 `dism /Get-WimInfo` 确认 |
| `AutoLogon` 的 `<Value>` | 密码 |
| `AdministratorPassword` 的 `<Value>` | 同一个密码，两处必须一致 |

- 选版本用 **NAME，不用 INDEX**：多版本 ISO 里索引 1 是家庭版，写错会静默装错。
- 不要删 `AcceptEula`、`ProductKey`；不要填真实 MAK / 零售密钥。
- 不要加 `net user Administrator /active:yes`，会让 OOBE 失败；启用靠 `AutoLogon`。
- 选盘用 `$$VT_WINDOWS_DISK_CLOSEST_200$$`，`DiskConfiguration` 和 `InstallTo` 两处保持一致。
- `.gitattributes` 固定 XML、CMD、PS1 为 CRLF；不要改成随本机平台变化。

改完先运行 `./verify.sh`，再重新发布或复制文件。

⚠️ **改完必须重启 iVentoy**：自动安装脚本缓存在内存里，只在启动时读一次，
不重启会继续下发旧内容且不报错。

## 界面配置（26000）

**参数设置**：菜单默认超时 `5`、DHCP 模式 `ProxyNet`、
勾上 ByPass HW Check + ByPass NRO。

**镜像管理**（选中 ISO）：设为默认启动文件；新增自动安装脚本 `unattend.xml`，
「默认脚本编号」设为 1，「脚本选择超时」设非 0；注入文件留空。

防火墙放通 **16000**。

## 装机

1. `unattend.xml` 改完，并通过发布脚本更新到 iVentoy。
2. UEFI 启动、关 CSM；Secure Boot 按 BIOS 或 iVentoy 的 Standard/ByPass 模式处理。
3. **拔掉所有 U 盘和移动硬盘**——选盘变量不排除 USB 盘，会被擦掉；首测再拔掉数据盘。
4. 客户机 PXE 启动，等它自己走完。

## 验收（每批第一台）

| 项 | 怎么查 |
|---|---|
| 分区 GPT + EFI + MSR | `diskpart` → `list partition` |
| 版本是 Pro | `winver` |
| Administrator 已启用 | `net user Administrator` |
| 自动登录生效 | 重启后直接进桌面 |
| 快速启动已关 | `powercfg /a` 显示「休眠 尚未启用」；控制面板里没有「启用快速启动」 |
| 不再自动睡眠 | `powercfg /q SCHEME_CURRENT SUB_SLEEP STANDBYIDLE` 的 AC/DC 都为 0 |
| 包校验通过 | `C:\Windows\Temp\install-drivers.log` 中出现 `SHA-256 OK` |
| 驱动总裁被拉起 | 日志中出现 `launched start.bat`，工具位于 `C:\tool` |
| 浏览器主页/搜索没被改 | 打开浏览器看一眼 |

计算机名是 `DESKTOP-XXXXXX` 随机名，正常。

验收通过后按 [VERIFICATION.md](VERIFICATION.md) 记录结果，再给对应提交创建
`verified/YYYY-MM-DD` 标签。未完成真机验收时不要创建该标签。

## 排错

| 现象 | 处理 |
|---|---|
| `PXE-E51` / 拿不到 IP | 第三方 DHCP 不响应 PXE → 用 iVentoy 内置 DHCP；开了 Snooping 就把 iVentoy 端口设 trusted |
| `PXE-E53` / 没有 bootfile | DHCP 模式切 `ProxyNet`（或用 `External` 配 066/067） |
| 菜单不自动走 | 菜单默认超时 = 0 |
| 停在「选择自动安装脚本」 | 脚本选择超时 = 0 |
| 弹出分区界面 / 先问语言键盘 | `unattend.xml` 没生效：路径、默认脚本编号、是否放在 `user\scripts` |
| 「无法分析或处理无人参与应答文件」 | BOM 或行尾损坏；运行 `./verify.sh` 并重新发布 |
| 卡在选版本 / 装成家庭版 | `/IMAGE/NAME` 与镜像里的 Name 不符，或用了 INDEX |
| 停在「产品密钥」页 | 缺 `ProductKey` |
| 「缺少计算机所需的介质驱动程序」 | 缺的是网卡驱动，Hyper-V 测不出来；需要注入驱动，旧方案需从 Git 历史恢复并重新验证 |
| 改了 xml 但客户端行为没变 | 没重启 iVentoy，或客户端拿到的仍是旧答案文件 |
| 自动登录没生效、停在锁屏 | `AutoLogon` 与 `AdministratorPassword` 密码不一致 |
| 机器仍会自动睡眠 / 还有「快速启动」 | 确认 iVentoy 已重启，再查 `C:\Windows\Panther\unattendgc\setupact.log` |
| 没弹驱动总裁，且没有日志 | 16000 不通，或 `user\deploy` 下缺文件 |
| 有 `install-drivers-failed.txt` | 打开 `install-drivers.log`；重点看 curl 错误、SHA-256、磁盘空间和被占用的 `C:\tool` |
| 日志出现 SHA-256 mismatch | 服务端重新运行发布脚本，确认客户端拿到的是同一版 zip 和 sha256 |
| 解压或替换失败 | 确认 C 盘有足够临时空间，且 `C:\tool` 没被其他程序占用；旧目录会尝试恢复 |
| 驱动总裁装不出驱动 | 它要联公网，客户机只通局域网时会失败 |

## 禁用内置 Administrator（可选）

目标机创建并验证了另一个可用的本地管理员后，可以运行
`scripts/disable-builtin-administrator.ps1`：

发布脚本会把它同步到服务端 `tool\scripts\` 并随 `tool.zip` 下发；
客户机完成首次登录下载后，对应路径为
`C:\tool\scripts\disable-builtin-administrator.ps1`。

```powershell
.\scripts\disable-builtin-administrator.ps1 -WhatIf
.\scripts\disable-builtin-administrator.ps1 -DisableAutoLogon
```

- 脚本按本地账户 SID 的 `-500` 后缀识别内置 Administrator，账户改名或系统显示语言不同也能正确处理。
- 默认要求至少存在另一个已启用的本地管理员；否则拒绝执行，防止锁死。
- 当前部署只有内置 Administrator 时，不要用 `-AllowNoOtherAdmin` 绕过检查，除非已有恢复入口。
- `-DisableAutoLogon` 会把 `AutoAdminLogon` 设为 0 并删除 `DefaultPassword`，避免重启后继续尝试登录已禁用账户。
- `-WhatIf` 只显示计划操作，不修改账户和注册表。

脚本运行需要已提升权限的 PowerShell，日志默认写入
`C:\Windows\Temp\disable-builtin-administrator.log`。

## 注意

- 密码 `root123` 明文写在 XML 里，`user/` 走 HTTP，只适合实验环境。
- 快速启动通过 `powercfg /h off` 停用休眠实现，休眠功能会一并消失。
- 免费版最多 20 台、禁止商用。
- 确认客户端拿到新版：客户端回传日志 `ventoy.log` 里的 `len:` 应等于
  服务端磁盘上 `unattend.xml` 的实际字节数，不再依赖文档写死的数字。
- `Windows.old` 若仍出现，说明 `<WillWipeDisk>` 可能未按预期清盘；
  给有数据的机器装机前先确认。

更细的下载、校验、解压和手动重跑说明见 [user/deploy/README.md](user/deploy/README.md)。
