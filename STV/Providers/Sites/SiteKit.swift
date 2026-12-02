import Foundation
import Network

// Multi-source long-video sites (MissAV / Jable / SupJav / Hanime1).
// Site parsing is ported from UAV-Downloader (Apache-2.0, https://github.com/Alos21750/UAV-Downloader);
// see 我的 → 片源管理 → 开源许可.

extension DramaSource {
    /// Long-form single-video sites: no episodes, landscape player, "播放源" instead of "选集".
    /// Short-drama plugins (`type: "shortdrama"`) use portrait covers and the vertical swipe player.
    var isLongVideo: Bool {
        if let p = pluginID, PluginStore.snapshot(p)?.manifest.type == .shortdrama { return false }
        return self != .hongguo && self != .huangguo
    }
    /// Hidden until enabled in 片源管理 (and optionally behind Face ID).
    /// Telegram channel videos play in the long-video player but are not a 片源管理 site
    /// (adult channels are gated per channel by `SourceGate.showAdultChannels`).
    var isAdult: Bool {
        if let p = pluginID { return PluginStore.snapshot(p)?.manifest.adult ?? true }
        if let k = cmsKey { return CMSStore.site(k)?.adult ?? true }
        if let u = tvboxUID { return TVBoxStore.isAdult(u) }
        if tvboxLiveUID != nil { return false }
        return isLongVideo && self != .telegram
    }
    var isBuiltin: Bool { !isAdult }
    /// MissAV mirrors want the iPhone Safari UA; the verify sheet must use the same one for `cf_clearance`.
    /// After a Cloudflare pass this is the verify WebView's own `navigator.userAgent` (cf_clearance is bound to it).
    var userAgent: String { SiteUA.learned(self) ?? (self == .missav ? MissAVProvider.userAgent : isTube ? TubeFmt.desktopUA : SiteHTTP.userAgent) }
    /// Mainstream tube sites (desktop pages carry the HLS master).
    var isTube: Bool { [.eporner, .xvideos, .xnxx, .pornhub, .youporn, .redtube, .hqporner].contains(self) }
    /// MissAV exposes resolutions of one stream (画质); the others expose alternative servers (播放源).
    var streamSectionTitle: String { tvboxLiveUID != nil ? "线路" : self == .missav || tvboxUID != nil ? "画质" : "播放源" }
    var siteHost: String {
        switch self {
        case .hongguo: "hongguo"
        case .huangguo: "huangguo"
        case .jable: "jable.tv"
        case .missav: "missav.ai"
        case .hanime1: "hanime1.me"
        case .supjav: "supjav.com"
        case .eporner: "eporner.com"
        case .xvideos: "xvideos.com"
        case .xnxx: "xnxx.com"
        case .pornhub: "pornhub.com"
        case .youporn: "youporn.com"
        case .redtube: "redtube.com"
        case .hqporner: "hqporner.com"
        case .telegram: "t.me"
        default:
            if let p = pluginID { PluginStore.snapshot(p)?.manifest.httpDomains.first ?? p }
            else if let k = cmsKey { URL(string: CMSStore.site(k)?.api ?? "")?.host ?? k }
            else if let u = tvboxUID { TVBoxStore.site(u).map { TVBoxUrl.host($0.api).nonEmptyOr($0.name) } ?? u }
            else if let u = tvboxLiveUID { TVBoxStore.live(u).map { TVBoxUrl.host($0.url).nonEmptyOr($0.name) } ?? u }
            else { rawValue }
        }
    }
}

/// One browsable list on a site (最近更新 / 今日热门 / 某分类 …).
struct SiteCategory: Hashable, Identifiable {
    let id: String
    let title: String
    /// Path (or full query) relative to the site root, without the paging parameter.
    let path: String
    var isRank = false
    var group: String? = nil
}

