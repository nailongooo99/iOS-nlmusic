# 奶龙音乐 iOS 1.0 — Android 3.3 对照升级与验收记录

本次基于用户上传的 iOS 1.0 Native Upgrade 工程修改，而非另建空壳工程。
对照用户上传的 Android 3.3 Release 签名兼容版源码及其版本记录、
LX Music Mobile、Pride-lee LX Music Mobile、CurrentMusicX 的相关实现。
原 `MIGRATION.md`、`TESTING.md` 为上次 3.0 基线的记录；本文件优先说明本次变更与测试边界。

## 版本、架构和兼容策略

- Marketing version：1.0；GitHub Actions 构建号使用运行编号。
- Deployment target：iOS/iPadOS 16.0。Xcode 27.x 编译；iOS 26/27 使用系统新式底栏，较早系统采用 SwiftUI TabView/Material。
- SwiftUI、Foundation、AVFoundation、MediaPlayer、URLSession、JavaScriptCore。LX 脚本是音源协议的脚本接口，不是混合 UI。无 Android、React Native、Flutter 或第三方 UI 框架依赖。
- 默认保留原 Bundle ID `com.nailong.music.ios`、品牌资源和用户已有的设置逻辑。签名通过 GitHub Secrets 注入，不包含签名私钥。

## 功能对照

| 功能 | 本次状态 |
|---|---|
| 原生首页、五平台搜索、歌单、我的、设置、播放器、锁屏/后台音频 | 保留原工程代码，待 SDK 编译与真机复测 |
| LX UserApi、JS 导入、自定义音源/云索引 | 保留并增加显式七档音质能力识别，未知档位不冒充受支持 |
| 歌单链接 | 数字 ID、官方域名常见分享路径、网易云 SPA、有限跳转，拒绝伪域名/凭据；酷狗 GCID、特殊链式 ID 等未完整移植 |
| 歌单分页 | 网易云 trackIds 分页与缺失歌曲补查、QQ 新旧详情接口回退、咪咕更多响应结构；实际接口及所有分页组合需联网验证 |
| 热门搜索 | 网易云/QQ 接口；其余平台以榜单歌曲作推荐，非伪造热搜 |
| 音乐库检查 | 原平台查找、严格歌名/歌手/版本/时长匹配；可停止、预览、应用资料/候选音源、明确确认后列表内合并。音源可解析不等于完整媒体实际可播。每轮最多检查 1000 首，公开歌单每个最多 100 页 |
| 本地音乐导入 | Files 文件/文件夹、递归扫描、内容 SHA-256 去重、AVFoundation 元数据、应用私有存储；每次最多 2000 个文件，每文件 512 MiB |
| 离线音乐 | 已获授权的完整 HTTPS 文件下载、进度、取消、管理、优先本地播放；校验可播放、时长（已知时）、无受保护内容、FLAC 容器头；单任务、单文件 256 MiB，不支持 HLS/DRM 或持久后台续传 |
| 下载音质 | 与播放设置分离，master/atmos_plus/atmos/flac24bit/flac/320k/128k 七个请求档；可关闭降级，默认开启。固定选中的已启用 LX/JSON 源；不自动跨平台或从云索引下载，不保证平台实际提供各档位。请求档位不是解码后确认的位深/码率 |
| 歌词 | LRC/YRC/增强 LRC、已解码 KRC/QRC 时间戳；当前行按播放时间逐字渐进，拖动暂缓滚动，字号 1–200、已播放/未播放 RGB 独立设置；导入歌词持久保存 |
| 歌单和歌词缓存 | 独立缓存目录、分类清理与限额；导入歌词另存，不随在线歌词缓存删除 |
| 队列恢复/定时停止 | 保存当前歌曲、进度和最多 2000 首队列；15–90 分钟定时暂停（系统挂起时不能保证精确唤醒） |
| 高刷新率 | 系统允许时使用较高刷新率，活动歌词使用 TimelineView；无真机 FPS 数据，不承诺固定 120 fps |
| Android 桌面悬浮歌词/ColorOS/厂商适配 | 不移植 Android 悬浮窗、双主题仿系统 UI；iOS 普通 App 无全系统任意覆盖浮窗权限 |
| 尚不完整 | 加密 QRC/KRC 的完整解码链、全平台逐字歌词/热搜/评论协议覆盖、复杂歌单链接、全量元数据修复、无缝/交叉淡化播放、后台下载续传、Android 全部启动公告/版本检测及其它未核对细节；不能宣称 Android 3.3 全功能等价 |

## 核心文件

- `Core/UpgradeCore.swift`：安全歌单解析、逐字进度、音乐库合并策略、下载档位和歌词 RGB。
- `Services/DownloadResolver.swift`、`OfflineStore.swift`：固定授权音源与离线下载。
- `Services/LocalImport.swift`、`LibraryReviewService.swift`、`ResourceCache.swift`：本地音乐、音乐库检查与资源缓存。
- `UI/UpgradeScreens.swift`：离线、检查和歌词外观界面；其它功能入口集成于现有 SwiftUI 页面。
- `.github/workflows/build-ios.yml`、`scripts/check-project.py`：构建前检查、LX 原生烟雾测试、模拟器编译、设备编译与打包签名。

## 本环境实际执行

- `bash scripts/test-core.sh`：PASS，89 项断言，含本次新增链接、歌词、七档音质、颜色、确认去重逻辑。
- `node tests/LXBridgeTests.js`：PASS，模拟宿主协议测试。
- `swiftc -frontend -parse`：28 个 App Swift 文件语法检查通过。
- `bash -n`：构建及测试脚本语法检查通过。
- plist、部署版本、Swift 文件引用静态检查通过。

**未执行**：macOS Apple SDK 类型检查/链接、JavaScriptCore 原生测试、模拟器启动、IPA 签名、iOS 16/27 真机、实际五平台请求与下载性能测试。Linux Swift 语法检查不能替代 Xcode 编译。当前交付是完整工程升级候选版，不是通过全量验收的正式版本。

## 首次构建与验收

1. 解压并将内部目录所有内容（含 `.github`）提交 GitHub 仓库根目录。
2. 首次运行 `Build Nailong Music iOS 1.0`，选择 `unsigned`，确认模拟器和设备编译。
3. 配置 README 中的三个签名 Secrets 及匹配 Bundle ID 的变量，然后手动运行 development/ad-hoc。
4. 对实际 iOS 16 和 27 设备测试：冷启动、底栏、横竖屏、锁屏与蓝牙音频、切歌/恢复、导入文件夹、离线断网播放、下载取消/空间不足、七档降级、歌词设置、音乐库确认去重。
5. 对每个实际授权音源确认请求权限、五平台数据、歌单多页结果、脚本初始化和真实音频是否可播。无授权的付费/DRM 内容不应下载。
6. 使用稳定 SDK 后验证编译日志和产物校验值，再考虑正式发布。

Apple Xcode 支持矩阵：https://developer.apple.com/support/xcode/
GitHub runner images：https://github.com/actions/runner-images
