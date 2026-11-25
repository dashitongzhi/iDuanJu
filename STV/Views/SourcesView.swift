import SwiftUI

/// 我的 → 片源管理. 红果 is always on; 黄果 (18+) and long-video sites are opt-in and can be
/// hidden behind Face ID (`SourceGate`).
struct SourcesView: View {
    @ObservedObject private var gate = SourceGate.shared
    @State private var message: String?
    @State private var bufferMB = BufferSettings.megabytes
    @State private var cacheBytes: Int64 = 0
    @State private var adStrip = HLSAdFilter.enabled
    @State private var engineKind = PlayerEngineSettings.preferred
    @State private var testingRoutes = false
    @State private var routeResults: [(name: String, detail: String, ok: Bool)] = []
    @State private var currentMissAVMirror: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if gate.lockEnabled && !gate.unlocked {
                    lockedCard
                } else {
                    group("内置") {
                        builtinRow(.hongguo, "play.rectangle.on.rectangle")
                    }
                    group("18+ 片源（默认隐藏）") {
                        Toggle(isOn: Binding(get: { gate.huangguo }, set: { gate.setHuangguo($0) })) {
                            label(DramaSource.huangguo.label, "film.stack", sub: "18+ · 视频站 / App 源 / AI 站；开启后出现在「发现」「搜索」和 AI剧")
                        }.padding(14).accessibilityIdentifier("sources.huangguo")
                        ForEach(Sites.all.filter(\.isAdult)) { s in siteRow(s) }
                    }
                    group("插件与采集站") {
                        NavigationLink(value: Route.plugins) {
                            HStack { label("插件管理", "puzzlepiece.extension", sub: "JS 插件、订阅、苹果 CMS 采集站；成人插件在这里解锁后才显示"); Spacer(); chevron }.padding(14)
                        }.buttonStyle(.plain).accessibilityIdentifier("sources.plugins")
                    }
                    group("频道与漫画（默认隐藏）") {
                        Toggle(isOn: Binding(get: { gate.adultChannels }, set: { gate.setAdultChannels($0) })) {
                            label("成人 Telegram 频道", "paperplane", sub: "预置 @bhg1232 / @NudefilmsTV 及你标记为成人的频道；开启后才出现在「频道」")
                        }.padding(14).accessibilityIdentifier("sources.adultChannels")
                        Toggle(isOn: Binding(get: { gate.adultManga }, set: { gate.setAdultManga($0) })) {
                            label("成人漫画源", "book.closed", sub: "控制成人漫画插件（内置推荐：Manga18fx / Komikindo / 18comic）；插件结果一律过滤未成年人相关标签")
                        }.padding(14)
                    }
                    Text("开启后，该站会出现在「发现」顶部标签和「搜索」结果来源里；关闭后收藏、观看记录仍保留在本机，只是不再显示。所有请求由本机直连站点，部分站点需要先在内置浏览器完成一次 Cloudflare 验证。")
                        .font(.caption).foregroundStyle(STVTheme.secondary).padding(.horizontal, 16)
                    group("连接与线路") {
                        Button { Task { await runRouteSpeedTest() } } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "speedometer").frame(width: 24).foregroundStyle(STVTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(testingRoutes ? "正在测速并优选线路…" : "一键测速并优选线路").foregroundStyle(STVTheme.text)
                                    Text("并发测试红果与已开启片源，自动切换延迟最低的可用节点")
                                        .font(.caption).foregroundStyle(STVTheme.secondary)
                                }
                                Spacer()
                                if testingRoutes { ProgressView() } else { chevron }
                            }.padding(14)
                        }
                        .buttonStyle(.plain)
                        .disabled(testingRoutes)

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
                            }.padding(.horizontal, 14).padding(.bottom, 12)
                        }

                        if gate.enabled.contains(.missav) {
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
                                HStack {
                                    label("MissAV 线路", "arrow.triangle.branch",
                                          sub: currentMissAVMirror.flatMap { URL(string: $0)?.host } ?? "自动竞速优选（点击切换）")
                                    Spacer()
                                    chevron
                                }.padding(14)
                            }
                        }
                    }
                    group("播放设置") {
                        VStack(alignment: .leading, spacing: 10) {
                            label("长视频预缓冲", "arrow.down.circle", sub: "播放时从当前位置向后预先下载到本机，弱网下拖动/连续观看更流畅；短剧仍按预加载后续 3–4 集")
                            Picker("长视频预缓冲", selection: $bufferMB) {
                                ForEach(BufferSettings.options, id: \.self) { Text(BufferSettings.label($0)).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("settings.prebuffer")
                            .compatOnChange(of: bufferMB) { v in BufferSettings.megabytes = v }
                        }.padding(14)
                        Toggle(isOn: Binding(get: { adStrip }, set: { adStrip = $0; HLSAdFilter.enabled = $0 })) {
                            label("去广告", "nosign", sub: "去掉 HLS 片源里插播的广告片段（adjump、异域名短片段、AES 片源中的明文短片段、重复片段）；不会整段丢弃正片的分段标记")
                        }.padding(14).accessibilityIdentifier("settings.adstrip")
                        VStack(alignment: .leading, spacing: 10) {
                            label("播放内核", "cpu", sub: "默认使用系统播放器（原生支持画中画小窗、功耗更低）；如需播放杜比视界/HDR10/DTS/TrueHD 或内置 ASS 字幕，可切换为 MPVKit（暂不支持画中画）")
                            Picker("播放内核", selection: Binding(get: { engineKind }, set: { engineKind = $0; PlayerEngineSettings.preferred = $0 })) {
                                ForEach(PlayerEngineKind.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("settings.engine")
                        }.padding(14)
                        actionRow("清空预缓冲缓存（\(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))，上限 2GB）", "externaldrive.badge.xmark") {
                            PrefetchStore.shared.clearAll()
                            cacheBytes = PrefetchStore.shared.totalBytes()
                            message = "已清空预缓冲缓存"
                        }
                    }
                    group("隐私") {
                        Toggle(isOn: Binding(get: { gate.lockEnabled }, set: { on in Task { await gate.setLock(on) } })) {
                            label("隐藏片源锁（Face ID）", "faceid", sub: "每次启动后需验证才显示 18+ 片源")
                        }.padding(14)
                        actionRow("清除站点验证 Cookie", "trash") {
                            await CFCookies.clearAll()
                            message = "已清除站点 Cookie"
                        }
                        NavigationLink { SiteLogView() } label: {
                            HStack { label("站点诊断日志", "stethoscope", sub: "Cloudflare 验证 / Cookie / UA 记录，可复制给开发者"); Spacer(); chevron }.padding(14)
                        }.buttonStyle(.plain)
                        NavigationLink(value: Route.licenses) {
                            HStack { label("开源许可", "doc.text"); Spacer(); chevron }.padding(14)
                        }.buttonStyle(.plain)
                    }
                    if let message { Text(message).font(.caption).foregroundStyle(STVTheme.accent).padding(.horizontal, 16) }
                }
            }.padding(.vertical, 12)
        }
        .compatDefaultScrollAnchor(DebugScroll.anchor)
        .background(STVTheme.bg.ignoresSafeArea())
        .navigationTitle("片源管理")
        .navigationBarTitleDisplayMode(.inline)
        .task { if gate.lockEnabled { await gate.unlock() } }
        .task {
            cacheBytes = await Task.detached { PrefetchStore.shared.totalBytes() }.value
            currentMissAVMirror = await MissAVSite.shared.currentPicked()
        }
    }

    private func runRouteSpeedTest() async {
        testingRoutes = true
        defer { testingRoutes = false }
        await SiteHTTP.shared.resetTransientFailures()

        let checkMissAV = gate.enabled.contains(.missav)
        let checkJable = gate.enabled.contains(.jable)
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

    private var lockedCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(STVTheme.accent)
            Text("18+ 片源已锁定").font(.headline).foregroundStyle(STVTheme.text)
            Button("用 Face ID 解锁") { Task { await gate.unlock() } }
                .buttonStyle(.borderedProminent).tint(STVTheme.accent)
        }.frame(maxWidth: .infinity).padding(.top, 80)
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(STVTheme.secondary).padding(.horizontal, 20)
            VStack(spacing: 0) { content() }
                .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
        }
    }

    private func builtinRow(_ s: DramaSource, _ icon: String) -> some View {
        HStack {
            label(s.label, icon)
            Spacer()
            Text("内置").font(.caption.weight(.semibold)).foregroundStyle(STVTheme.secondary)
                .padding(.horizontal, 8).padding(.vertical, 3).background(STVTheme.glass, in: Capsule())
        }.padding(14)
    }

    private func siteRow(_ s: DramaSource) -> some View {
        Toggle(isOn: Binding(get: { gate.enabled.contains(s) }, set: { gate.set(s, on: $0) })) {
            label(s.label, "globe", sub: Self.note(s))
        }.padding(14)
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

    private func label(_ t: String, _ icon: String, sub: String? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(STVTheme.text)
            VStack(alignment: .leading, spacing: 2) {
                Text(t).foregroundStyle(STVTheme.text)
                if let sub { Text(sub).font(.caption).foregroundStyle(STVTheme.secondary) }
            }
        }
    }

    private var chevron: some View { Image(systemName: "chevron.right").font(.caption).foregroundStyle(STVTheme.secondary) }

    private func actionRow(_ t: String, _ icon: String, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { HStack { label(t, icon); Spacer(); chevron }.padding(14) }.buttonStyle(.plain)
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
                Button(open == it.id ? "收起许可证全文" : "查看许可证全文") { withAnimation { open = open == it.id ? nil : it.id } }
                    .font(.subheadline.weight(.semibold)).tint(STVTheme.accent)
                    .accessibilityIdentifier("licenses.\(it.id)")
                if open == it.id {
                    ForEach(it.files, id: \.self) { f in
                        Text(text(f)).font(.system(.caption2, design: .monospaced)).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 14))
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
                    Button(expanded ? "收起许可证全文" : "查看 Apache-2.0 全文") { withAnimation { expanded.toggle() } }
                        .font(.subheadline.weight(.semibold)).tint(STVTheme.accent)
                    if expanded {
                        Text(licenseText).font(.system(.caption2, design: .monospaced)).foregroundStyle(STVTheme.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(14)
                .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 8) {
                    Text("yt-dlp").font(.headline).foregroundStyle(STVTheme.text)
                    Text("The Unlicense（公共领域）").font(.subheadline).foregroundStyle(STVTheme.secondary)
                    Link("github.com/yt-dlp/yt-dlp", destination: URL(string: "https://github.com/yt-dlp/yt-dlp")!)
                        .font(.subheadline).tint(STVTheme.accent)
                    Text("Eporner / XVideos / XNXX / Pornhub 的页面结构与接口（Eporner xhr 哈希、html5player、mediaDefinitions）参考了 yt-dlp 的对应 extractor，代码为独立的 Swift 实现。")
                        .font(.caption).foregroundStyle(STVTheme.secondary)
                }
                .padding(14)
                .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 8) {
                    Text("TDLibKit / TDLib").font(.headline).foregroundStyle(STVTheme.text)
                    Text("TDLibKit：MIT · TDLib：Boost Software License 1.0").font(.subheadline).foregroundStyle(STVTheme.secondary)
                    Link("github.com/Swiftgram/TDLibKit", destination: URL(string: "https://github.com/Swiftgram/TDLibKit")!).font(.subheadline).tint(STVTheme.accent)
                    Link("github.com/tdlib/td", destination: URL(string: "https://github.com/tdlib/td")!).font(.subheadline).tint(STVTheme.accent)
                    Text("用于频道 TDLib 登录（私有频道、频道内搜索、机器人 /start）。只使用你自己填写的 api_id / api_hash。").font(.caption).foregroundStyle(STVTheme.secondary)
                }
                .padding(14)
                .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 8) {
                    Text("QuickJS-ng").font(.headline).foregroundStyle(STVTheme.text)
                    Text("MIT License · Copyright © 2017-2024 Fabrice Bellard, Charlie Gordon; © 2023-2025 Ben Noordhuis, Saúl Ibarra Corretgé").font(.subheadline).foregroundStyle(STVTheme.secondary)
                    Link("github.com/quickjs-ng/quickjs", destination: URL(string: "https://github.com/quickjs-ng/quickjs")!).font(.subheadline).tint(STVTheme.accent)
                    Text("插件运行时（v0.10.1，源码内置于 Packages/QuickJS，未修改；沙箱封装 idj_sandbox.c 为本应用代码）。").font(.caption).foregroundStyle(STVTheme.secondary)
                    Button(qjsExpanded ? "收起许可证全文" : "查看 MIT 全文") { withAnimation { qjsExpanded.toggle() } }
                        .font(.subheadline.weight(.semibold)).tint(STVTheme.accent)
                    if qjsExpanded {
                        Text(Bundle.main.url(forResource: "quickjs-ng-LICENSE", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "MIT")
                            .font(.system(.caption2, design: .monospaced)).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                    }
                }
                .padding(14)
                .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                PlayerCoreLicenses()
                VStack(alignment: .leading, spacing: 8) {
                    Text("JMComic-Crawler-Python").font(.headline).foregroundStyle(STVTheme.text)
                    Text("MIT License · Copyright © hect0x7").font(.subheadline).foregroundStyle(STVTheme.secondary)
                    Link("github.com/hect0x7/JMComic-Crawler-Python", destination: URL(string: "https://github.com/hect0x7/JMComic-Crawler-Python")!).font(.subheadline).tint(STVTheme.accent)
                    Text("18comic 插件的图片分段还原（get_num / decode）参考该项目公开的算法，代码为独立的 Swift/JS 实现。").font(.caption).foregroundStyle(STVTheme.secondary)
                }
                .padding(14)
                .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 8) {
                    Text("MangaDex API · 包子漫画 · Telegram 网页预览").font(.headline).foregroundStyle(STVTheme.text)
                    Text("漫画与频道解析均为本应用独立实现；MangaDex 只请求全年龄/轻度分级内容。").font(.caption).foregroundStyle(STVTheme.secondary)
                }
                .padding(14)
                .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            }.padding(16)
        }
        .compatDefaultScrollAnchor(DebugScroll.anchor)
        .background(STVTheme.bg.ignoresSafeArea())
        .navigationTitle("开源许可")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 站点诊断日志 — what the app knows per site (UA, cookie names, cf_clearance expiry) + the CF event log.
struct SiteLogView: View {
    @State private var lines: [String] = SiteLog.all()
    @State private var copied = false

    private var summary: [String] {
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
            VStack(alignment: .leading, spacing: 12) {
                ForEach(summary, id: \.self) { s in
                    Text(s).font(.caption.monospaced()).foregroundStyle(STVTheme.text)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                }
                Text("事件（最新在下）").font(.subheadline.weight(.semibold)).foregroundStyle(STVTheme.secondary).padding(.top, 6)
                if lines.isEmpty { Text("暂无记录").font(.caption).foregroundStyle(STVTheme.secondary) }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    Text(l).font(.caption2.monospaced()).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                }
            }.padding(16)
        }
        .background(STVTheme.bg.ignoresSafeArea())
        .navigationTitle("站点诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button(copied ? "已复制" : "复制") {
                    UIPasteboard.general.string = (summary + [""] + lines).joined(separator: "\n"); copied = true
                }
                Button("清空") { SiteLog.clear(); lines = [] }
            }
        }
        .refreshable { lines = SiteLog.all() }
        .onAppear { lines = SiteLog.all() }
    }
}