protocol SiteProvider: Sendable {
    var source: DramaSource { get }
    var categories: [SiteCategory] { get }
    func list(_ c: SiteCategory, page: Int) async throws -> HGPage
    func search(_ q: String, page: Int) async throws -> HGPage
    func detail(_ s: HGSeries) async throws -> HGSeriesDetail
    func resolve(_ s: HGSeries, _ ep: HGEpisode) async throws -> HGResolvedVideo
}

enum Sites {
    static let builtinSites: [DramaSource] = [.jable, .missav, .hanime1, .supjav, .eporner, .xvideos, .xnxx, .pornhub, .youporn, .redtube, .hqporner]
    /// Built-in sites + enabled video plugins + 采集站.
    static var all: [DramaSource] { builtinSites + PluginStore.videoSources() + CMSStore.sources() }
    static func provider(_ s: DramaSource) -> SiteProvider? {
        let s = s.canonical
        if s.pluginID != nil { return JSVideoProvider(source: s) }
        if let k = s.cmsKey { return CMSStore.site(k).map { MacCMSProvider(source: s, site: $0) } }
        if let u = s.tvboxUID { return TVBoxProvider(source: s, uid: u) }
        if let u = s.tvboxLiveUID { return TVBoxLiveProvider(source: s, uid: u) }
        switch s {
        case .jable: return JableProvider()
        case .missav: return MissAVProvider()
        case .hanime1: return Hanime1Provider()
        case .supjav: return SupJavProvider()
        case .eporner: return EpornerProvider()
        case .xvideos, .xnxx: return XVProvider(source: s)
        case .pornhub: return PornhubProvider()
        case .youporn: return YouPornProvider()
        case .redtube: return RedTubeProvider()
        case .hqporner: return HQPornerProvider()
        case .telegram: return TGVideoProvider()
        default: return nil
        }
    }
}

/// Source the user picked on the detail page (播放源), honoured by `PlaybackCoordinator`.
@MainActor enum SitePrefs {
    static var preferredStream: [String: String] = [:]
}

enum SiteError: LocalizedError {
    /// Cloudflare (or similar) interstitial; needs a human pass in `SiteVerifySheet`.
    case needsVerification(DramaSource, String)
    case parse(String)
    var errorDescription: String? {
        switch self {
        case .needsVerification(let s, _): "\(s.label) 需要站点验证（Cloudflare）。点「去验证」在内置浏览器里完成一次验证后重试。"
        case .parse(let m): "解析失败：\(m)"
        }
    }
    var verification: (DramaSource, String)? {
        if case .needsVerification(let s, let u) = self { return (s, u) }
        return nil
    }
}

