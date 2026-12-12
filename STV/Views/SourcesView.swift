import SwiftUI

/// 我的 → 片源管理. 红果 is always on; 黄果 (18+) and long-video sites are opt-in and can be
/// hidden behind Face ID (`SourceGate`).
struct SourcesView: View {
    @ObservedObject private var gate = SourceGate.shared
    @ObservedObject private var pluginStore = PluginStore.shared
    @ObservedObject private var cmsStore = CMSStore.shared
    @ObservedObject private var danmaku = DanmakuSettings.shared
    @State private var message: String?
    @State private var showHomeOrder = false
    @State private var showAdultManage = false
    @State private var bufferMB = BufferSettings.megabytes
    @State private var cacheBytes: Int64 = 0
    @State private var mediaCacheBytes: Int64 = 0
    @State private var adStrip = HLSAdFilter.enabled
    @State private var engineKind = PlayerEngineSettings.preferred
    @State private var testingRoutes = false
    @State private var routeResults: [(name: String, detail: String, ok: Bool)] = []
    @State private var currentMissAVMirror: String? = nil
    @State private var defaultRate: Double = {
        let saved = UserDefaults.standard.double(forKey: "stv.player.rate")
        let options: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]
        guard saved > 0 else { return 1.0 }
        return options.min(by: { abs($0 - saved) < abs($1 - saved) }) ?? 1.0
    }()
    @State private var autoNext: Bool = UserDefaults.standard.object(forKey: "stv.player.autoNext") as? Bool ?? true
    @State private var autoNextDrama: Bool = UserDefaults.standard.object(forKey: "stv.player.autoNextDrama") as? Bool ?? true
    @State private var backgroundPlay: Bool = UserDefaults.standard.bool(forKey: "stv.player.backgroundPlay")

    private static let rateOptions: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private var homeOrderSummary: String {
        let labels = HomeSource.all.prefix(4).map(\.label)
        return labels.joined(separator: " · ") + (HomeSource.all.count > 4 ? "…" : "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if gate.lockEnabled && !gate.unlocked {
                    DSEmptyState("18+ 片源已锁定", systemImage: "lock.fill", message: "验证后才显示隐藏的片源。", actionTitle: "用 Face ID 解锁") { Task { await gate.unlock() } }
                        .padding(.top, 60)
                } else {
                    DSSection("内置常规片源", separatorInset: 58) {
                        DSRow(title: DramaSource.hongguo.label, icon: "play.rectangle.on.rectangle") { DSStatus(text: "内置", tone: .muted) }
                        DSRow(title: "包子漫画 · MangaDex", icon: "book.closed") { DSStatus(text: "内置", tone: .muted) }
                    }
                    DSSection("首页展示与排序", separatorInset: 58) {
                        DSRow("首页来源排序", icon: "arrow.up.arrow.down", subtitle: homeOrderSummary, value: gate.homeOrder.isEmpty ? "默认" : "自定义", chevron: true) {
                            showHomeOrder = true
                        }
                        .accessibilityIdentifier("sources.homeOrder")
                        DSToggleRow("显示「频道」标签", isOn: Binding(get: { gate.showChannelsTab }, set: { gate.setShowChannelsTab($0) }), icon: "paperplane")
                        DSToggleRow("显示「漫画」标签", isOn: Binding(get: { gate.showMangaTab }, set: { gate.setShowMangaTab($0) }), icon: "book")
                        DSToggleRow("显示「小说」标签", isOn: Binding(get: { gate.showNovelTab }, set: { gate.setShowNovelTab($0) }), icon: "text.book.closed")
                        DSToggleRow("底部导航显示「音乐」", isOn: Binding(get: { gate.showMusicTab }, set: { gate.setShowMusicTab($0) }), icon: "music.note", subtitle: "在底部导航栏显示独立音乐入口")
                        DSToggleRow("启用苹果 CMS 采集站", isOn: Binding(get: { gate.enableCMS }, set: { gate.setEnableCMS($0) }), icon: "server.rack", subtitle: "默认关闭；开启后可在「插件」中管理采集站并在首页与搜索中显示")
                    }
                    DSSection("内置 18+ 片源", separatorInset: 58) {
                        DSToggleRow(DramaSource.huangguo.label, isOn: Binding(get: { gate.huangguo }, set: { gate.setHuangguo($0) }), icon: "film.stack",
                                    subtitle: "18+ · 视频站 / App 源 / AI 站；开启后出现在「首页」「搜索」和 AI剧")
                            .accessibilityIdentifier("sources.huangguo")
                        ForEach(Sites.builtinSites) { s in siteRow(s) }
                        let allBuiltinOn = gate.huangguo && Set(Sites.builtinSites).isSubset(of: gate.enabled)
                        DSRow(allBuiltinOn ? "全部关闭内置 18+ 片源" : "全部开启内置 18+ 片源",
                              icon: allBuiltinOn ? "minus.circle" : "checkmark.circle") {
                            gate.setAllBuiltinAdult(!allBuiltinOn)
                        }
                    }
                    DSSection(gate.enableCMS ? "扩展插件与采集站" : "扩展插件",
                              footer: "这里的启用状态与「插件管理」实时同步。",
                              separatorInset: 58) {
                        DSLinkRow("插件管理", route: Route.plugins, icon: "puzzlepiece.extension", subtitle: gate.enableCMS ? "导入 .idjplugin 插件、订阅、苹果 CMS 采集站与账号登录" : "导入 .idjplugin 插件、订阅与账号登录")
                            .accessibilityIdentifier("sources.plugins")
                        let adultPlugins = pluginStore.plugins.filter {
                            !PluginStore.nativeShadowedIDs.contains($0.id) && $0.manifest.adult && [.video, .shortdrama].contains($0.manifest.type)
                        }
                        let adultCMS = gate.enableCMS ? cmsStore.sites.filter { $0.adult && $0.origin != "TVBox" && !$0.origin.hasPrefix("TVBox") } : []
                        let adultTotal = adultPlugins.count + adultCMS.count
                        let adultEnabledCount = adultPlugins.filter(\.enabled).count + adultCMS.filter(\.enabled).count
                        if adultTotal > 0 {
                            DSRow(
                                "管理 18+ 扩展片源",
                                icon: "lock.shield",
                                subtitle: "支持搜索过滤与一键全开 / 全停，避免长列表占屏",
                                value: "已启用 \(adultEnabledCount)/\(adultTotal)",
                                chevron: true
                            ) {
                                showAdultManage = true
                            }
                        }
                    }
                    DSSection("频道与漫画（18+ 开关）",
                              footer: "开启后，已标记为成人的频道与成人漫画插件才会显示；关闭后收藏、观看记录仍保留在本机，只是不再显示。",
                              separatorInset: 58) {
                        DSToggleRow("成人 Telegram 频道", isOn: Binding(get: { gate.adultChannels }, set: { gate.setAdultChannels($0) }), icon: "paperplane",
                                    subtitle: "你标记为成人的 Telegram 频道；开启后才出现在「频道」")
                            .accessibilityIdentifier("sources.adultChannels")
                        DSToggleRow("成人漫画源", isOn: Binding(get: { gate.adultManga }, set: { gate.setAdultManga($0) }), icon: "book.closed",
                                    subtitle: "总开关：控制成人漫画插件可见性；单个漫画源启用与账号登录请在「插件管理」设置；插件结果一律过滤未成年人相关标签")
                    }
                    connections
                    playback
                    danmakuPreferences
                    privacy
                }
            }
            .padding(.top, 4).padding(.bottom, 32)
        }
        .compatDefaultScrollAnchor(DebugScroll.anchor)
        .dsNavigation("片源管理")
        .dsToast($message, icon: "checkmark.circle.fill")
        .sheet(isPresented: $showHomeOrder) { HomeSourceOrderSheet() }
        .sheet(isPresented: $showAdultManage) { AdultSourcesManageSheet() }
        .task { if gate.lockEnabled { await gate.unlock() } }
        .task { cacheBytes = await Task.detached { PrefetchStore.shared.totalBytes() }.value }
        .task { mediaCacheBytes = await Task.detached { CoverStore.diskBytes() + EpisodePlaybackLoader.diskBytes() }.value }
        .task { currentMissAVMirror = await MissAVSite.shared.currentPicked() }
    }

    /// Line health: one click probes every enabled source and keeps the fastest working mirror.
    private var connections: some View {
        DSSection("连接与线路", footer: "并发测试红果与已开启片源，自动切换延迟最低的可用节点。", separatorInset: 58) {
            VStack(alignment: .leading, spacing: 12) {
                DSRowLabel(title: testingRoutes ? "正在测速并优选线路…" : "一键测速并优选线路", icon: "speedometer",
                           subtitle: "并发测试红果与已开启片源，自动切换延迟最低的可用节点")
                    .contentShape(Rectangle())
                    .onTapGesture { Task { await runRouteSpeedTest() } }
                if !routeResults.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(routeResults.enumerated()), id: \.offset) { _, row in
                            HStack(spacing: 8) {
                                Circle().fill(row.ok ? Color.green : Color.orange).frame(width: 6, height: 6)
                                Text(row.name).font(.caption.weight(.semibold)).foregroundStyle(STVTheme.text)
                                Spacer()
                                Text(row.detail).font(.caption2).foregroundStyle(row.ok ? STVTheme.accent : STVTheme.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                if gate.isEnabled(.missav) {
                    Menu {
                        Button("自动竞速优选") {
                            Task {
                                await MissAVSite.shared.reset()
                                if let picked = try? await MissAVSite.shared.current() {
                                    currentMissAVMirror = picked
                                    message = "MissAV 已重置并自动选路：\(URL(string: picked)?.host ?? picked)"
                                } else {
                                    currentMissAVMirror = nil
                                    message = "MissAV 已重置为自动竞速优选"
                                }
                            }
                        }
                        ForEach(MissAVProvider.mirrors, id: \.self) { m in
                            let host = URL(string: m)?.host ?? m
                            Button {
                                Task {
                                    await MissAVSite.shared.prefer(m)
                                    await SiteHTTP.shared.setPreferred(m, for: .missav)
                                    currentMissAVMirror = m
                                    message = "MissAV 线路已切换为 \(host)"
                                }
                            } label: {
                                if currentMissAVMirror == m { Label(host, systemImage: "checkmark") }
                                else { Text(host) }
                            }
                        }
                    } label: {
                        DSRowLabel(title: "MissAV 线路", icon: "arrow.triangle.branch",
                                   subtitle: currentMissAVMirror.flatMap { URL(string: $0)?.host } ?? "自动竞速优选（点击切换）")
                    }
                }
            }
        }
    }

    private var playback: some View {
        DSSection("播放设置", separatorInset: 58) {
            VStack(alignment: .leading, spacing: 12) {
                DSRowLabel(title: "默认播放倍速", icon: "speedometer", subtitle: "打开任意剧集时默认生效，支持播放器内随时微调")
                SegmentedTabs(
                    items: Self.rateOptions,
                    selection: $defaultRate,
                    label: { String(format: $0.truncatingRemainder(dividingBy: 1) == 0 ? "%.1f×" : "%.2f×", $0) },
                    idPrefix: "settings.rate"
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("settings.rate")
                .compatOnChange(of: defaultRate) { v in
                    UserDefaults.standard.set(v, forKey: "stv.player.rate")
                }
            }
            .dsRow(vertical: 14)
            DSToggleRow("自动连播下一集", isOn: Binding(get: { autoNext }, set: {
                autoNext = $0
                UserDefaults.standard.set($0, forKey: "stv.player.autoNext")
            }), icon: "play.square.stack", subtitle: "当前集播完自动切至下一集")
            DSToggleRow("播完连刷推荐", isOn: Binding(get: { autoNextDrama }, set: {
                autoNextDrama = $0
                UserDefaults.standard.set($0, forKey: "stv.player.autoNextDrama")
            }), icon: "sparkles.tv", subtitle: "追完最后一集后自动衔接下一部推荐短剧")
            DSToggleRow("后台播放（熄屏听剧）", isOn: Binding(get: { backgroundPlay }, set: {
                backgroundPlay = $0
                UserDefaults.standard.set($0, forKey: "stv.player.backgroundPlay")
            }), icon: "headphones", subtitle: "切到后台或锁屏时保持音频继续播放，不中断连播")
            VStack(alignment: .leading, spacing: 12) {
                DSRowLabel(title: "长视频预缓冲", icon: "arrow.down.circle", subtitle: "播放时从当前位置向后预先下载到本机，弱网下拖动/连续观看更流畅；短剧仍按预加载后续 3–4 集")
                SegmentedTabs(items: BufferSettings.options, selection: $bufferMB, label: { BufferSettings.label($0) }, idPrefix: "settings.prebuffer")
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("settings.prebuffer")
                    .compatOnChange(of: bufferMB) { v in BufferSettings.megabytes = v }
            }
            .dsRow(vertical: 14)
            DSToggleRow("去广告", isOn: Binding(get: { adStrip }, set: { adStrip = $0; HLSAdFilter.enabled = $0 }), icon: "nosign",
                        subtitle: "去掉 HLS 片源里插播的广告片段（adjump、异域名短片段、AES 片源中的明文短片段、重复片段）；不会整段丢弃正片的分段标记")
                .accessibilityIdentifier("settings.adstrip")
            VStack(alignment: .leading, spacing: 12) {
                DSRowLabel(title: "播放内核", icon: "cpu", subtitle: "默认使用系统播放器（原生支持画中画小窗、功耗更低）；如需播放杜比视界/HDR10/DTS/TrueHD 或内置 ASS 字幕，可切换为 MPVKit（暂不支持画中画）")
                SegmentedTabs(items: Array(PlayerEngineKind.allCases), selection: Binding(get: { engineKind }, set: { engineKind = $0; PlayerEngineSettings.preferred = $0 }),
                              label: { $0.label }, idPrefix: "settings.engine")
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("settings.engine")
            }
            .dsRow(vertical: 14)
            DSRow("清空预缓冲缓存", icon: "externaldrive.badge.xmark", subtitle: "上限 2GB（空间紧张时自动缩档）", value: ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file)) {
                Task {
                    PrefetchStore.shared.clearAll()
                    cacheBytes = await Task.detached { PrefetchStore.shared.totalBytes() }.value
                    message = "已清空预缓冲缓存"
                }
            }
            DSRow("清空封面与短剧缓存", icon: "photo.on.rectangle.angled", subtitle: "封面上限 300MB · 短剧保留最近 12 集",
                  value: ByteCountFormatter.string(fromByteCount: mediaCacheBytes, countStyle: .file)) {
                Task {
                    await CoverStore.shared.clear()
                    EpisodePlaybackLoader.clearAll()
                    mediaCacheBytes = await Task.detached { CoverStore.diskBytes() + EpisodePlaybackLoader.diskBytes() }.value
                    message = "已清空封面与短剧缓存"
                }
            }
        }
    }

    private var danmakuPreferences: some View {
        DSSection("全局弹幕偏好", separatorInset: 58) {
            DSToggleRow("默认开启弹幕", isOn: $danmaku.enabled, icon: "text.bubble", subtitle: "进入播放器时默认展示顶部弹幕流")
            VStack(alignment: .leading, spacing: 12) {
                DSRowLabel(title: "弹幕显示区域", icon: "rectangle.topthird.inset.filled", subtitle: "限制弹幕仅在画面顶部指定占比内滚动，避免遮挡主角")
                SegmentedTabs(
                    items: Array(DanmakuSettings.Area.allCases),
                    selection: $danmaku.area,
                    label: { $0.label },
                    idPrefix: "settings.dm.area"
                )
            }
            .dsRow(vertical: 14)
            VStack(alignment: .leading, spacing: 12) {
                DSRowLabel(title: "弹幕滚动速度", icon: "hare", subtitle: "调整弹幕横穿画面的默认流速", value: "\(danmaku.speed.label) · \(danmaku.speed.durationLabel)")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 6)], spacing: 6) {
                    ForEach(DanmakuSettings.Speed.allCases) { item in
                        let on = danmaku.speed == item
                        Button {
                            if !on {
                                UISelectionFeedbackGenerator().selectionChanged()
                                danmaku.speed = item
                            }
                        } label: {
                            Text(item.label)
                                .font(.system(size: 12.5, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? STVTheme.accent : STVTheme.text)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .background(
                                    on ? STVTheme.accent.opacity(0.16) : STVTheme.elevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(on ? STVTheme.accent.opacity(0.55) : STVTheme.text.opacity(0.10), lineWidth: 0.8)
                                )
                        }
                        .buttonStyle(PressScale())
                        .accessibilityIdentifier("settings.dm.speed.\(item.id)")
                    }
                }
            }
            .dsRow(vertical: 14)
            VStack(alignment: .leading, spacing: 8) {
                DSRowLabel(title: "弹幕不透明度", icon: "circle.lefthalf.filled", value: "\(Int((danmaku.opacity * 100).rounded()))%")
                Slider(value: $danmaku.opacity, in: 0.20...1.0, step: 0.05)
                    .tint(STVTheme.accent)
            }
            .dsRow(vertical: 12)
            VStack(alignment: .leading, spacing: 10) {
                DSRowLabel(
                    title: "弹幕字号缩放",
                    icon: "textformat.size",
                    value: "\(Int((danmaku.fontScale * 100).rounded()))% · \(Int(danmaku.fontPoints.rounded())) pt"
                )
                Slider(value: $danmaku.fontScale, in: DanmakuSettings.minFontScale...DanmakuSettings.maxFontScale, step: 0.05)
                    .tint(STVTheme.accent)
                HStack(spacing: 6) {
                    ForEach(DanmakuSettings.fontScalePresets, id: \.label) { preset in
                        let on = abs(danmaku.fontScale - preset.scale) < 0.05
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            danmaku.fontScale = preset.scale
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 12, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? STVTheme.accent : STVTheme.text)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(
                                    on ? STVTheme.accent.opacity(0.16) : STVTheme.elevated,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(on ? STVTheme.accent.opacity(0.55) : STVTheme.text.opacity(0.10), lineWidth: 0.8)
                                )
                        }
                        .buttonStyle(PressScale())
                    }
                }
            }
            .dsRow(vertical: 12)
            DSToggleRow("智能防挡字幕", isOn: $danmaku.avoidSubtitle, icon: "captions.bubble", subtitle: "自动避开底部字幕显示区")
        }
    }

    private var privacy: some View {
        DSSection("隐私", separatorInset: 58) {
            DSToggleRow("隐藏片源锁（Face ID）", isOn: Binding(get: { gate.lockEnabled }, set: { on in Task { await gate.setLock(on) } }), icon: "faceid", subtitle: "每次启动后需验证才显示 18+ 片源")
            DSRow("清除站点验证 Cookie", icon: "trash") {
                Task { await CFCookies.clearAll(); message = "已清除站点 Cookie" }
            }
            NavigationLink { SiteLogView() } label: {
                DSRowLabel(title: "站点诊断日志", icon: "stethoscope", subtitle: "Cloudflare 验证 / Cookie / UA 记录，可复制给开发者", chevron: true).dsRow()
            }
            .buttonStyle(DSRowPress())
            DSLinkRow("开源许可", route: Route.licenses, icon: "doc.text")
        }
    }

    private func runRouteSpeedTest() async {
        testingRoutes = true
        defer { testingRoutes = false }
        await SiteHTTP.shared.resetTransientFailures()

        let checkMissAV = gate.isEnabled(.missav)
        let checkJable = gate.isEnabled(.jable)
        let checkHuangguo = gate.huangguo
        var collected: [(Int, (name: String, detail: String, ok: Bool))] = []

        await withTaskGroup(of: (Int, (name: String, detail: String, ok: Bool)).self) { g in
            g.addTask {
                let start = ContinuousClock.now
                var req = URLRequest(url: URL(string: "https://api5-normal-sinfonlinec.fqnovel.com/")!, timeoutInterval: 5)
                req.httpMethod = "HEAD"
                do {
                    _ = try await URLSession.shared.data(for: req)
                    return (0, ("红果短剧", "直连可达 · \(Self.elapsedMs(since: start))ms", true))
                } catch {
                    return (0, ("红果短剧", error.localizedDescription, false))
                }
            }
            if checkMissAV {
                g.addTask {
                    let rows = await MissAVSite.shared.benchmarkAll(timeout: 5)
                    let okRows = rows.filter { $0.status == "OK" }
                    if let best = okRows.min(by: { ($0.ms ?? .max) < ($1.ms ?? .max) }) {
                        await MainActor.run { currentMissAVMirror = best.mirror }
                        let host = URL(string: best.mirror)?.host ?? best.mirror
                        return (1, ("MissAV", "最优 \(host) · \(best.ms ?? 0)ms（可用 \(okRows.count)/\(rows.count)）", true))
                    }
                    let cf = rows.contains { $0.status.hasPrefix("Cloudflare") }
                    return (1, ("MissAV", cf ? "需 Cloudflare 验证（\(okRows.count)/\(rows.count)）" : "全部镜像不可达", false))
                }
            }
            if checkJable {
                g.addTask {
                    let res = await Self.probeFastestMirror(
                        mirrors: JableProvider.mirrors,
                        path: "/latest-updates/",
                        headers: ["User-Agent": DramaSource.jable.userAgent]
                    )
                    if let res {
                        await SiteHTTP.shared.setPreferred(res.mirror, for: .jable)
                        let host = URL(string: res.mirror)?.host ?? res.mirror
                        return (2, ("Jable", "最优 \(host) · \(res.ms)ms", true))
                    }
                    return (2, ("Jable", "镜像不可达或需验证", false))
                }
            }
            if checkHuangguo {
                g.addTask {
                    let cands = Array(HuangguoClient.mirrorCandidates().prefix(4))
                    let res = await Self.probeFastestMirror(
                        mirrors: cands,
                        path: "/api/videos/category/ai-duanju?sort=hot&page=1&size=1",
                        headers: ["User-Agent": HuangguoClient.userAgent],
                        validate: { status, body in HuangguoClient.isAICatalogResponse(status: status, data: Data(body.utf8)) }
                    )
                    if let res {
                        UserDefaults.standard.set(res.mirror, forKey: HuangguoClient.baseKey)
                        let host = URL(string: res.mirror)?.host ?? res.mirror
                        return (3, ("黄果 AI 站", "最优 \(host) · \(res.ms)ms", true))
                    }
                    return (3, ("黄果 AI 站", "当前候选镜像不可用", false))
                }
            }
            for await item in g { collected.append(item) }
        }
        routeResults = collected.sorted { $0.0 < $1.0 }.map(\.1)
        message = "测速完成，已自动优选可用线路"
    }

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let dur = start.duration(to: .now)
        return max(1, Int(dur.components.seconds) * 1000 + Int(dur.components.attoseconds / 1_000_000_000_000_000))
    }

    private static func probeFastestMirror(
        mirrors: [String],
        path: String,
        headers: [String: String],
        validate: (@Sendable (Int, String) -> Bool)? = nil
    ) async -> (mirror: String, ms: Int)? {
        await withTaskGroup(of: (mirror: String, ms: Int)?.self) { g in
            for m in mirrors {
                g.addTask {
                    let start = ContinuousClock.now
                    guard let (body, status, hdrs) = try? await SiteHTTP.shared.raw(m + path, referer: m + "/", headers: headers, timeout: 5) else { return nil }
                    guard (200..<300).contains(status), !SiteHTTP.looksLikeChallenge(status: status, headers: hdrs, body: body) else { return nil }
                    if let validate, !validate(status, body) { return nil }
                    return (m, elapsedMs(since: start))
                }
            }
            var best: (mirror: String, ms: Int)?
            for await item in g {
                guard let item else { continue }
                if best == nil || item.ms < best!.ms { best = item }
            }
            return best
        }
    }

    static func rootDomain(_ s: DramaSource) -> String {
        let parts = s.siteHost.split(separator: ".")
        return parts.count >= 2 ? parts.suffix(2).joined(separator: ".") : s.siteHost
    }

    private func siteRow(_ s: DramaSource) -> some View {
        DSToggleRow(s.label, isOn: Binding(get: { gate.isEnabled(s) }, set: { gate.set(s, on: $0) }), icon: "globe", subtitle: Self.note(s))
    }

    fileprivate struct HomeSourceOrderSheet: View {
        @Environment(\.dismiss) private var dismiss
        @ObservedObject private var gate = SourceGate.shared
        @ObservedObject private var pluginStore = PluginStore.shared
        @ObservedObject private var cmsStore = CMSStore.shared
        @State private var list: [HomeSource] = HomeSource.all
        @State private var draggingRow = false

        var body: some View {
            DSSheet("首页来源排序", subtitle: "按住右侧 ≡ 直接上下拖动排序", onClose: { dismiss() }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HomeSourceOrderRows(
                            sources: list,
                            onChange: { updated in
                                list = updated
                                gate.setHomeOrder(updated.map(\.key))
                            },
                            onDraggingChange: { draggingRow = $0 }
                        )
                        if !gate.homeOrder.isEmpty {
                            Button {
                                DS.tick()
                                withAnimation(DS.select) {
                                    gate.resetHomeOrder()
                                    list = HomeSource.all
                                }
                            } label: {
                                PillButtonPlain(title: "恢复默认顺序", expand: true)
                            }
                            .buttonStyle(PressScale(scale: 0.98))
                        }
                        Text("新启用或新安装的插件会自动排在末尾，也可以随时在首页右上角展开面板里点击「排序」快速调整。")
                            .dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.tertiary).lineSpacing(3).padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 28)
                }
                .scrollDisabled(draggingRow)
            }
            .compatOnChange(of: "\(gate.revision)-\(pluginStore.revision)-\(cmsStore.revision)") { _ in list = HomeSource.all }
            .dsSheetChrome([.medium, .large])
        }
    }

    fileprivate struct AdultSourcesManageSheet: View {
        @Environment(\.dismiss) private var dismiss
        @ObservedObject private var gate = SourceGate.shared
        @ObservedObject private var pluginStore = PluginStore.shared
        @ObservedObject private var cmsStore = CMSStore.shared
        @State private var query = ""

        private var adultPlugins: [InstalledPlugin] {
            let all = pluginStore.plugins.filter { $0.manifest.adult && [.video, .shortdrama].contains($0.manifest.type) }
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return all }
            return all.filter { $0.manifest.name.localizedCaseInsensitiveContains(q) || $0.id.localizedCaseInsensitiveContains(q) }
        }

        private var adultCMS: [CMSSite] {
            guard gate.enableCMS else { return [] }
            let all = cmsStore.sites.filter { $0.adult && $0.origin != "TVBox" && !$0.origin.hasPrefix("TVBox") }
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return all }
            return all.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.api.localizedCaseInsensitiveContains(q) }
        }

        var body: some View {
            DSSheet("18+ 片源管理", subtitle: "共 \(adultPlugins.count + adultCMS.count) 个匹配片源", onClose: { dismiss() }) {
                List {
                    Group {
                        DSTextField("搜索 18+ 插件或采集站…", text: $query, icon: "magnifyingglass")
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        HStack(spacing: 8) {
                            Button {
                                DS.tick()
                                pluginStore.setEnabledBatch(Set(adultPlugins.map(\.id)), true)
                                for c in adultCMS { cmsStore.setEnabled(c.key, true) }
                            } label: { PillButtonPlain(title: "当前全开", expand: true) }
                            .buttonStyle(PressScale())
                            Button {
                                DS.tick()
                                pluginStore.setEnabledBatch(Set(adultPlugins.map(\.id)), false)
                                for c in adultCMS { cmsStore.setEnabled(c.key, false) }
                            } label: { PillButtonPlain(title: "当前全停", expand: true) }
                            .buttonStyle(PressScale())
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 18))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                    ForEach(adultPlugins) { p in
                        DSToggleRow(
                            p.manifest.name,
                            isOn: Binding(get: { p.enabled }, set: { pluginStore.setEnabled(p.id, $0) }),
                            icon: "puzzlepiece.extension",
                            subtitle: "JS 插件 · " + (p.manifest.httpDomains.first ?? p.manifest.id)
                        )
                        .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
                        .listRowBackground(STVTheme.card)
                    }
                    ForEach(adultCMS) { c in
                        DSToggleRow(
                            c.name,
                            isOn: Binding(get: { c.enabled }, set: { cmsStore.setEnabled(c.key, $0) }),
                            icon: "server.rack",
                            subtitle: "苹果 CMS · " + (URL(string: c.api)?.host ?? c.api)
                        )
                        .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
                        .listRowBackground(STVTheme.card)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .dsSheetChrome([.medium, .large])
        }
    }

    static func note(_ s: DramaSource) -> String {
        switch s {
        case .jable: "HLS 直连 · 镜像 jable.tv / fs1.app"
        case .missav: "HLS 多画质 · 原站优先 + 6 镜像并发竞速"
        case .hanime1: "MP4 直链（带签名）· 常需 Cloudflare 验证"
        case .supjav: "多线路（FST/VOE/TV/ST…，不含 LUC）· HLS 经本机代理去伪装头"
        case .eporner: "官方公开 API · HLS + MP4 多画质 · 大陆直连可达"
        case .xvideos: "HLS 自适应 + MP4 · 需代理"
        case .xnxx: "HLS 自适应 + MP4 · 需代理"
        case .pornhub: "HLS 1080P/720P/480P · 需代理"
        case .youporn: "HLS + MP4 多画质 · 需代理"
        case .redtube: "HLS + MP4 多画质 · 需代理"
        case .hqporner: "MP4 多画质（mydaddy.cc 嵌入页）· 需代理"
        default: s.pluginID != nil ? "JS 插件 · " + (PluginStore.snapshot(s.pluginID!)?.manifest.httpDomains.first ?? "") :
                 s.cmsKey != nil ? "苹果 CMS 采集站 · " + (CMSStore.site(s.cmsKey!).flatMap { URL(string: $0.api)?.host } ?? "") : s.siteHost
        }
    }
}

/// AetherEngine (LGPL-3.0 + App Store exception, statically linked) and the libraries it brings:
/// FFmpeg/libzvbi (LGPL, dynamic AetherLib*.framework), dav1d, zimg, libdovi.
struct PlayerCoreLicenses: View {
    @State private var open: String?
    private struct Item: Identifiable {
        let id: String; let title: String; let license: String; let links: [(String, String)]; let note: String; let files: [String]
    }
    private let items: [Item] = [
        Item(id: "hg-current", title: "红果当前播放器签名", license: "Apache-2.0 变换来源 · OpenHongguo / gateway 0613b49",
             links: [("网关源码提交", "https://github.com/my-name-is-alan/get_video_streaming/commit/0613b49")],
             note: "当前 Medusa 封装移植自网关。KS/自定义变换源自 OpenHongguo 05aa580，按原生合成向量核对；具体来源和修改范围见 THIRD_PARTY_NOTICES.md。",
             files: ["HGCurrentPlayer-Apache-2.0"]),
        Item(id: "mpvkit", title: "MPVKit 1.0.0（mpv v0.41.0）", license: "LGPL-2.1-or-later",
             links: [("MPVKit 1.0.0", "https://github.com/mpvkit/MPVKit/tree/1.0.0"), ("mpv.io", "https://mpv.io")],
             note: "iOS 16+ 主力播放内核，内置 libmpv + MoltenVK + libplacebo + libass + libdovi，支持杜比视界、HDR10 与 DTS/TrueHD 软解。",
             files: ["FFmpeg-LGPL-2.1"]),
        Item(id: "ffmpeg", title: "FFmpeg（via MPVKit 1.0.0）", license: "LGPL-2.1-or-later（未启用 GPL）",
             links: [("MPVKit 源码与构建脚本", "https://github.com/mpvkit/MPVKit"), ("ffmpeg.org", "https://ffmpeg.org")],
             note: "随 MPVKit 提供的 LGPL 音视频解复用与解码栈（含 DTS / TrueHD / AC3 / E-AC3 软解）。",
             files: ["FFmpeg-LGPL-2.1"]),
        Item(id: "dav1d", title: "dav1d", license: "BSD-2-Clause · Copyright © VideoLAN and dav1d authors",
             links: [("code.videolan.org/videolan/dav1d", "https://code.videolan.org/videolan/dav1d")], note: "AV1 解码（Libdav1d）。", files: ["dav1d-BSD-2-Clause"]),
        Item(id: "dovi", title: "libdovi（dovi_tool dolby_vision crate）", license: "MIT · Copyright (c) quietvoid and contributors",
             links: [("github.com/quietvoid/dovi_tool", "https://github.com/quietvoid/dovi_tool")],
             note: "Dolby Vision Profile 5/7/8 RPU 解析（MIT）。", files: ["LibDovi-LICENSE"]),
        Item(id: "cpython", title: "CPython 3.13（Python 脚本运行时）", license: "PSF-2.0 · Copyright © Python Software Foundation",
             links: [("python.org", "https://www.python.org"), ("BeeWare Python-Apple-support 3.13-b18", "https://github.com/beeware/Python-Apple-support/releases/tag/3.13-b18")],
             note: "运行 TVBox 的 Python 站点脚本；标准库已精简。内含 Expat、libffi、mpdecimal、bzip2、liblzma、HACL* 等组件，全文见下。部分构建不包含该运行时。",
             files: ["CPython-LICENSE", "CPython-components"]),
    ]
    private func text(_ f: String) -> String {
        Bundle.main.url(forResource: f, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? f
    }
    var body: some View {
        ForEach(items) { it in
            VStack(alignment: .leading, spacing: 8) {
                Text(it.title).font(.headline).foregroundStyle(STVTheme.text)
                Text(it.license).font(.subheadline).foregroundStyle(STVTheme.secondary)
                ForEach(it.links, id: \.1) { l in
                    Link(l.0, destination: URL(string: l.1)!).font(.subheadline).tint(STVTheme.accent)
                }
                Text(it.note).font(.caption).foregroundStyle(STVTheme.secondary)
                Button { withAnimation(DS.panel) { open = open == it.id ? nil : it.id } } label: { MiniButtonLabel(title: open == it.id ? "收起许可证全文" : "查看许可证全文") }.buttonStyle(PressScale())
                    .accessibilityIdentifier("licenses.\(it.id)")
                if open == it.id {
                    ForEach(it.files, id: \.self) { f in
                        Text(text(f)).font(.system(.caption2, design: .monospaced)).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .dsCard(18)
        }
    }
}

/// 开源许可 — third-party code this app ports.
struct LicensesView: View {
    @State private var expanded = false
    @State private var qjsExpanded = false
    private var licenseText: String {
        Bundle.main.url(forResource: "UAV-Downloader-LICENSE", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "Apache License 2.0 — https://www.apache.org/licenses/LICENSE-2.0"
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("UAV-Downloader").font(.headline).foregroundStyle(STVTheme.text)
                    Text("Copyright © ALOS (github.com/Alos21750)\nLicensed under the Apache License, Version 2.0")
                        .font(.subheadline).foregroundStyle(STVTheme.secondary)
                    Link("github.com/Alos21750/UAV-Downloader", destination: URL(string: "https://github.com/Alos21750/UAV-Downloader")!)
                        .font(.subheadline).tint(STVTheme.accent)
                    Text("i短剧 的 MissAV / Jable / SupJav / Hanime1 解析逻辑移植并改写自该项目（基于 commit de92300（2026-11-10 复查仍为最新），Python → Swift，HTML 解析改为正则）。修改内容：站点列表、详情与播放地址解析的 Swift 重写，以及与 i短剧 播放器的对接。")
                        .font(.caption).foregroundStyle(STVTheme.secondary)
                    Button { withAnimation(DS.panel) { expanded.toggle() } } label: { MiniButtonLabel(title: expanded ? "收起许可证全文" : "查看 Apache-2.0 全文") }.buttonStyle(PressScale())
                    if expanded {
                        Text(licenseText).font(.system(.caption2, design: .monospaced)).foregroundStyle(STVTheme.secondary)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .dsCard(18)
                VStack(alignment: .leading, spacing: 8) {
                    Text("yt-dlp").font(.headline).foregroundStyle(STVTheme.text)
                    Text("The Unlicense（公共领域）").font(.subheadline).foregroundStyle(STVTheme.secondary)
                    Link("github.com/yt-dlp/yt-dlp", destination: URL(string: "https://github.com/yt-dlp/yt-dlp")!)
                        .font(.subheadline).tint(STVTheme.accent)
                    Text("Eporner / XVideos / XNXX / Pornhub 的页面结构与接口（Eporner xhr 哈希、html5player、mediaDefinitions）参考了 yt-dlp 的对应 extractor，代码为独立的 Swift 实现。")
                        .font(.caption).foregroundStyle(STVTheme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .dsCard(18)
                VStack(alignment: .leading, spacing: 8) {
                    Text("TDLibKit / TDLib").font(.headline).foregroundStyle(STVTheme.text)
                    Text("TDLibKit：MIT · TDLib：Boost Software License 1.0").font(.subheadline).foregroundStyle(STVTheme.secondary)
                    Link("github.com/Swiftgram/TDLibKit", destination: URL(string: "https://github.com/Swiftgram/TDLibKit")!).font(.subheadline).tint(STVTheme.accent)
                    Link("github.com/tdlib/td", destination: URL(string: "https://github.com/tdlib/td")!).font(.subheadline).tint(STVTheme.accent)
                    Text("用于频道 TDLib 登录（私有频道、频道内搜索、机器人 /start）。只使用你自己填写的 api_id / api_hash。").font(.caption).foregroundStyle(STVTheme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .dsCard(18)
                VStack(alignment: .leading, spacing: 8) {
                    Text("QuickJS-ng").font(.headline).foregroundStyle(STVTheme.text)
                    Text("MIT License · Copyright © 2017-2024 Fabrice Bellard, Charlie Gordon; © 2023-2025 Ben Noordhuis, Saúl Ibarra Corretgé").font(.subheadline).foregroundStyle(STVTheme.secondary)
                    Link("github.com/quickjs-ng/quickjs", destination: URL(string: "https://github.com/quickjs-ng/quickjs")!).font(.subheadline).tint(STVTheme.accent)
                    Text("插件运行时（v0.10.1，源码内置于 Packages/QuickJS，未修改；沙箱封装 idj_sandbox.c 为本应用代码）。").font(.caption).foregroundStyle(STVTheme.secondary)
                    Button { withAnimation(DS.panel) { qjsExpanded.toggle() } } label: { MiniButtonLabel(title: qjsExpanded ? "收起许可证全文" : "查看 MIT 全文") }.buttonStyle(PressScale())
                    if qjsExpanded {
                        Text(Bundle.main.url(forResource: "quickjs-ng-LICENSE", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "MIT")
                            .font(.system(.caption2, design: .monospaced)).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .dsCard(18)
                PlayerCoreLicenses()
                VStack(alignment: .leading, spacing: 8) {
                    Text("JMComic-Crawler-Python").font(.headline).foregroundStyle(STVTheme.text)
                    Text("MIT License · Copyright © hect0x7").font(.subheadline).foregroundStyle(STVTheme.secondary)
                    Link("github.com/hect0x7/JMComic-Crawler-Python", destination: URL(string: "https://github.com/hect0x7/JMComic-Crawler-Python")!).font(.subheadline).tint(STVTheme.accent)
                    Text("18comic 插件的图片分段还原（get_num / decode）参考该项目公开的算法，代码为独立的 Swift/JS 实现。").font(.caption).foregroundStyle(STVTheme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .dsCard(18)
                VStack(alignment: .leading, spacing: 8) {
                    Text("MangaDex API · 包子漫画 · Telegram 网页预览").font(.headline).foregroundStyle(STVTheme.text)
                    Text("漫画与频道解析均为本应用独立实现；MangaDex 只请求全年龄/轻度分级内容。").font(.caption).foregroundStyle(STVTheme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .dsCard(18)
            }.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 32)
        }
        .compatDefaultScrollAnchor(DebugScroll.anchor)
        .dsNavigation("开源许可")
    }
}

/// 站点诊断日志 — what the app knows per site (UA, cookie names, cf_clearance expiry) + the CF event log.
struct SiteLogView: View {
    @State private var lines: [String] = []
    @State private var summary: [String] = []
    @State private var message: String?

    private static func summarize() -> [String] {
        let jar = HTTPCookieStorage.shared.cookies ?? []
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"
        return Sites.all.map { s in
            let hosts = s.siteHosts
            let cookies = jar.filter { c in hosts.contains { CFCookies.domain(c.domain, matches: $0) } }
            let cf = cookies.filter { $0.name == "cf_clearance" }
                .map { "\($0.domain) 至 \($0.expiresDate.map(f.string) ?? "会话")" }
            return "\(s.label)\n  UA：\(SiteLog.shortUA(s.userAgent))\(SiteUA.learned(s) == nil ? "（默认）" : "（验证页学到）")\n  Cookie：\(cookies.isEmpty ? "无" : Set(cookies.map(\.name)).sorted().joined(separator: ", "))\n  cf_clearance：\(cf.isEmpty ? "无" : cf.joined(separator: "；"))"
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(summary, id: \.self) { s in
                    Text(s).font(.caption.monospaced()).foregroundStyle(STVTheme.text)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        .dsCard(16)
                }
                Text("事件（最新在下）").dsFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(STVTheme.secondary).padding(.top, 6)
                if lines.isEmpty { Text("暂无记录").font(.caption).foregroundStyle(STVTheme.secondary) }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    Text(l).font(.caption2.monospaced()).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 32)
        }
        .dsNavigation("站点诊断日志") {
            DSBarButton(systemName: "doc.on.doc") {
                UIPasteboard.general.string = (summary + [""] + lines).joined(separator: "\n"); message = "已复制"
            }
            .accessibilityLabel("复制")
            DSBarButton(systemName: "trash") { SiteLog.clear(); lines = []; message = "已清空" }
                .accessibilityLabel("清空")
        }
        .dsToast($message, icon: "checkmark.circle.fill")
        .refreshable { reload() }
        // Reading the cookie jar for every site once, not on every body.
        .onAppear { reload() }
    }

    private func reload() { lines = SiteLog.all(); summary = Self.summarize() }
}
