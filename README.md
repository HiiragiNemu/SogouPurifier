# SogouPurifier — 搜狗输入法一键净化与防复发工具

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-blue.svg)](#快速开始)
[![Zero Binaries](https://img.shields.io/badge/Distribution-100%25%20Pure%20Scripts-brightgreen.svg)](#合规与安全说明)

> **把官方版搜狗输入法（v16.x 等）原地净化为轻量、无广告、无 AI、零垃圾 DLL 注入的纯净拼音输入法，完整保留本地打字核心、个人词库与账号词库同步，并彻底锁死防静默回血。**

本仓库**不包含任何搜狗闭源二进制文件、不分发破解/修改安装包、不收集或上传任何用户词库**，仅提供 100% 明文可审计的 PowerShell 净化机制与底层逆向技术分析。

---

## 为什么要净化官方搜狗输入法？

对官方版搜狗输入法 v16.10 实机剖析发现，一款拼音输入法竟然携带了 **约 1.6 – 2.3 GB 与打字完全无关的捆绑模块**（登录账号后还会在 `SogouPY.users` 中再藏第二份 `~666 MB` 生成式 AI 模型），且会引发严重卡顿与资源浪费：

| 问题现象 | 实测根源 | 净化后效果 |
|---|---|---|
| **浏览器（Chrome/Edge）、资源管理器偶发假死** | 搜狗向几乎所有 GUI 进程直接注入 **6 个垃圾组件 DLL**（`ai_voice_input_bundle64.dll`、`ichat_bundle64.dll`、`isgpet_bundle64.dll`、`PicFace64.dll`、`systembeautify_bundle64.dll` + 资源管理器 `biz_shellext64.dll`），并在主 UI 进程常驻多个线程与 UIAutomation 钩子 | **0 垃圾 DLL 注入**，仅保留核心输入法引擎 `SogouPY.ime` / `SogouTSF.ime` |
| **后台白吃 500–600 MB 内存** | `SogouCloud.exe` 强制加载本地生成式 AI 大模型（`SogouPY\models\gen_f2_v1_g1` `427 MB`，登录账号后还会在 `SogouPY.users\<uid>\models\gen_f2_v1_g1` **再藏第二份含 mmap 缓存的 `666 MB` 副本**）+ 搜索候选 + 遥测 SDK，手动结束几秒内自动拉起 | 内存直降至 **~45–50 MB**（仅按需运行 `SGTool.exe`），两处 AI 模型均物理删除并加防写锁 |
| **右键菜单被塞入“压缩/清理/看图/壁纸”广告** | `biz_center` 在注册表植入带 4 个前置空格的隐藏键 `    sgshellext`，连带 `85 MB` miniblink + Qt 外壳插件注入 `explorer.exe` | **彻底卸载并清除注册表项与 CLSID** |
| **删完没几天自己又下回来了 / 零点弹缺 `networkbase.dll` 报错** | `PinyinUp.exe` + `SogouComMgr.exe` + `SogouImeRepair.exe` + `shiply.dll`（腾讯热更）+ `sogou_torrent.dll`（BT下载）+ 被剥夺管理员 ACL 的 `SogouExe` + **登录账号后 `SogouPY.users\<uid>\env.ini` 覆盖与 `SGTool` 借 `%TEMP%\sgrepairbackup` 静默暂存自修** | **物理清除全部自更新/热更/自保程序 + 双写账号目录 `env.ini` 封印自修复 + 版本根目录、组件目录与 `%TEMP%\sgrepairbackup` 全套无副作用 `Deny Write` 写锁 + 删除 `SogouSvc` 服务** |
| **磁盘白占 1.6–2.3 GB** | `ai_voice_input`(408MB) + `gen_f2_v1_g1` 双副本(427MB + 账号目录 666MB) + `SGRender`(132MB) + `biz_center`(108MB) + `IChat`(97MB) + `shell_ext`(86MB) + `SGCefCache`(66MB) + `isgpet`(58MB) + `HandInput`(45MB) + `game_center`(22MB) 等 | **释放 ~1.6–2.3 GB 磁盘空间** |

---

## 快速开始

### 方式一：一键图形菜单（推荐普通用户）
1. 前往 [**Releases**](https://github.com/HiiragiNemu/SogouPurifier/releases) 下载最新压缩包（或点击本页右上角 **Code → Download ZIP**）并解压。
2. 双击运行根目录下的 **`Purify-Sogou.bat`**，按提示输入数字即可：
   - **`1` 标准净化（推荐）**：移除所有垃圾/AI/广告/右键扩展并加防写锁，**保留个人词库与账号词库同步**，同时备份原文件至 `C:\ProgramData\SogouPurifierBackup`（随时可按 `6` 无损还原）。
   - **`2` 彻底物理清除**：直接物理删除不留 1.6 GB 备份（仍保留个人词库与账号词库同步）。
   - **`3` 纯离线物理清除**：物理彻底删除 + 防火墙拦截联网（完全离线零外联，同时关闭云词库同步）。
   - **`4` 仅体检扫描**：纯只读扫描，查看你电脑上的搜狗到底注入了多少 DLL、占了多少体积和内存。
   - **`5` 仅预览（DryRun）**：列出将会清理的所有路径，不做任何修改。
   - **`6` 一键无损还原**：从标准净化的备份恢复搜狗输入法原样。
   - **`7` 仅解除防写锁**：解除所有目录 `Deny Write` 写保护（方便覆盖重装官方版或正常卸载）。

### 方式二：PowerShell 命令行（适合进阶用户）
兼容 **Windows PowerShell 5.1** 与 **PowerShell 7+**，无需安装 Python：

```powershell
# 1. 先体检看看搜狗现状（只读，无需管理员）
.\scripts\Audit-Sogou.ps1

# 2. 预览模式（只看会清理哪些内容，不实际修改）
.\scripts\Purify-Sogou.ps1 -DryRun

# 3. 正式净化（默认安全备份 + 保留账号词库同步）
.\scripts\Purify-Sogou.ps1

# 4. 彻底物理删除不留备份（仍保留账号词库同步）
.\scripts\Purify-Sogou.ps1 -Purge

# 5. 如需纯离线彻底断网（不保留云词库同步）
.\scripts\Purify-Sogou.ps1 -Purge -OfflineMode

# 6. 如需保留云候选（仍会清除 427MB AI模型与全部12个垃圾组件）
.\scripts\Purify-Sogou.ps1 -KeepCloud

# 7. 若曾使用 -Purge 物理清除，准备覆盖重装或卸载搜狗前一键解除全部防写锁
.\scripts\Restore-Sogou.ps1 -UnlockOnly
```

> 执行完成后**重启一次电脑**，让先前已被 Chrome / Explorer 映射到内存中的旧 DLL 彻底卸载（且处于重启删除队列中的旧 DLL 会自动物理清零）。重启后再运行 `.\scripts\Audit-Sogou.ps1`，即可看到 **0 垃圾组件、0 垃圾 DLL 注入**。

---

## 净化后什么被保留？词库还能同步吗？

**完全保留的核心体验：**
- ✅ 拼音核心引擎（`SogouPY.ime` / `SogouTSF.ime` / `SogouImeBroker.exe`）
- ✅ 完整系统词库（`Data\sysmodel.bin`、`sgim_gd_bigram.bin`）与轻量本地语言模型（`lang_f2_v2`，仅 ~7.8 MB）
- ✅ **100% 保护所有个人词库与打字习惯**（`sgim_gd_usr.bin`、`sgim_gd_usrbg.bin`、`sgim_fix_first.bin`、细胞词库 `scd\`、全拼/双拼/模糊音/候选数等全部原封不动）
- ✅ **保留本地属性设置与词库管理界面**（`SGTool.exe`）
- ✅ **默认保留账号个人词库同步**：经 PE 二进制与运行时验证，`SGTool.exe` 自身内置 `SyncHttpHelper` + `Passport` + `winhttp/libcurl` 同步引擎，不依赖被删除的 `SogouCloud.exe` 与任何垃圾组件。只要不加 `-OfflineMode`，登录账号即可正常同步个人词库，同时由于自动更新/热更/组件管理器均已物理移除且目录加 `Deny Write` 锁，**不会触发垃圾组件回血**。

---

## 仓库结构

```text
SogouPurifier/
├── Purify-Sogou.bat              # 纯 ASCII 零乱码启动器（兼容任意 Windows 代码页，自动调用交互菜单）
├── scripts/
│   ├── Menu-Sogou.ps1            # 交互式中文图形菜单（兼容 Windows PowerShell 5.1 / PowerShell 7+）
│   ├── Purify-Sogou.ps1          # 核心净化引擎（自动探测安装路径与版本、UTF-16LE 双写改配、无副作用 ACL 加锁）
│   ├── Audit-Sogou.ps1           # 净化前后只读体检工具（检测残留体积、进程内存、DLL 注入与同步状态）
│   └── Restore-Sogou.ps1         # 一键无损还原与防写锁解除工具（支持 -UnlockOnly）
├── docs/
│   └── TECHNICAL_ANALYSIS.md     # 搜狗 v16 深度剖析、PE 依赖验证与 4 层防复发原理解析
├── LICENSE                       # MIT License
└── README.md
```

详细逆向与底层原理请参阅：[docs/TECHNICAL_ANALYSIS.md](docs/TECHNICAL_ANALYSIS.md)

---

## 常见问题

1. **为什么执行完刚看体检，Chrome/Explorer 里还显示注入着旧 DLL？**
   Windows 不允许从正在运行的进程里强行卸载已加载的 DLL。脚本已将旧文件移出或加入 `PendingFileRenameOperations` 重启删除队列，**重启一次电脑**后就会彻底变为 0 注入。
2. **如果以后想彻底卸载搜狗或还原官方版怎么办？**
   - 标准模式净化后，运行 `.\scripts\Restore-Sogou.ps1` 即可完整还原；
   - `-Purge` 物理清除模式仍完整保留了 `Uninstall\Uninstall.exe`；准备卸载或重装官方安装包前，只需在菜单按 **`7`**（或运行 `.\scripts\Restore-Sogou.ps1 -UnlockOnly`）一键解除目录防写锁即可正常卸载或覆盖安装。
3. **支持哪些搜狗版本？**
   脚本自动从注册表探测安装路径与版本号目录，重点针对 **搜狗输入法 v16.x（实测 16.10.0.6125）** 精准验证，同时向后兼容 v14.x / v15.x 系列。

---

## 合规与安全说明

- 本项目为纯开源系统维护与配置清理脚本（MIT 协议），**绝不包含、分发或修改任何第三方受版权保护的可执行文件、动态链接库或词库数据**。
- 所有操作均在本机透明执行，支持 `-DryRun` 完整预览与安全备份还原。使用前建议确认理解各项开关含义，因第三方输入法后续版本变动引发的兼容性问题请优先在备份模式下测试或提交 Issue。