/// Shared HTTP for all sites: one cookie jar (shared with the verify web view), mirror rotation,
/// Cloudflare detection. Same UA is used by WKWebView so `cf_clearance` stays valid.
actor SiteHTTP {
    static let shared = SiteHTTP()
    static let userAgent = HuangguoClient.userAgent

    private let session: URLSession
    static let mirrorCooldown: TimeInterval = 90

    /// `protocolClasses` lets unit tests stub the network while keeping the real cookie jar.
    init(protocolClasses: [AnyClass]? = nil) {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        c.httpMaximumConnectionsPerHost = 8
        c.httpCookieStorage = .shared
        c.httpShouldSetCookies = true
        c.httpCookieAcceptPolicy = .always
        if let protocolClasses { c.protocolClasses = protocolClasses + (c.protocolClasses ?? []) }
        session = URLSession(configuration: c)
    }
    private var preferred: [DramaSource: String] = [:]
    private var cooldownUntil: [String: Date] = [:]
    private var inflight: [String: Task<(String, Int, [AnyHashable: Any]), Error>] = [:]
    /// Sources whose pages only load through the WebView (URLSession fingerprint rejected).
    private var webFetch: Set<DramaSource> = []
    private var cache: [String: (Date, String)] = [:]

    struct Response: Sendable { let base: String; let url: String; let text: String }

    private struct MirrorAttempt: Sendable {
        let base: String
        let url: String
        let response: Response?
        let challengeURL: String?
        let error: Error?
    }

    private enum RaceEvent: Sendable {
        case attempt(MirrorAttempt)
        case hedge
    }

    func setPreferred(_ base: String, for source: DramaSource) {
        preferred[source] = base
        cooldownUntil[base] = nil
    }

    func preferredMirror(for source: DramaSource) -> String? {
        preferred[source]
    }

    func resetTransientFailures() {
        cooldownUntil.removeAll()
    }

    func orderedMirrors(for source: DramaSource, mirrors: [String], now: Date = Date()) -> [String] {
        var baseOrder = mirrors
        if let p = preferred[source], let i = baseOrder.firstIndex(of: p) {
            baseOrder.remove(at: i)
            baseOrder.insert(p, at: 0)
        }
        var active: [String] = []
        var cooled: [String] = []
        for m in baseOrder {
            if let until = cooldownUntil[m], until > now { cooled.append(m) }
            else { active.append(m) }
        }
        return active + cooled
    }

    static func looksLikeChallenge(status: Int, headers: [AnyHashable: Any], body: String) -> Bool {
        CFDetect.isChallenge(status: status, headers: headers, body: body)
    }

    private func attemptMirror(source: DramaSource, base: String, path: String, headers: [String: String], timeout: TimeInterval?) async -> MirrorAttempt {
        let url = path.hasPrefix("http") ? path : base + path
        do {
            let (text, status, hdrs) = try await raw(url, referer: base + "/", headers: headers, timeout: timeout)
            if Self.looksLikeChallenge(status: status, headers: hdrs, body: text) {
                SiteLog.add("[\(source.label)] CF \(status) \(url) · UA \(SiteLog.shortUA(headers["User-Agent"] ?? "")) · cookies \(CFCookies.names(for: url).joined(separator: ","))")
                return MirrorAttempt(base: base, url: url, response: nil, challengeURL: url, error: SiteError.needsVerification(source, url))
            }
            guard (200..<300).contains(status) else {
                return MirrorAttempt(base: base, url: url, response: nil, challengeURL: nil, error: ProviderError.upstream("HTTP \(status)"))
            }
            return MirrorAttempt(base: base, url: url, response: Response(base: base, url: url, text: text), challengeURL: nil, error: nil)
        } catch {
            return MirrorAttempt(base: base, url: url, response: nil, challengeURL: nil, error: error)
        }
    }

    /// GET `path` against each mirror until one answers with real content.
    /// When multiple active mirrors are supplied, races remaining mirrors after a 2.5s hedge delay so a hung TLS node doesn't stall the UI.
    func get(_ source: DramaSource, mirrors: [String], path: String, headers: [String: String] = [:], ttl: TimeInterval = 120) async throws -> Response {
        var headers = headers
        if headers["User-Agent"] == nil { headers["User-Agent"] = source.userAgent }
        let order = orderedMirrors(for: source, mirrors: mirrors)
        if ttl > 0 {
            for base in order {
                let url = path.hasPrefix("http") ? path : base + path
                if let (t, s) = cache[url], Date().timeIntervalSince(t) < ttl { return Response(base: base, url: url, text: s) }
            }
        }
        var challenge: String?
        var last: Error = ProviderError.upstream("\(source.label) 所有镜像均不可用")

        if order.count <= 1 || path.hasPrefix("http") || webFetch.contains(source) {
            for base in order {
                let url = path.hasPrefix("http") ? path : base + path
                if webFetch.contains(source), let text = await CFSolverHook.fetch(source, url),
                   !Self.looksLikeChallenge(status: 200, headers: [:], body: text) {
                    cache[url] = (Date(), text)
                    return Response(base: base, url: url, text: text)
                }
                let attempt = await attemptMirror(source: source, base: base, path: path, headers: headers, timeout: nil)
                if attempt.error is CancellationError { throw CancellationError() }
                if let resp = attempt.response {
                    cooldownUntil[base] = nil
                    preferred[source] = base
                    cache[url] = (Date(), resp.text)
                    if cache.count > 80 { cache.removeAll() }
                    return resp
                }
                cooldownUntil[base] = Date().addingTimeInterval(Self.mirrorCooldown)
                if let ch = attempt.challengeURL { challenge = challenge ?? ch }
                if let err = attempt.error { last = err }
                if path.hasPrefix("http") { break }
            }
        } else {
            let winner: MirrorAttempt? = await withTaskGroup(of: RaceEvent.self) { g in
                g.addTask { .attempt(await self.attemptMirror(source: source, base: order[0], path: path, headers: headers, timeout: 10)) }
                g.addTask {
                    try? await Task.sleep(for: .milliseconds(1200))
                    return .hedge
                }
                var hedgesLaunched = false
                func launchHedges() {
                    guard !hedgesLaunched else { return }
                    hedgesLaunched = true
                    for (idx, base) in order.dropFirst().enumerated() {
                        g.addTask {
                            if idx > 0 { try? await Task.sleep(for: .milliseconds(idx * 150)) }
                            guard !Task.isCancelled else {
                                return .attempt(MirrorAttempt(base: base, url: base + path, response: nil, challengeURL: nil, error: CancellationError()))
                            }
                            return .attempt(await self.attemptMirror(source: source, base: base, path: path, headers: headers, timeout: 10))
                        }
                    }
                }
                for await event in g {
                    switch event {
                    case .hedge:
                        launchHedges()
                    case .attempt(let a):
                        if a.response != nil {
                            g.cancelAll()
                            return a
                        }
                        if !(a.error is CancellationError) {
                            cooldownUntil[a.base] = Date().addingTimeInterval(Self.mirrorCooldown)
                        }
                        if let ch = a.challengeURL { challenge = challenge ?? ch }
                        if let err = a.error, !(err is CancellationError) { last = err }
                        launchHedges()
                    }
                }
                return nil
            }
            if Task.isCancelled { throw CancellationError() }
            if let winner, let resp = winner.response {
                cooldownUntil[winner.base] = nil
                preferred[source] = winner.base
                cache[resp.url] = (Date(), resp.text)
                if cache.count > 80 { cache.removeAll() }
                return resp
            }
        }

        if let challenge {
            if let r = await solveAndRetry(source, url: challenge, headers: headers) { return r }
            throw SiteError.needsVerification(source, challenge)
        }
        throw last
    }

    /// Non-interactive Cloudflare JS challenge: solve it in a hidden WKWebView, sync cookies + the
    /// WebView's UA, retry once with URLSession; if URLSession is still challenged (fingerprint),
    /// fetch the page through the WebView itself.
    func solveAndRetry(_ source: DramaSource, url: String, headers: [String: String]) async -> Response? {
        guard await CFSolverHook.solve(source, url) else { return nil }
        var h = headers
        h["User-Agent"] = source.userAgent
        let base = URL(string: url).map { "\($0.scheme ?? "https")://\($0.host ?? "")" } ?? ""
        if let (text, status, hdrs) = try? await raw(url, referer: base + "/", headers: h),
           (200..<300).contains(status), !Self.looksLikeChallenge(status: status, headers: hdrs, body: text) {
            SiteLog.add("[\(source.label)] 后台验证后 App 请求成功 \(url)")
            preferred[source] = base
            cache[url] = (Date(), text)
            return Response(base: base, url: url, text: text)
        }
        if let text = await CFSolverHook.fetch(source, url), !Self.looksLikeChallenge(status: 200, headers: [:], body: text) {
            SiteLog.add("[\(source.label)] URLSession 仍被拦，改用 WebView 取页面 \(url)")
            webFetch.insert(source)
            cache[url] = (Date(), text)
            return Response(base: base, url: url, text: text)
        }
        SiteLog.add("[\(source.label)] 后台验证后仍被拦截 \(url)")
        return nil
    }

    func raw(_ url: String, referer: String?, headers: [String: String] = [:], method: String = "GET", body: Data? = nil, timeout: TimeInterval? = nil) async throws -> (String, Int, [AnyHashable: Any]) {
        if let fx = SiteFixtures.lookup(url) { return (fx, 200, [:]) }
        if method == "GET", body == nil {
            let key = "\(url)|\(referer ?? "")|\(headers["User-Agent"] ?? "")"
            if let existing = inflight[key] { return try await existing.value }
            let task = Task { try await self.fetchRaw(url, referer: referer, headers: headers, method: method, body: body, timeout: timeout) }
            inflight[key] = task
            defer { inflight[key] = nil }
            return try await task.value
        }
        return try await fetchRaw(url, referer: referer, headers: headers, method: method, body: body, timeout: timeout)
    }

    private func fetchRaw(_ url: String, referer: String?, headers: [String: String], method: String, body: Data?, timeout: TimeInterval?) async throws -> (String, Int, [AnyHashable: Any]) {
        guard let u = URL(string: url) else { throw ProviderError.invalid("bad url \(url)") }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.httpBody = body
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.assumesHTTP3Capable = false
        if let timeout { r.timeoutInterval = timeout }
        r.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        r.setValue("zh-CN,zh;q=0.9,en;q=0.6", forHTTPHeaderField: "Accept-Language")
        if let referer { r.setValue(referer, forHTTPHeaderField: "Referer") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        // Attach the jar explicitly (incl. cf_clearance synced from WebKit) and store Set-Cookie ourselves,
        // so cookie handling doesn't depend on URLSession's implicit behaviour.
        r.httpShouldHandleCookies = false
        if let jar = HTTPCookieStorage.shared.cookies(for: u), !jar.isEmpty {
            for (k, v) in HTTPCookie.requestHeaderFields(with: jar) { r.setValue(v, forHTTPHeaderField: k) }
        }
        let (d, resp) = try await session.data(for: r)
        let http = resp as? HTTPURLResponse
        if let http, let fields = http.allHeaderFields as? [String: String] {
            let set = HTTPCookie.cookies(withResponseHeaderFields: fields, for: http.url ?? u)
            if !set.isEmpty { HTTPCookieStorage.shared.setCookies(set, for: http.url ?? u, mainDocumentURL: nil) }
        }
        return (String(decoding: d, as: UTF8.self), http?.statusCode ?? 0, http?.allHeaderFields ?? [:])
    }

    /// GET following redirects; returns the body and the final URL (SupJav's lk1 bounce → embed host).
    func fetchFollowing(_ url: String, referer: String?, headers: [String: String] = [:]) async throws -> (String, String) {
        guard let u = URL(string: url) else { throw ProviderError.invalid("bad url \(url)") }
        var r = URLRequest(url: u)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.assumesHTTP3Capable = false
        r.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let referer { r.setValue(referer, forHTTPHeaderField: "Referer") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (d, resp) = try await session.data(for: r)
        let http = resp as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ProviderError.upstream("HTTP \(status) · \(u.host ?? "")") }
        return (String(decoding: d, as: UTF8.self), http?.url?.absoluteString ?? url)
    }

    /// Short GET used for HLS reachability probes; nil body on non-2xx.
    func probe(_ url: String, headers: [String: String], timeout: TimeInterval) async throws -> String? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.assumesHTTP3Capable = false
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (d, resp) = try await session.data(for: r)
        guard let http = resp as? HTTPURLResponse, (200..<400).contains(http.statusCode) else { return nil }
        return String(decoding: d.prefix(65_536), as: UTF8.self)
    }

    func clearPreferred() { preferred = [:]; cache = [:]; cooldownUntil = [:] }
}

