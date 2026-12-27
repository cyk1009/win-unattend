# AGENTS.md — 在本仓库工作前先读这个

## 这是什么仓库

iVentoy 无人值守部署 Windows 11 的**配置、部署脚本与操作文档**仓库。
没有需要编译的应用；GitHub Actions 只做静态一致性检查。

| 文件 | 作用 |
|---|---|
| `unattend.xml` | Windows Setup answer file |
| `user/deploy/install-drivers.cmd` | 首次登录 bootstrap，下载并运行 PowerShell 安装器 |
| `user/deploy/install-drivers.ps1` | 下载工具包、校验 SHA-256、解压并原子替换 `C:\tool` |
| `server/publish-iventoy.ps1` | 服务端发布：同步管理脚本、打包、生成校验值、复制文件和可选重启 iVentoy |
| `scripts/disable-builtin-administrator.ps1` | 可选工具：安全禁用内置 Administrator 并可选清理自动登录 |
| `verify.sh` | 本地与 CI 共用的静态检查 |
| `README.md` | 部署操作单 |
| `user/deploy/README.md` | 客户端下载链及排错细节 |
| `VERIFICATION.md` | 真机验收记录与 verified 标签规则 |

`tool\`、Windows ISO、`tool.zip`、`tool.zip.sha256` 属于部署产物或二进制，
由 `.gitignore` 排除，**不在仓库里**。

## 硬性编码与交付规则

| 文件 | 必须 | 为什么 |
|---|---|---|
| `unattend.xml` | UTF-8 with BOM + CRLF | 丢 BOM 会让 Setup 报无法分析应答文件 |
| `*.cmd`、`*.ps1` | 纯 ASCII + CRLF | 避免 OEM 代码页、PowerShell 解析和跨平台行尾问题 |
| `*.md` | UTF-8 无 BOM + LF | 文档统一格式 |
| `tool\` 文件名 | ASCII、无空格 | 避免 URL、厂商工具和 Windows 路径兼容问题 |

`.gitattributes` 固定上述行尾策略，不要删除或改成依赖本机 `core.autocrlf`。
`verify.sh` 会检查 BOM、CRLF、ASCII、XML 结构和关键配置。

交付链固定为：

1. 服务端先把禁用本地 Administrator 的脚本同步到 `tool\scripts\`，再把
   `tool\` 打成单个 `tool.zip`，并生成 `tool.zip.sha256`。
2. 首次登录第一条约会先删除旧 bootstrap 和临时文件，用 `curl --fail` 下载到 `.new`，
   成功后再移动到最终路径；失败写入 `install-drivers-failed.txt`。
3. bootstrap 用 `curl --fail` 下载 `install-drivers.ps1`。
4. PowerShell 下载 zip 与 sha256，校验哈希，解压到临时目录，确认 `start.bat` 和 `DrvCeo.exe` 非空。
5. 新旧 `C:\tool` 通过备份目录整体替换；替换失败时恢复旧目录，成功后才启动 `start.bat`。

不要再恢复清单 + 逐文件下载模式，也不要让非零 curl 退出码或截断文件被当作成功。

## 改 unattend.xml 时注意

1. iVentoy 把自动安装脚本缓存在内存里，只在服务启动时读一次。改完必须重启 iVentoy，
   否则客户端拿到旧内容且不报错。
2. 客户端回传日志里的 `len:` 应等于服务端磁盘上 `unattend.xml` 的实际字节数。
   不要在文档里写死当前字节数；用 `wc -c unattend.xml` 或 Windows 文件属性查询。
3. 任何功能改动都会作废上一轮真机验证。除非用户明确要求，不要纯为措辞修改 XML。
4. 当前文件有三个 `EDIT ME` 标记：映像名称、AutoLogon 密码、AdministratorPassword 密码。
5. `FirstLogonCommands` 子元素顺序必须保持
   `CommandLine -> Description -> Order -> RequiresUserInput`。
6. 修改 XML 前先运行 `./verify.sh`，修改后再次运行。

## 不要做这些

- 不要加 `net user Administrator /active:yes` 或任何显式启用内置 Administrator 的步骤；
  启用依赖 `AutoLogon` 的 `Username=Administrator`。
- 不要用 `/IMAGE/INDEX` 选映像；多版本 ISO 上索引 1 是家庭版。使用 `/IMAGE/NAME`。
- 不要往 `ProductKey` 填真实 MAK 或零售密钥。
- 不要删 `AcceptEula`、`ProductKey`。
- 不要把 `DiskID` 写死成 0；`_CLOSEST_` / `_MAX_SIZE` 不排除 USB 盘。
- 不要在 `tool\` 中引入中文或空格文件名；发布脚本会直接拒绝。
- 不要用服务端 `log\log.txt` 判断客户端是否请求过 `user/`；那里只记录 404。
- 不要提交 ISO、工具包、`tool.zip`、真实凭据或其他二进制；不要用 `git add -f` 绕过。
- `root123` 是用户明确接受并故意保留的实验密码，不要顺手修改，也不必提安全修复。
- 历史提交 `948160a` 中的 `deploy.ps1` / `VentoyAutoRun.bat` 是故意移除的，
  不要恢复。新的 `server/publish-iventoy.ps1` 只负责服务端发布，不是旧客户端脚本。
- 不要在失败路径使用会阻塞无人值守流程的 `pause`。

## 能验证什么、不能验证什么

本地和 CI 运行：

```sh
./verify.sh
```

它会检查文件行尾、BOM、ASCII、XML 解析、密码一致、映像选择、AcceptEula、ProductKey、
DiskID 一致性、specialize 电源设置、三条 EDIT ME 标记和首次登录命令。

**不能验证**：PXE、Windows Setup、真实 SHA-256 传输与解压、`powercfg` 是否被目标机型接受、
驱动总裁是否正常安装驱动。声明“已验证”前必须完成一次真机或虚拟机端到端装机，并按
`VERIFICATION.md` 记录。

如果用户机器上能访问 iVentoy 目录，可运行 `server/publish-iventoy.ps1` 做打包、复制和哈希核验；
它会修改 iVentoy 目录，若不是用户明确要求，先询问。

## 验收与标签

- 修改 `unattend.xml` 或客户端下载脚本后，`VERIFICATION.md` 中新增待验证记录。
- 真机通过后再填写日期、提交、iVentoy 版本、ISO、测试机器和结果。
- 提交验收记录后创建 `verified/YYYY-MM-DD` 标签，指向实际测试的提交；禁止提前打标签或移动旧标签。

## 提交与推送

- 标题用英文祈使句；正文用段落解释问题和结果，不用 `fix:` / `feat:` 前缀。
- 提交前运行 `./verify.sh`，且 `git status` 不应包含二进制或部署产物。
- 只有用户明确要求时才推送；不要强制推送。需要新建 PR 时先确认分支和远端状态。

## 已知且接受的状态

- `Windows.old` 的成因仍未查清；处理带数据磁盘前先确认。
- 计算机名保持 Windows 随机名，不自动命名。
- 驱动总裁保留图形界面，由现场人员确认。
- 日志和临时目录都在 `C:\Windows\Temp`；磁盘不足或 `C:\tool` 被占用时会明确失败并恢复旧目录。
