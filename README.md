
## 服务装上却 STOPPED / 无法启动（v1.0.6）

常见原因：
1. **LocalSystem 访问不了** `\IP\共享`（映射盘 Y: 服务也看不见）
2. 旧版在 UNC 上 `FileSystemWatcher` 抛错直接退出

处理：
1. 用 **v1.0.6+**，管理员重跑 `INSTALL-SERVICE.bat`（或 `安装服务.bat`）
2. `services.msc` → **DDL-Request-Watcher** → 属性 → **登录** → 改为**能打开该共享的 Windows 账号**（填密码）→ 启动
3. 看日志：`logs\service-stderr.log`、`logs\service-wrapper.log`、`watch_log.txt`

前台调试仍用 `START.bat`（当前登录用户，一般有共享权限）。


## 只拷启动后的新文件 + 1 秒轮询（v1.0.5）

```json
{
  "StartupScan": false,
  "OnlyNewAfterStart": true,
  "NewFileGraceSec": 1,
  "PollIntervalSec": 1
}
```

- `StartupScan=false`：启动时不扫历史
- `OnlyNewAfterStart=true`：只处理**打开脚本之后**新建/修改的文件（按文件时间）
- `PollIntervalSec=1`：每 1 秒扫描一次（网络 UNC 推荐）

# ddl-request-watcher

Win10 目录监控：从产线 **Line_192**（可配置）起，监视各站位 `partReceived` 下的 **Request_*.xml**，写完后**复制**到输出目录（源文件不动）。

可双击前台运行，也可用 **安装服务.bat / 卸载服务.bat**（管理员 + 自带 NSSM）注册为 Windows 服务。

## 目录结构（与截图一致）

```text
.../XML_Sorted/Line_192/
  ├── 0070_1_1_1/
  ├── 0080_1_1_1/
  └── 0100_1_1_1/
        └── partReceived/
              └── ES-1/          # 可选子目录
                    Request_10.179....xml
                    Response_....xml   # 默认不提取
```

默认只提取：`站位号\partReceived\**\Request_*.xml`

## 快速开始

1. 编辑 **`config.json`**
   - `WatchRoot`：指向 `...\XML_Sorted\Line_192`（从 Line 层开始）
   - `OutputRoot`：提取目标目录（**不要**放在 WatchRoot 里面）
   - `StationIds`：例如 `["0100_1_1_1"]`；或把 `StationIdMode` 改成 `"all"` 监控全部站位
2. 双击 **`启动监控.bat`**（有窗口 = 在跑；关窗/Ctrl+C = 停）
3. 需要开机常驻服务时：右键管理员运行 **`安装服务.bat`**  
   卸载：管理员运行 **`卸载服务.bat`**

> 本工具**不会**自动写开机启动项；只有你主动运行「安装服务」才会注册服务。




## 源目录真实结构（带日期层）

产线实际路径是：

```text
Line_192\yyyy\MM\dd\站位号\partReceived\ES-1\Request_*.xml
```

例如：

```text
\10.179.248.17lr\logfiles\...\Line_19260_1_1_1\partReceived\ES-1```

`WatchRoot` 仍指到 **Line_192**。v1.0.4+ 会在其下递归查找 `partReceived`，不再要求站位紧挨 Line_192。

## UNC 网络路径（推荐，不用映射盘）

`WatchRoot` 可直接写 IP 共享，不必映射 Y:：

```json
{
  "WatchRoot": "//10.179.248.16/alr/logfiles/DirectDataLink_Underfill/XML_Sorted/Line_192",
  "OutputRoot": "C:/VI/VIxml",
  "StationIds": ["0100_1_1_1"]
}
```

JSON 双反斜杠写法：

`"WatchRoot": "\10.179.248.16lr\logfiles\DirectDataLink_Underfill\XML_Sorted\Line_192"`

