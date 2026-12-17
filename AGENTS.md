# iDuanJu 私人仓库工程约定

本文件固化当前私人仓库（`dashitongzhi/iDuanJu-private`）基于原作者开源仓库（`my-name-is-alan/iDuanJu`）长期保留的架构决策、定制边界与真机升级规范。后续合并上游或新增功能时必须严格遵循。

---

## 1. iOS 系统版本策略（仅 iOS 18.0+）

- **最低系统要求**：个人设备均为 **iOS 18.0 及以上**，不需要兼容 iOS 16 / iOS 17 或更低版本。
- **构建配置**：`project.yml` 中的 `options.deploymentTarget.iOS` 必须保持 `"18.0"`；同步上游更新时**不要降级**到 `"16.0"`。
- **代码实现策略**：
  - 私人库新增或定制代码（如原生 `TabView` / `Tab`、状态刷新等）直接使用 iOS 18+ 原生 API，无需额外编写低版本降级或兼容分支。
  - 上游既有文件中为兼容 iOS 16 已改写的 `ObservableObject` / `@Published` / `Compat16` 封装，**无需强行批量回滚**，以降低后续持续合并上游更新时的冲突成本。

---

## 2. 私人库必须保留的定制项

每次合并 `upstream/main` 时，必须逐项检查并完整保留以下定制：

1. **系统原生 Tab 栏（`STV/Views/RootTabView.swift`）**
   - 保留系统原生 `TabView`（`首页` / `找剧` / 可选 `音乐` / `我的`，已随上游 v1.0.34 移除 TVBox 与苹果 CMS / 采集站及内嵌 Python 运行时；搜索从「首页 / 找剧」右上角放大镜按钮进入），不引入上游的悬浮 `GlassTabBar` 与 `GlassNavigationRail`。
   - 推送进入详情或播放器时隐藏 TabBar，返回根页面恢复（`.toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)`）。
   - 外层保留 `GeometryReader` 与忽略键盘安全区的稳定视口高度测量（`LayoutMetrics.resolveViewportSize`）注入 `.environment(\.layoutMetrics, ...)`，并保留冷启动与切前台时触发 `HGAccountSync.shared.refreshIfDue()`。
2. **红果账号同步与按分集 ID 续播**
   - 同步上游时不引入上游网页版红果扫码登录（`HongguoWebAccount` / `HongguoLoginView`），继续只使用私人库原生的 `HGAccountSync`（支持收藏 + 历史双向同步与访客记录隔离）。
   - 以下 5 个纯新增文件未经明确要求**不得修改**：
     - `STV/Library/HGAccountSync.swift`
     - `STV/Providers/Hongguo/HGAccountCloud.swift`
     - `STV/Providers/Hongguo/HGAccountQR.swift`
     - `STV/Views/HGAccountSyncView.swift`
     - `STVTests/HGAccountSyncTests.swift`
   - 保留以下文件中的账号隔离、写回开关与按分集 ID（`WatchProgress.episodeID` / `resumeIndex(in:)`）续播逻辑：
     - `STV/Library/LibraryStore.swift`（`localProgress` / `localFavorites` 标为 `@Published`，`progress` / `allFavorites` 桥接 `HGAccountSync.shared`）
     - `STV/Playback/PlaybackCoordinator.swift`、`PlaybackCoordinator+Controls.swift`、`PlaybackCoordinator+Failover.swift`
     - `STV/Views/DramaDetailView.swift`（包括 iPad 双栏侧边栏在内的全部续播按钮均使用 `Route.play(series, nil)` 与 `resumeIndex(in:)`）
     - `STV/Views/HomeView.swift`
     - `STV/Views/ProfileView.swift`
     - `STV/Views/SharedViews.swift`
     - `STV/Views/VerticalPlayerView.swift`
3. **播放器防误触顶部回滚**
   - 保留 `STV/Views/VerticalPlayerComponents.swift` 中的 `EpisodeFeedScrollConfiguration`（挂载在 `LazyVStack(...).scrollTargetLayout()` 上，禁用剧集纵向 `UIScrollView.scrollsToTop`），以及 `STVUITests/PlayerUITests.swift` 中的 `testTopEdgeTapsKeepCurrentEpisode()`。
