# i短剧 (iDuanJu)

> **本项目完全免费、开源，禁止任何形式的付费分发 / 售卖。**
> 本项目以 **GPL-3.0** 协议发布：任何使用、修改、衍生本项目代码的作品，都必须同样以 GPL-3.0 开源并公开完整源代码。
> 如果你是花钱买到本 App 或本代码的，你被骗了，请举报卖家。

## 这是什么

**i短剧** 是一款面向 **iOS / iPadOS（16.0+）** 与 **Android（8.0+ / 平板）** 的跨端**播放与阅读框架**。

> [!IMPORTANT]
> **App 本身只是一个空壳，不内置任何片源、书源、漫画源或频道，也不附带任何插件。**
> 首次打开只有「首页」「我的」两个页面；只有当你自行导入对应的插件、订阅或配置后，相应的板块和功能才会出现。

| 你导入的内容 | 出现的功能 |
| --- | --- |
| 视频 / 短剧插件（`.idjplugin`）、苹果 CMS 采集站 | 首页对应站点板块、搜索来源、详情页与播放器 |
| 漫画插件（`.idjplugin`） | 首页「漫画」板块、条漫阅读 |
| TVBox 配置（单仓 / 多仓） | 底栏「TVBox」页（点播 + 直播） |
| 本地 `TXT` / `EPUB`、阅读（Legado）书源 | 首页「小说」板块、听书与视频书 |
| Telegram 公开频道 | 首页「频道」板块 |

## 核心能力

- **插件系统（idj1）**
  - 单文件 JS 插件，运行在 QuickJS 沙箱中：只能访问 manifest 声明的域名，禁止内网 / IP 直连，脚本安装时固定 SHA-256，可选 Ed25519 作者签名。
  - 支持 `video` / `shortdrama` / `comic` / `live` 四类插件，支持订阅列表、手动粘贴、链接导入与 M3U 频道列表转换。
  - 插件规范见 [`docs/plugins/SPEC_ZH.md`](docs/plugins/SPEC_ZH.md)。
- **TVBox 配置**：CMS、T4、JS（drpy / CatVod）、Python、JAR 站点，解析、嗅探、弹幕、字幕、直播与 EPG / 回看；点播与直播共用统一的详情页和播放器。JAR 在 Android 本机运行，iOS 通过局域网桥接已配对的 Android 设备（详见 [`docs/unified-player-tvbox.md`](docs/unified-player-tvbox.md)）。
- **小说与有声阅读**：本地 `TXT` / `EPUB` 导入与阅读书源规则，仿真 / 平滑翻页、滚动阅读、字体与主题切换、离线缓存、听书朗读与视频书播放。
- **漫画阅读**：条漫沉浸阅读、横向翻页、章节连续加载、阅读进度与收藏。
- **精细化播放体验**
  - **手势与交互**：单击显隐控制栏、双击快进 / 快退、长按临时倍速、左右侧滑动调节亮度与音量、双指捏合切换适应 / 铺满。
  - **实用工具**：系统画中画（PiP）、自动连播、倍速与画面比例记忆、定时关闭、弹幕样式调节、音轨与字幕切换、收藏与断点续播。
  - **GPU 画质增强**：实时锐化（关闭 / 标准 / 强效）。
- **多设备与外观适配**：原生适配 iPhone / iPad 与 Android 手机 / 平板（大屏双栏、横屏侧边选集抽屉），深色 / 浅色自适应。

## 播放内核

- **iOS / iPadOS（16.0+）**：按片源格式自动选择 **AVPlayer**（HLS、MP4 等）或 **MPVKit**（LGPL，`libmpv` + `FFmpeg` + `libdovi` + `libplacebo` + `libass`；FLV、MKV、TS、RTMP 等），失败时自动切换内核，也可在设置中固定；支持 VideoToolbox 硬解、Dolby Vision / HDR10 / HLG、DTS / TrueHD / AC3 / E-AC3 与 ASS 字幕。
- **Android（8.0+）**：**Media3 ExoPlayer** + FFmpeg 音频扩展解码器 + OpenGL ES CAS 实时锐化着色器。
- 第三方开源组件许可全文见 App 内「开源许可」及 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