/// Watches OS network / VPN-proxy route switches via `NWPathMonitor` and clears transient mirror cooldowns
/// so previously failed nodes recover immediately after proxy or network changes.
final class SiteNetworkMonitor: @unchecked Sendable {
    static let shared = SiteNetworkMonitor()
    private let queue = DispatchQueue(label: "stv.net.monitor")
    private let lock = NSLock()
    private var monitor: NWPathMonitor?
    private var lastSignature: String?

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        monitor = m
        m.pathUpdateHandler = { [weak self] path in
            self?.handle(path)
        }
        m.start(queue: queue)
    }

    private func handle(_ path: NWPath) {
        let ifaces = path.availableInterfaces.map(\.name).joined(separator: ",")
        let sig = "\(path.status)|\(ifaces)|\(path.usesInterfaceType(.other))"
        lock.lock()
        let prev = lastSignature
        lastSignature = sig
        lock.unlock()
        guard let prev, prev != sig, path.status == .satisfied else { return }
        Task {
            await SiteHTTP.shared.resetTransientFailures()
            await MissAVSite.shared.clearTransientState()
            SiteLog.add("[网络] 检测到网络或代理路由切换，已重置节点冷却状态")
        }
    }
}

/// DEBUG-only offline fixtures for simulator tests when the Mac cannot reach the sites:
/// `STV_SITE_FIXTURES=/abs/dir` → serves `<dir>/<url with non-alphanumerics as _>.html` when present.
enum SiteFixtures {
    static func key(_ url: String) -> String {
        String(url.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "_" }) + ".html"
    }
    static func lookup(_ url: String) -> String? {
        #if DEBUG
        guard let dir = ProcessInfo.processInfo.environment["STV_SITE_FIXTURES"], !dir.isEmpty else { return nil }
        let p = (dir as NSString).appendingPathComponent(key(url))
        return try? String(contentsOfFile: p, encoding: .utf8)
        #else
        return nil
        #endif
    }
}