4. **漫画插件与插件登录/验证引导**
   - **插件一律走订阅安装，App 不再内置 `.idjplugin`**（与上游一致）：`STV/Resources/Plugins/` 保持为空目录并在 `.gitignore` 中忽略。
   - 保留本仓库维护的漫画插件源码 `PluginsSrc/ehentai/*`、`PluginsSrc/picacg/*`、`PluginsSrc/jm18comic/*`（增强版，含账号登录）、`PluginsSrc/komikindo/*`、`PluginsSrc/manga18fx/*`；`PluginsSrc/` **不**忽略，随代码一起提交，供测试离线安装与打包。
   - 插件成品发布在 `plugin` 分支（`plugin-packages/*.idjplugin` + `subscription.json` + `README-plugins.md`），订阅地址：
     `https://raw.githubusercontent.com/dashitongzhi/iDuanJu/plugin/subscription.json`。
     该分支必须推送到公开仓库 `origin`（`dashitongzhi/iDuanJu`），否则 App 无法匿名拉取订阅。
   - 重新打包：`python3 scripts/pack-plugins.py /tmp/idjplugins && cp /tmp/idjplugins/*.idjplugin plugin-packages/`。
   - 保留宿主插件框架扩展（`STV/Plugins/PluginCF.swift`、`PluginManifest.swift`、`PluginNet.swift`、`PluginProviders.swift`、`PluginRuntime.swift`、`PluginStore.swift`、`STV/Views/PluginViews.swift`、`STV/Views/PluginDetailAndLoginViews.swift`、`STV/Manga/MangaViews.swift`、`STVTests/PluginTests.swift`）：独立浏览器登录页与会话 Cookie 持久化、允许 `authorization` 请求头、密钥清除及漫画页登录/验证引导操作条。
   - 插件相关改动后必须跑 `STVTests/PluginTests.swift`：其中 `testPluginSourcesPackAndValidate` 校验 `PluginsSrc` 打包结果，`testAppShipsNoBundledPlugins` 校验 App 不再内置插件。

---

## 3. 真机原位无损升级规范

- **严禁卸载**：向已安装 `com.local.STV` 的物理 iPhone 安装新版时，**绝不执行卸载重装**，避免清空本机数据与 Keychain 登录态。
- **安装前备份**：使用 `xcrun devicectl device copy from` 提前备份设备的 `Library/Preferences`（含 `com.local.STV.plist`）与 `Library/Application Support` 到仓库外备份目录，升级后核查关键文件完整性。
- **签名与权限对齐**：真机上现有 `com.local.STV` 使用个人开发证书（Team `2HD5836RZ2`）、描述文件 `Sloane` 及原始 entitlements（`application-identifier = 2HD5836RZ2.com.niki.xwt`、`keychain-access-groups = ["2HD5836RZ2.*", "com.apple.token"]`）。重签时沿用该证书、描述文件与 entitlements（清理扩展属性后重签所有嵌入 `.framework` 与 `STV.app`），确保 `devicectl device install app` 原位升级通过且 Keychain 访问权限不断裂。

---

## 4. Git 远端约定

三个远端各司其职，**同步上游只读、自己的改造只进私有库、公开库用于对外发布与向上游提 PR**：

- `upstream`：`git@github.com:my-name-is-alan/iDuanJu.git`（原作者开源仓库）——**只读**。推送地址已设为 `DISABLED`（`git remote set-url --push upstream DISABLED`），从物理上杜绝误推原作者仓库。
- `private`：`git@github.com:dashitongzhi/iDuanJu-private.git`（个人私人仓库）——**自己的改造主线**。私有内容、实验分支、未决定是否公开的改动只放这里。
- `origin`：`git@github.com:dashitongzhi/iDuanJu.git`（公开 Fork）——**对外发布 + 向上游提 PR**。`origin/main` 与 `private/main` 内容一致，便于在网页上 "Update fork" 并开 PR；`plugin` 分支必须推到这里（App 匿名拉取订阅需要公开可访问）。
- 未经明确指示，不主动执行 `git push`。

### 分支约定

- `main`：集成主线，跟随上游合并，保留本仓库的定制项。
- `plugin`：插件发布分支（`plugin-packages/` + `subscription.json` + `README-plugins.md`），见第 2 节第 4 条。
- 其余分支按 `kral/<feat|fix|refactor|docs|chore>/<short-english-kebab-case>` 命名，用完即合；合并后删除本地分支。

### 上游巡检与定时检查

- `scripts/upstream-watch.sh`：只读巡检 `upstream/main` 新提交与重点模块变更（对比 `$(git rev-parse --git-common-dir)/upstream-watch/last-reviewed`，未标记时默认使用 `git merge-base HEAD upstream/main`），发现更新时在 `.git/upstream-watch/report-YYYYMMDD-HHMM.md` 生成报告并标注受保护定制项碰撞情况；审阅结束后执行 `bash scripts/upstream-watch.sh --mark` 推进已审阅基线。该脚本绝不修改工作区、不合并、不推送。
- 每两天 `09:30`（`30 9 */2 * *`）由 Antigravity 定时巡检 `upstream/main`，仅产出分析与可借鉴建议，**不自动合并、不自动改码、不主动推送**。
