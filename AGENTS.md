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
   - 保留系统原生 `TabView`（5 个 Tab：`首页` / `TVBox` / `找剧` / `搜索` / `我的`），不引入上游的悬浮 `GlassTabBar` 与 `GlassNavigationRail`。
   - 推送进入详情或播放器时隐藏 TabBar，返回根页面恢复（`.toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)`）。
   - 外层保留 `GeometryReader` 注入 `.environment(\.layoutMetrics, ...)`（供上游详情/列表响应式布局读取），并保留冷启动与切前台时触发 `HGAccountSync.shared.refreshIfDue()`。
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
     - `STV/Playback/PlaybackCoordinator.swift`
     - `STV/Views/DramaDetailView.swift`（包括 iPad 双栏侧边栏在内的全部续播按钮均使用 `Route.play(series, nil)` 与 `resumeIndex(in:)`）
     - `STV/Views/HomeView.swift`
     - `STV/Views/ProfileView.swift`
     - `STV/Views/SharedViews.swift`
     - `STV/Views/VerticalPlayerView.swift`
3. **播放器防误触顶部回滚**
   - 保留 `STV/Views/VerticalPlayerView.swift` 中的 `EpisodeFeedScrollConfiguration`（挂载在 `LazyVStack(...).scrollTargetLayout()` 上，禁用剧集纵向 `UIScrollView.scrollsToTop`），以及 `STVUITests/PlayerUITests.swift` 中的 `testTopEdgeTapsKeepCurrentEpisode()`。
4. **内置漫画插件与插件登录/验证引导**
   - 保留新增内置漫画插件 `ehentai`、`picacg` 及增强版 `jm18comic`（`PluginsSrc/ehentai/*`、`PluginsSrc/picacg/*`、`PluginsSrc/jm18comic/*`、`STV/Resources/Plugins/{ehentai,picacg,jm18comic}.idjplugin`）。
   - 保留宿主插件框架扩展（`STV/Plugins/PluginCF.swift`、`PluginManifest.swift`、`PluginNet.swift`、`PluginProviders.swift`、`PluginRuntime.swift`、`PluginStore.swift`、`STV/Views/PluginViews.swift`、`STV/Manga/MangaViews.swift`、`STVTests/PluginTests.swift`）：独立浏览器登录页与会话 Cookie 持久化、允许 `authorization` 请求头、密钥清除、内置插件同 ID 升级提示及漫画页登录/验证引导操作条。

---

## 3. 真机原位无损升级规范

- **严禁卸载**：向已安装 `com.local.STV` 的物理 iPhone 安装新版时，**绝不执行卸载重装**，避免清空本机数据与 Keychain 登录态。
- **安装前备份**：使用 `xcrun devicectl device copy from` 提前备份设备的 `Library/Preferences`（含 `com.local.STV.plist`）与 `Library/Application Support` 到仓库外备份目录，升级后核查关键文件完整性。
- **签名与权限对齐**：真机上现有 `com.local.STV` 使用个人开发证书（Team `2HD5836RZ2`）、描述文件 `Sloane` 及原始 entitlements（`application-identifier = 2HD5836RZ2.com.niki.xwt`、`keychain-access-groups = ["2HD5836RZ2.*", "com.apple.token"]`）。重签时沿用该证书、描述文件与 entitlements（清理扩展属性后重签所有嵌入 `.framework` 与 `STV.app`），确保 `devicectl device install app` 原位升级通过且 Keychain 访问权限不断裂。

---

## 4. Git 远端约定

- `upstream`：`git@github.com:my-name-is-alan/iDuanJu.git`（原作者开源仓库）
- `private`：`git@github.com:dashitongzhi/iDuanJu-private.git`（个人私人仓库）
- `origin`：`git@github.com:dashitongzhi/iDuanJu.git`（公开 Fork）
- 未经明确指示，不主动执行 `git push`。