## 下载

请前往 [Releases 页面](https://github.com/my-name-is-alan/iDuanJu/releases) 下载（iOS 提供未签名 IPA，需自签或巨魔安装；Android 提供已签名 APK）。

安装后请在「我的 → 插件 / TVBox 配置 / 小说 / Telegram 频道」中导入你自己的内容。**本仓库与 Releases 均不提供任何插件或源。**

## 此 Fork 的 iOS 调整

- **部署目标保持 iOS 18.0**，工程级约定见 [`AGENTS.md`](AGENTS.md)。上游为了兼容 iOS 16 新增的 `Compat16` 封装按约定保留，不做批量回滚。
- **根页面使用系统原生 Tab 栏**（首页 / TVBox / 找剧 / 音乐 / 我的 共 5 个 Tab，其中「音乐」可在「片源管理」单独开关，搜索从「首页 / 找剧」右上角放大镜按钮进入），不引入上游的悬浮 `GlassTabBar` 与 `GlassNavigationRail`；进入详情或播放器后隐藏，返回根页面后恢复。
- **Serverless 音乐与完整 Legado 小说对齐**（合入上游 `2b55e88`）：
  - **独立 Serverless 音乐模块**（`STV/Music/*`）：免部署直连音源，底部全局迷你播放条与全屏播放页、漫/文阅读页迷你控制条、`AppAudioArbiter` 与视频播放器音频互斥仲裁，以及汽水音乐曲库、扫码登录与桌面网页登录自适应缩放（`适配 / 100%`、横向/纵向滚动与防下拉误关 Sheet）修复。
  - **完整 Legado 书源与阅读器修复**（`STV/Novel/*`）：补齐 JS 书源、登录验证、限速、替换规则、评论、TTF 字体及书源调试工具，并修复小说目录跳转与缓存恢复；保持「首页 / 找剧 / 我的」原有私人定制 UI 与原生入口不变。
- **规范化片源、插件与订阅分工**：
  - **「我的 → 片源管理」**统一管理所有内置片源（常规片源 `红果短剧 / 包子漫画 · MangaDex` 常驻内置；`黄果短剧` 与 11 个长视频站支持单项开关及一键全开/全关）与隐私锁，并将已安装的 18+ 扩展插件 / 采集站开关直接联动到插件页（单一数据源，无双开关冲突）。
  - **「我的 → 插件」**专注扩展插件、订阅与苹果 CMS 采集站：随包内置 6 个不与原生重叠的插件（`91porn` + `ehentai`、`picacg`、登录版 `jm18comic`、`komikindo`、`manga18fx`）并自动清除旧版残留的原生重叠副本，避免重复列表；订阅列表自动隐藏已被本机原生内置的片源，「检查更新」同步刷新订阅并识别新版本。
  - **历史兼容**：通过 `DramaSource.canonical` 与启动迁移保持既有红果同步库、收藏及观看记录始终完整可见，并在红果官网分集 token（`v1_`）及旧版 `p.com.iduanju.*` 记录回放时自动规范化路由。
- **红果账号同步**沿用本 Fork 原生的「我的 → 红果账号同步」（`HGAccountSync`）：扫码连接后同步收藏与观看记录、可只读或写回、本机访客记录与账号记录隔离（支持书架分页读取、禁用 HTTP/3 防卡顿、4 并发进度核对、5s 节流异步持久化及待写回独立上传队列，避免每次写回重拉全量记录）；不引入上游的网页版红果扫码登录。
- **无损备份、防掉签自动快照与 WebDAV 多端同步**（合入上游 `v1.6b47`）：在「我的 → 数据备份与迁移」支持导出/导入 `.idjbackup` 全量备份（插件/订阅/采集站/TVBox/本机记录与收藏/小说书源，自动排除敏感凭证与红果云端缓存）、退到后台自动写入系统「文件 → 我的 iPhone → i短剧 → AutoBackup」防证书掉签丢数据，并支持坚果云 / Alist / NAS 等 WebDAV 双向智能合并与自动同步。
- **按分集 ID 续播**：红果记录以视频 ID 而非目录顺序定位，片源调整顺序后仍能找回对应分集；既有本机记录继续兼容读取。
- **弱网 / 慢速 Wi-Fi 与连接优化**：全链路禁用容易卡在代理/慢网环境的 HTTP/3（`SiteKit` / `CoverStore` / `LocalHLSProxy` / `PluginNet` / `PluginMedia` / `HLSPlayback` / `HuangguoClient` / `MangaHTTP` / `TVBoxNet` / `HGAccountCloud`），对封面、插件图片与流分片补充瞬时重试；原生 `MissAVProvider` 竞速与 `playlist.m3u8` 自适应 ABR；漫画阅读器按当前页优先顺序预读且单页自动重试；`AVPlayer` 前向缓冲提升至 `15s`，「我的 → 片源管理」支持一键测速、自适应预缓冲预算及清理封面与短剧缓存。
- **播放器新版 Filmstrip（暖炭灰 + 胶片橙）UI + 120 Hz ProMotion 游标刻度进度条 + iPad 分栏适配**：
  - **UI 与手势（合入上游 `0acca93` / `50b465f` / `2b55e88`）**：采用 Direction 1（Filmstrip Calibration）暖炭灰磨砂 + 象牙白 `#EFECE6` + 胶片信号橙 `#F26419` 色彩体系，启用 3×13pt 垂直胶片橙游标指针与拖动态 18pt 双级刻度尺进度条（`PlayerTimelineV3`）、简洁竖屏底栏 `PlayerPortraitDock`、刻度级倍速选择面板、顶部极简倍速胶囊 `PlayerSpeedHUD`、音量/亮度分区防误触与系统硬件音量修复（`PlayerAdjust`），以及 iPad 宽屏 9:16 环境光晕与分栏选集抽屉。
  - **保留定制与稳定性保障**：进度条内部继续采用 UIKit `CADisplayLink`（`80–120 Hz`）直驱 `CALayer` 的 `NativeProMotionScrubber`（需在 `Info.plist` 启用 `CADisableMinimumFrameDurationOnPhone`），结合 AVPlayer 零滞后硬件时钟支持 `0.5× / 0.25× / 0.1×` 下拉精细调节与缩略图预览；详情页与播放器选集网格保留三/四位数集号自适应列宽与等宽缩放、横屏全高与安全区适配、长按倍速松手/锁屏/切集/退后台兜底复位；合入上游 `v1.6b47` 播放稳定性修复（`EpisodeFeed18`、`AVAudioSession` 引用计数与串行 Seek、PiP 保活与弹幕时间轴唤醒）及退后台回前台恢复播放修复，并保留 `EpisodeFeedScrollConfiguration` 禁用纵向剧集轻点顶部回滚。
- 宿主插件框架支持独立浏览器登录页、登录态 Cookie 持久化与密钥清除、简写单字符串 `integrity` 哈希校验，漫画页在站点要求登录或 Cloudflare 验证时给出「去登录 / 去验证」引导。

## 交流群

使用问题、反馈与新版本通知：[Telegram 交流群](https://t.me/iduanjuapp)

## 免责声明

- 本项目是一个通用的播放与阅读框架，仅供个人学习与技术研究使用，**不内置、不提供、不存储、不分发**任何视频、音频、图片、小说、漫画内容，也不提供任何插件、片源或书源。
- 通过插件、订阅或配置导入的一切内容均由使用者自行选择和负责，与本项目及作者无关。
- 所有内容版权归原站点和权利人所有。使用时请遵守相关服务条款及你所在地的法律法规，由此产生的一切后果由使用者自行承担。
- 如有权利人认为项目存在侵权问题，请提 Issue 联系处理。

## 许可证

[GPL-3.0](LICENSE)。第三方组件及其许可见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

**禁止付费分发**：本项目是免费软件，作者不授权任何人以收费方式出售、分发本 App 或其代码。任何衍生作品都必须以 GPL-3.0 公开源代码。