- 必须指到 **Line_192** 层
- UNC 自动约 15 秒轮询（网络盘事件易丢）
- 服务模式请用 UNC，不要用仅当前用户可见的映射盘

## 重要：config.json 路径写法

JSON 里反斜杠必须写成 `\`，或直接用正斜杠 `/`（推荐）：

```json
{
  "WatchRoot": "\\10.179.248.17\alr\logfiles\DirectDataLink_Underfill\XML_Sorted\Line_192",
  "OutputRoot": "C:/VI/VIxml"
}
```

- 若写成 `"C:\VI\..."`（单个 `\`），旧版会解析失败并误用脚本内默认路径（曾出现 E: 盘提示）。
- **v1.0.2+**：解析失败会直接报错；并会尝试自动修复单反斜杠，**不再回退到 E: 默认值**。
- 也可复制 `config.example.json` 再改路径。

## 配置项（config.json）

| 字段 | 说明 | 示例 |
|------|------|------|
| `WatchRoot` | 监控根（建议 `...\Line_192`） | `D:\...\XML_Sorted\Line_192` |
| `OutputRoot` | 输出根目录 | `E:\DDL\RequestOut` |
| `StationIds` | 站位列表 | `["0100_1_1_1"]` |
| `StationIdMode` | `list` 仅列表 / `all` 全部子站位 | `list` |
| `PartFolderName` | 报文目录名 | `partReceived` |
| `FileNamePrefix` | 文件名前缀 | `Request_` |
| `FileExtensions` | 扩展名 | `[".xml"]` |
| `PreserveRelativePath` | 输出保留相对路径 | `true` → `out\0100_1_1_1\partReceived\ES-1\Request_....xml` |
| `CopyNotMove` | true=复制源不动 | `true` |
| `UseDateFolders` | 输出再套日期目录 | `false` |
| `StartupScan` | 启动时扫一遍已有文件 | `true` |
| `ReadyBudgetMs` | 写完判定软上限 | `800` |
| `SkipIfSameSizeExists` | 同名同大小跳过 | `true` |

## 运行方式

> **工位机请优先双击英文 bat**（避免部分系统对中文文件名/编码不兼容）：
> `START.bat` / `STOP.bat` / `INSTALL-SERVICE.bat` / `UNINSTALL-SERVICE.bat`  
> 中文名 bat 只是转调英文入口。所有 `.bat` 必须是 **CRLF** 换行。

| 文件 | 作用 |
|------|------|
| **`START.bat`**（或 `启动监控.bat`） | 前台窗口运行（推荐调试） |
| `Start-Silent.vbs` / `启动监控.vbs` | 无窗口后台 |
| **`STOP.bat`** / `停止监控.vbs` / `Stop-Watcher.ps1` | 停止进程 |
| `Status-Watcher.ps1` | 是否在跑 |
| **`INSTALL-SERVICE.bat`**（或 `安装服务.bat`） | **管理员** → NSSM 安装并启动服务 |
| **`UNINSTALL-SERVICE.bat`**（或 `卸载服务.bat`） | **管理员** → 停止并删除服务 |

服务名：`DDL-Request-Watcher`  
服务日志：`logs\service-stdout.log` / `service-stderr.log`  
业务日志：`watch_log.txt`（默认最多约 300 行环缓冲）

## 行为说明

- **事件驱动**：`FileSystemWatcher`（Created + Changed + Renamed）
- **就绪判定**：最小字节 + 大小稳定 + 可打开 + XML 魔数（`<` / BOM）
- **默认 Copy**：产线源目录不变
- **输出冲突**：`name (1).xml` …
- **防环**：忽略 `OutputRoot` 树内事件；禁止 Out 嵌在 Watch 内

## 依赖

- Windows 10 + PowerShell 5.1（系统自带）
- 服务模式：仓库内 `tools\nssm.exe`（NSSM 2.24 win64，第三方工具）

## 许可

MIT。NSSM 遵循其上游许可（见 [nssm.cc](https://nssm.cc/)）。
