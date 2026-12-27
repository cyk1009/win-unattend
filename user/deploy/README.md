# user\deploy\ —— 首次登录时下发给客户机的文件

这个目录下的文件由 iVentoy 内置 HTTP 服务提供：

```text
http://<iVentoy 服务器 IP>:16000/user/deploy/<路径>
```

## 目录与发布

服务端源目录保持 `<iVentoy>\user\deploy\tool\`。发布后的部署目录包含：

```text
<iVentoy>\user\deploy\
├── install-drivers.cmd      ← 首次登录 bootstrap（纯 ASCII）
├── install-drivers.ps1      ← 下载、校验、解压和替换逻辑（纯 ASCII）
├── tool.zip                 ← 现场打包，不提交 Git
├── tool.zip.sha256          ← tool.zip 的 SHA-256，不提交 Git
└── tool\                    ← 服务端源目录
```

发布脚本在打包前会把仓库中的 `scripts\disable-builtin-administrator.ps1`
同步到 `tool\scripts\disable-builtin-administrator.ps1`，因此它会进入
`tool.zip`；客户端恢复后位于
`C:\tool\scripts\disable-builtin-administrator.ps1`。

完整发布流程：

```powershell
.\server\publish-iventoy.ps1 `
  -IVentoyRoot 'C:\Users\cyk\Downloads\iventoy-1.0.43-win64-free\iventoy-1.0.43' `
  -RestartIventoy
```

发布脚本会拒绝 ISO、工具目录或脚本路径中的非 ASCII/空格风险，重新生成压缩包与校验文件，
复制 repo 中的脚本和答案文件，并在复制后比较 SHA-256。每次 `tool\` 内容发生变化，
都必须重新运行它。

## 客户端下载链

### 1. bootstrap

浏览器或防迷路路径：

```text
C:\Windows\Temp\install-drivers.cmd
C:\Windows\Temp\install-drivers.ps1
C:\Windows\Temp\install-drivers.log
C:\Windows\Temp\install-drivers-failed.txt
```

`install-drivers.cmd` 接受一个基础 URL：

```cmd
install-drivers.cmd http://192.168.10.226:16000/user/deploy
```

它使用 `curl.exe --fail` 下载 `install-drivers.ps1`，最多重试 5 次。
下载内容先写 `.tmp`，只有 curl 退出码为 0 且文件大小非零时才移动到最终文件名。
失败时写入 `install-drivers-failed.txt` 并返回非零退出码。

### 2. PowerShell 安装器

`install-drivers.ps1` 使用 Windows 11 自带的 PowerShell 5.1 和 curl.exe：

1. 下载 `tool.zip` 和 `tool.zip.sha256` 到
   `C:\Windows\Temp\iventoy-tool-stage`。
2. 逐次检查 curl 退出码、文件大小，失败时删除残留文件并按退避时间重试。
3. 比较 ZIP 的实际 SHA-256 与 `tool.zip.sha256` 第一个字段；不一致立即中止。
4. 用 `Expand-Archive` 解压到暂存目录，并确认
   `Drvceo_Win10_Win11_x64_Lite\start.bat` 与 `DrvCeo.exe` 都存在且非空。
5. 如果 `C:\tool` 已存在，先移动到带 PID 的备份目录，再把暂存目录移动到
   `C:\tool`；移动失败时尝试恢复旧目录。
6. 使用 `Start-Process` 把工作目录设为驱动总裁目录，再执行 `cmd /c start.bat`。

日志使用真实时间戳，成功路径会记录下载字节数、SHA-256、解压检查、目录替换和启动 PID。
任何一步失败都会删除残留暂存目录、写入 `install-drivers-failed.txt` 并返回非零退出码。

## start.bat 的内容与注意事项

当前内容是：

```bat
.\DrvCeo.exe /a
```

- `/a` 是厂商参数：自动检测并安装驱动。官方说明在包内 `Res\Cmdline\zh_cn.txt`。
- 它使用相对路径 `.\DrvCeo.exe`，因此工作目录必须是程序所在文件夹。
  客户端由 PowerShell 设置工作目录，手动运行时也要先 `cd /d` 到该目录。
- 想让界面也不出现，可在 `Drvceo.ini` 的 `[DrvCeoSet]` 节加 `Silence=on`。
  `Drvceo.ini` 官方要求 ANSI 编码。

## ASCII 文件名规则

虽然 PowerShell 和 ZIP 能处理更多字符，本仓库仍把 `tool\` 内所有相对路径限制为：

```text
^[A-Za-z0-9._/-]+$
```

发布脚本遇到中文、空格或其他特殊字符时会直接失败，不会静默漏文件。历史上两个不符合规则的文件
已改名：

| 原名 | 新名 |
|---|---|
| `QI-ANXING Tianqing(10.7.0.2704平衡防御版).exe` | `QiAnXing-Tianqing-10.7.0.2704.exe` |
| `wiztree_4_33_portable\locale\How to Translate WizTree.txt` | `wiztree_4_33_portable\locale\How_to_Translate_WizTree.txt` |

## 目标与体积

| 项 | 值 |
|---|---|
| 工具源目录 | `<iVentoy>\user\deploy\tool\`，体积以现场为准 |
| 客户端下载物 | 单个 `tool.zip` + `tool.zip.sha256` |
| 客户端目标目录 | `C:\tool\` |
| 替换方式 | 临时解压空间与旧 `C:\tool` 同时存在期间需要额外磁盘空间 |

首次登录时下载发生在桌面出现之前，客户机可能在“正在准备桌面”等待。C 盘需要同时容纳
ZIP、解压后的工具目录，以及手动重跑时已有的旧 `C:\tool`。

## 排查

客户机上：

```text
C:\Windows\Temp\install-drivers.log        ← 下载、SHA-256、解压、替换和启动日志
C:\Windows\Temp\install-drivers-failed.txt ← 失败原因
C:\Windows\Temp\install-drivers.cmd        ← bootstrap，可手动重跑
C:\Windows\Temp\install-drivers.ps1        ← 实际 PowerShell 脚本
C:\tool\                                   ← 完成校验后还原的工具目录
```

手动重跑整个下载与启动流程：

```cmd
C:\Windows\Temp\install-drivers.cmd http://192.168.10.226:16000/user/deploy
```

只检查服务端文件时，可直接请求：

```text
http://<iVentoy 服务器 IP>:16000/user/deploy/tool.zip
http://<iVentoy 服务器 IP>:16000/user/deploy/tool.zip.sha256
```

常见判断：

- 没有日志：检查 16000 端口以及 `user\deploy\install-drivers.cmd` 是否存在。
- 日志停在下 PowerShell 下载：确认 `install-drivers.ps1` 存在，curl 能访问基础 URL。
- SHA-256 mismatch：重新运行服务端发布脚本，确认 zip 和 sha256 同时更新。
- 解压或替换失败：检查临时空间、文件占用，以及 zip 内是否存在驱动总裁目录。
- 驱动总裁未弹出：检查 `start.bat`、`DrvCeo.exe` 和日志中的 PID。

> 在 WSL 中验证时不要使用 `127.0.0.1`，它指向 WSL 自身而不是 Windows 上的 iVentoy。