enum SiteParse {
    /// "2:00:12" / "57:03" → seconds.
    static func clock(_ s: String) -> Int {
        let parts = s.trimmingCharacters(in: .whitespaces).split(separator: ":").compactMap { Int($0) }
        return parts.reduce(0) { $0 * 60 + $1 }
    }
    /// "7 187" / "1.2萬" / "12K" → Int.
    static func count(_ s: String) -> Int {
        let t = s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "")
        if let m = HTML.groups("([0-9.]+)\\s*(萬|万|w|k)?", t), let v = Double(m[1]) {
            switch m[2].lowercased() { case "萬", "万", "w": return Int(v * 10_000); case "k": return Int(v * 1_000); default: return Int(v) }
        }
        return 0
    }
    /// Pull the leading 番号 (e.g. "SSIS-123") out of a title.
    static func code(_ title: String) -> String? {
        HTML.groups("^\\s*([A-Za-z]{2,6}-?\\d{2,5}(?:-[A-Za-z0-9]+)?)\\b", title).map { $0[1].uppercased() }
    }
    static func singleEpisode(_ s: HGSeries, page: String, duration: Int) -> [HGEpisode] {
        [HGEpisode(ep: 1, vid: s.seriesId, duration: duration, title: s.title, page: page)]
    }
}

/// Indirection so SiteKit (no WebKit import) can reach the WebKit-based solver; set up in `CFSolver`.
enum CFSolverHook {
    nonisolated(unsafe) static var solveImpl: (@Sendable (DramaSource, String) async -> Bool)?
    nonisolated(unsafe) static var fetchImpl: (@Sendable (DramaSource, String) async -> String?)?
    static func solve(_ s: DramaSource, _ url: String) async -> Bool { await solveImpl?(s, url) ?? false }
    static func fetch(_ s: DramaSource, _ url: String) async -> String? { await fetchImpl?(s, url) }
}
