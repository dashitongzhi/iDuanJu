# i短剧 (iDuanJu)

> **本项目完全免费、开源，禁止任何形式的付费分发 / 售卖。**
> 本项目以 **GPL-3.0** 协议发布：任何使用、修改、衍生本项目代码的作品，都必须同样以 GPL-3.0 开源并公开完整源代码。
> 如果你是花钱买到本 App 或本代码的，你被骗了，请举报卖家。

## 这是什么

**i短剧** 是一款面向 **iOS / iPadOS（18.0+）**、**Android（8.0+ / 平板）** 与 **PC 桌面端（macOS / Windows，Rust + Flutter）** 的跨端**播放与阅读框架**。

> [!IMPORTANT]
> **App 本身只是一个空壳，不内置任何片源、书源、漫画源或频道，也不附带任何插件。**
> iOS 底栏提供「首页」「找剧」「我的」和可选的「音乐」。只有当你自行导入对应的插件、订阅或配置后，相应的板块和功能才会出现。

| 你导入的内容 | 出现的功能 |
| --- | --- |
| 视频 / 短剧插件（`.idjplugin`） | 首页对应站点板块、搜索来源、详情页与播放器 |
| 漫画插件（`.idjplugin`） | 首页「漫画」板块、条漫阅读 |
| 本地 `TXT` / `EPUB`、阅读（Legado）书源 | 首页「小说」板块、听书与视频书 |
| Telegram 公开频道 | 首页「频道」板块 |

## 核心能力

- **插件系统（idj1）**
  - 单文件 JS 插件，运行在 QuickJS 沙箱中：只能访问 manifest 声明的域名，禁止内网 / IP 直连，脚本安装时固定 SHA-256，可选 Ed25519 作者签名。
  - 支持 `video` / `shortdrama` / `comic` / `live` 四类插件，支持订阅列表、手动粘贴、链接导入与 M3U 频道列表转换。
  - 插件规范见 [`docs/plugins/SPEC_ZH.md`](docs/plugins/SPEC_ZH.md)。
- iOS 已移除 TVBox、苹果 CMS 和内嵌 Python。旧记录仍可解码，原站点配置不再导入。Android 继续使用 `shared/tvbox` 下的脚本与测试数据。
- **小说与有声阅读**：本地 `TXT` / `EPUB` 导入与阅读书源规则，仿真 / 平滑翻页、滚动阅读、字体与主题切换、离线缓存、听书朗读与视频书播放。
- **漫画阅读**：条漫沉浸阅读、横向翻页、章节连续加载、阅读进度与收藏。
- **精细化播放体验**
  - **手势与交互**：单击显隐控制栏、双击快进 / 快退、长按临时倍速、左右侧滑动调节亮度与音量、双指捏合切换适应 / 铺满。
  - **实用工具**：系统画中画（PiP）、自动连播、倍速与画面比例记忆、定时关闭、弹幕样式调节、音轨与字幕切换、收藏与断点续播。
  - **GPU 画质增强**：实时锐化（关闭 / 标准 / 强效）。
- **多设备与外观适配**：原生适配 iPhone / iPad 与 Android 手机 / 平板（大屏双栏、横屏侧边选集抽屉），深色 / 浅色自适应。

## 播放内核

在 iOS 上，点播中途失败时从当前进度恢复。同一播放地址下，备用内核出首帧后仍保留失败记录，累计正常播放一分钟后重置。

- **iOS / iPadOS（18.0+）**：按片源格式自动选择 **AVPlayer**（HLS、MP4 等）或 **MPVKit**（LGPL，`libmpv` + `FFmpeg` + `libdovi` + `libplacebo` + `libass`；FLV、MKV、TS、RTMP 等），失败时自动切换内核，也可在设置中固定；支持 VideoToolbox 硬解、Dolby Vision / HDR10 / HLG、DTS / TrueHD / AC3 / E-AC3 与 ASS 字幕。
- **Android（8.0+）**：**Media3 ExoPlayer** + FFmpeg 音频扩展解码器 + OpenGL ES CAS 实时锐化着色器。
- **PC 桌面端（macOS / Windows）**：Rust 本地沙箱核心（`idj_core`）+ Flutter 桌面端 + `libmpv` 硬解（macOS 独立置顶双窗口支持原生 `AVPlayer` + 非抢焦游戏超置顶），精简无小说模块。
- 第三方开源组件许可全文见 App 内「开源许可」及 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

## 下载

请前往 [Releases 页面](https://github.com/my-name-is-alan/iDuanJu/releases) 下载对应平台的安装包（**在 Assets 中选择，不要下载 Source code**）：

- **iOS**：未签名 `.ipa`（最低 iOS 18，需重签侧载）。
- **Android**：已签名 `.apk`（位于对应版本的 `*-android` Release，支持应用内检查更新与覆盖安装）。
- **macOS (Apple Silicon)**：`.dmg` 镜像，拖入「应用程序」即可；首次运行如遇未公证提示，在终端执行一次 `xattr -cr /Applications/i短剧.app`。
- **Windows (x64)**：绿色便携 `.zip`，解压后直接双击 `iduanju_desktop.exe` 运行。

安装后请在「我的 → 插件 / 小说 / Telegram 频道」中导入你自己的内容。**本仓库与 Releases 均不提供任何插件或源。**

## 此 Fork 的 iOS 调整（1.6 构建 67）

iOS 18+。基于上游 v1.0.36 后的提交 `0248776`，音乐、播放界面、直播插件和 WebDAV 同步跟随上游。工程约定见 [AGENTS.md](AGENTS.md)。

- 使用系统 Tab 栏，保留首页、找剧、可选音乐与我的。频道、漫画、小说在首页管理。首页与找剧可直接搜索红果。
- 在「我的 → 红果账号同步」扫码连接。账号收藏与观看记录和访客数据分开，保留只读与写回开关，续播优先按分集 ID 定位。
- 纵向播放时轻触状态栏不会滚回首集。切换内核或重试时保留播放位置，避免故障后从头反复播放。
- 自制漫画插件在 [PluginsSrc](PluginsSrc) 维护，通过 [私人订阅](https://raw.githubusercontent.com/dashitongzhi/iDuanJu/plugin/subscription.json) 安装。保留登录验证、密钥清除、按需解析图片和阅读预加载。安装包不内置插件。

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
