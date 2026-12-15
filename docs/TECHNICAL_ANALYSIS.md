# 搜狗输入法 v16 深度剖析与防复发净化技术原理

本文档记录了对官方版 **搜狗输入法 v16.10（`16.10.0.6125`）** 在 Windows 11 下的全量静态与运行时剖析结果，以及 `SogouPurifier` 如何在**不破坏拼音打字核心与账号词库同步**的前提下，彻底根除垃圾注入与静默回血。

---

## 1. 为什么搜狗会导致 Chrome 等应用偶发卡顿/假死？

在 Windows 下，输入法框架（TSF/IMM）会将 `SogouTSF.ime` 与 `SogouPY.ime` 加载进每一个需要文字输入的桌面进程。但在官方版搜狗 v16 中，`SogouPY.ime` 会进一步把 `Components\` 目录下的 5 个扩展模块直接注入目标进程（实测在 `chrome.exe`、`explorer.exe`、`QQ.exe`、`cloudmusic.exe`、`ChatGPT.exe` 等进程中同时出现）：

1. `ai_voice_input_bundle64.dll`（AI 语音助手，所在组件 `407.7 MB`）
2. `ichat_bundle64.dll`（AI 聊天/写作，所在组件 `97.2 MB`）
3. `isgpet_bundle64.dll`（AI 桌面宠物，所在组件 `58.3 MB`）
4. `PicFace64.dll`（斗图表情包，所在组件 `16.1 MB`）
5. `systembeautify_bundle64.dll`（桌面壁纸/系统美化，所在组件 `16.8 MB`）

实测在 Chrome 浏览器主进程（UI 线程所在进程）中，搜狗直接常驻了 **8 个注入线程**（5 个 `SogouPY.ime` + 3 个组件线程），同时 `SogouCloud.exe` 挂载 `UIAutomationCore.dll` / `OLEACC.dll` 并占用 **500–573 MB** 内存。在 Chrome 打开大量标签页并叠加高刷/HDR/MPO 合成时，极易引发主 UI 线程短时阻塞。

此外，`biz_center` 还会向 `explorer.exe` 额外注入第 6 个模块：**`biz_shellext64.dll`**。

---

## 2. 五处容易被忽略的隐蔽机制

### 2.1 `SogouCloud.exe` 狂吃 500+ MB 内存与“双份隐藏 AI 模型”真相
并非普通云候选占用，而是其自动下载并常驻加载了位于以下**两处目录**的本地生成式 AI 大模型（总计超 **1.09 GB**）：
1. 默认配置目录：`%USERPROFILE%\AppData\LocalLow\SogouPY\models\gen_f2_v1_g1\`（约 `427.4 MB`）：
   - `xnet_enc_model.xnet`：`330.14 MB`
   - `xnet_dec_model.xnet`：`97.28 MB`
2. **登录账号隐藏目录（极易漏网！）**：`%USERPROFILE%\AppData\LocalLow\SogouPY.users\<账号ID>\models\gen_f2_v1_g1\`（约 **`666.1 MB`**）：
   - 完整再存一份 `xnet_enc_model.xnet`（`330.14 MB`）+ `xnet_dec_model.xnet`（`97.28 MB`）+ `sentencepiece*.model`
   - 额外再生成 `mmap\<版本号>\tmp_enc / tmp_dec` 内存映射文件（约 `235 MB`）
   - 同账号目录下还会缓存 `Components\Picface\` 斗图包（约 `5.8 MB`）

与此同时，`SogouPY.ime` 内置了守护机制（`EnableCloudProcessProtect`），单纯在任务管理器结束 `SogouCloud.exe` 后数秒内即会被重新拉起并立刻吃回 500+ MB 内存。

> 注意：两处 `models\` 目录下的 `lang_f2_v2\`（轻量本地拼音语言模型与 mmap 缓存）及账号目录下的全部 `sgim_*.bin` / `phrases_sync_backup\` **均会 100% 完整保留**，不影响本地整句准确率与云词库同步。

### 2.2 Explorer 隐藏右键菜单（前置空格排序技巧）
`biz_center` 在注册表以下 4 个位置注册了以 **4 个前置空格** 开头的键名（用于在注册表与菜单排序中抢占顶部）：
- `HKLM\SOFTWARE\Classes\*\shellex\ContextMenuHandlers\    sgshellext` → `{85212cfd-77ed-4add-8e24-a0a39e3dbfc3}`
- `HKLM\SOFTWARE\Classes\Directory\shellex\ContextMenuHandlers\    sgshellext` → `{85212cfd-77ed-4add-8e24-a0a39e3dbfc3}`
- `HKLM\SOFTWARE\Classes\Directory\Background\shellex\ContextMenuHandlers\    sgshellext2` → `{7BCE96FA-77AF-4288-9E16-2388A50EC807}`
- `HKLM\SOFTWARE\Classes\Drive\shellex\ContextMenuHandlers\    sgshellext` → `{85212cfd-77ed-4add-8e24-a0a39e3dbfc3}`

对应 `%ProgramData%\SogouInput\shell_ext\` 下高达 **85.8 MB** 的 `miniblink` + `Qt` + 压缩/磁盘清理/看图/壁纸推广插件。`Purify-Sogou.ps1` 不只清理已知 GUID，还会动态遍历所有 `ContextMenuHandlers` 查出指向 `SogouInput` 或 `biz_shellext` 的任意新 CLSID 一并卸载。

### 2.3 `SogouExe` 目录的自保 ACL（剥夺管理员权限）
检查 `C:\Program Files (x86)\SogouInput\SogouExe` 的 NTFS ACL 发现，搜狗在安装时**移除了 `BUILTIN\Administrators` 与 `NT AUTHORITY\SYSTEM` 的写入/完全控制权限**，仅保留 `Everyone: ReadAndExecute`。因此普通管理员权限脚本直接删除 `SogouExe.exe` / `SogouSvc.exe` 会报 `Access Denied`。

正确清理方式是先夺回所有权并恢复管理员完全控制，物理移除文件后再锁定空目录：
```powershell
takeown /F "C:\Program Files (x86)\SogouInput\SogouExe" /R /D Y
icacls "C:\Program Files (x86)\SogouInput\SogouExe" /grant "*S-1-5-32-544:(OI)(CI)F" /T /Q
```

### 2.4 `env.ini` 与 `ComponentConfig.ini` 必须保持 UTF-16LE 编码
实测 `%USERPROFILE%\AppData\LocalLow\SogouPY\env.ini` 与 `Components\ComponentConfig.ini` 均为 **UTF-16LE with BOM (`FF FE`)** 编码（Windows `GetPrivateProfileStringW` 原生读取格式）。若使用 UTF-8 覆写会导致配置损坏或失效。

`Purify-Sogou.ps1` 使用 `.NET System.Text.UnicodeEncoding($false, $true)` 无损读写原编码，精准写入从 `SogouPY.ime` 二进制中核验出的 **47 项官方开关**（如 `EnableComponent=0`、`EnableAdsDispatch=0`、`EnableCloudRequest=0`、`EnableCloudProcessProtect=0`、`EnablePetAutoRun=0`、`EnableWriteAssistant=0`、`EnableSearchSuggestion=0`、`AutoUpdate=0`、`PicFace=0`、`CheckRepairFlag=0`、`CheckRepairTime=2147483647` 等），同时完整保留用户的 `[SyncMode]` 节与全拼/词频/细胞词库设置。

### 2.5 登录账号后 `SogouPY.users\<uid>\env.ini` 覆盖与零点静默自修复回血陷阱
当用户登录搜狗账号进行个人词库同步时，搜狗会优先读取 `%USERPROFILE%\AppData\LocalLow\SogouPY.users\<账号ID>\env.ini` 而非外层的 `SogouPY\env.ini`。若只修改外层 `env.ini`：
- 账号目录内残留的 `CheckRepairFlag` / `EnableCloudRequest=1` 会在每日零点前后触发 `SGTool.exe` 的内置轻量校验，尝试单独把 `SogouCloud.exe` 静默写回版本根目录（`16.10.0.6125\`）；
- 由于 `networkbase.dll` 已被清理，被单独下回的残缺 `SogouCloud.exe` 启动即弹出系统级“找不到 `networkbase.dll`”报错框。

`Purify-Sogou.ps1` 通过**双重封堵**彻底解决此陷阱：
1. 自动遍历 `SogouPY.users\*\env.ini`，同步写入全部 47 项 UTF-16LE 纯净开关（含 `CheckRepairFlag=0`、`CheckRepairTime=2147483647`、`CheckRepairPopTime=2147483647`）；
2. 对版本根目录自身施加**非继承**写入拒绝规则 `icacls $sgVerDir /deny "*S-1-1-0:(WD,AD,WEA,WA)"`（不加 `(OI)(CI)` 以免影响 `Data\` 等子目录，且显式使用 `WD,AD,WEA,WA` 代替 `(W)`，避免 Windows `icacls` 自动附带 `Deny Synchronize` 导致资源管理器无法打开浏览该目录）；
3. 清理并写锁 `SGTool.exe` 内置的自修复下载暂存目录 `%LOCALAPPDATA%\Temp\sgrepairbackup`（实机捕获到保留词库同步时，`SGTool.exe` 仍会尝试将 `PinyinUp.exe`、`SGDownload.exe`、`crashrpt.exe` 约 `17.9 MB` 偷偷下到此暂存区再尝试回写），在第一跳即彻底拦截，既防回血又省流量。

---

## 3. 核心保留 vs 安全移除的 PE 引用验证

对 `SogouPY.ime`、`SogouTSF.ime`、`SogouImeBroker.exe`、`SGTool.exe`、`ImeFunc.dll`、`UIPlugin.dll` 进行静态导入表、字符串动态加载引用与运行时模块核验后，得出最小纯净依赖集合：

### 必须保留（确保纯本地打字 + 设置面板 + 账号词库同步 100% 正常）
- 系统目录：`System32/SysWOW64` 下的 `SogouPY.ime`、`SogouTSF.ime`、`IME\SogouPY\SogouImeBroker.exe`
- 版本目录（仅 14 个核心二进制 + 词库数据）：
  - `SGTool.exe`（本地属性设置与账号词库同步；内置 `winhttp`、`libcurl`、`SyncHttpHelper`、`SyncDownloadAndInstallDict` 与 `Passport`，**不依赖 `SogouCloud.exe` / `networkbase.dll` / `SGCurlHelper.dll`**）
  - `ImeFunc.dll`、`UIPlugin.dll`、`Resource.dll`、`ImageMagik.dll`、`SogouTSF.dll`、`HWSignature.dll`、`ZipLib.dll`、`ZipLib64.dll`、`Sogoulog.dll`、`Sogoulog64.dll`、`beacon_sdk.dll`、`qimei.dll`（注：32 位 `SGTool.exe` 启动时加载后两者）
  - `Data\sysmodel.bin`、`sgim_gd_bigram.bin`、`*.ini`、`Uninstall\Uninstall.exe`
- 用户目录（绝对不碰）：`sgim_gd_usr.bin`、`sgim_gd_usrbg.bin`、`sgim_fix_first.bin`、`sgim_eng_usr.bin`、`sgim_del_word.bin`、`sgim_gd_cell.bin`、`scd\`、`FastPassport.ini`、`models\lang_f2_v2\`

### 可 100% 安全移除（约 1.6 GB 冗余与遥测/更新模块）
- 全部 12 个 `Components\*` 垃圾组件目录 + `SogouComMgr.exe` + `crashrpt.exe` + 加密版 `ComponentConfig.ini`
- 版本目录中 31 个无用 EXE/DLL：`PinyinUp.exe`、`SogouImeRepair.exe`、`Install64.exe`、`userNetSchedule.exe`、`SGBizLauncher.exe`、`SGSmartAssistant.exe`、`SGIGuideHelper.exe`、`SGMyInput.exe`、`SGKaomoji.exe`、`SGWebRender.exe`、`SGDownload.exe`、`SGWizard.exe`、`sgfeedbackhelper.exe`、`crashrpt.exe`、`screencapture.exe`、`SogouCloud.exe`、`SogouToolkits.exe`、`SogouToolkitsCore.dll`、`shiply.dll`（腾讯热更 SDK）、`sogou_torrent.dll`（BT 引擎）、`tab_sdk.dll`（腾讯实验下发 SDK）、`SGSpeechManage.dll`、`SGCurlHelper.dll`、`networkbase.dll`、`UserExportDll*.dll`、`SGDeviceModule.dll`、`beacon_sdk64.dll`、`qimei64.dll`、`SearchCand*.dll`、`SGMiniBrowserHelperHost.dll`
- `SogouExe\` 下的 `SogouExe.exe`、`SogouSvc.exe`、`HWSignatureEx.dll` 及系统服务 `SogouSvc`
- `ProgramData\SogouInput\` 下 10 个广告/外壳/热更目录 + `LocalLow\SogouPY\models\gen_f2_v1_g1` + `LocalLow\SogouPY.users\*\models\gen_f2_v1_g1` + `LocalLow\SogouPY.users\*\Components\Picface` + `Popup`

---

## 4. 四层防复发机制

1. **配置层**：UTF-16LE 双写 `SogouPY\env.ini` 与 `SogouPY.users\*\env.ini` 共 47 项官方开关（含 `EnableComponent=0`、`AutoUpdate=0`、`CheckRepairFlag=0`、`CheckRepairTime=2147483647` 等），并将用户 `ComponentConfig.ini` 全部置 `0` 后设为只读。
2. **文件层**：物理清除所有具备更新、热更、修复、下载能力的程序（`PinyinUp.exe`、`SogouComMgr.exe`、`SogouImeRepair.exe`、`Install64.exe`、`SGDownload.exe`、`userNetSchedule.exe`、`shiply.dll`、`sogou_torrent.dll`、`SogouExe.exe`、`SogouSvc.exe`）并删除 `SogouSvc` 服务。
3. **ACL 权限层（无 `Deny Synchronize` 副作用）**：对 `Components\` 根目录、12 个垃圾组件空目录、`SogouExe\`、10 个 `ProgramData` 垃圾目录、两处 `gen_f2_v1_g1`、`Picface`、`Popup` 与自修复暂存目录 `%LOCALAPPDATA%\Temp\sgrepairbackup` 施加 `icacls /deny "*S-1-1-0:(OI)(CI)(WD,AD,WEA,WA)"`，并对版本根目录施加非继承 `icacls /deny "*S-1-1-0:(WD,AD,WEA,WA)"`——内核级封死一切回写、暂存与新建文件，同时完整保留资源管理器与体检脚本的正常目录读取浏览权限。
4. **网络层（可选 `-OfflineMode`）**：默认拦截 `SogouImeBroker.exe` 后台外联、放行 `SGTool.exe` 以保留个人词库云同步；加上 `-OfflineMode` 后同步拦截 `SGTool.exe` 出站流量，实现彻底纯离线运行。
