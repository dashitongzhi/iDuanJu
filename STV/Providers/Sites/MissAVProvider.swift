import Foundation

/// MissAV — list cards are server-rendered; the playlist sits in a p,a,c,k,e,d packed script.
/// Parsing is a port of UAV-Downloader `sites/missav.py` (Apache-2.0). The mirror probing, the
/// `surrit.mrstcdn.store` / `fourhoi.mrstcdn.store` hosts and the endpoint list follow the public
/// behaviour of those sites (as also used by the "MissAV_TuT" Forward widget); no code is copied from it.
struct MissAVProvider: SiteProvider {
    let source = DramaSource.missav
    /// Probe order. Official domains first (proxy-friendly); `.fans` / `.media` kept as fallbacks.
    static let mirrors = [
        "https://missav.ws",
        "https://missav.ai",
        "https://missav123.com",
        "https://missav.live",
        "https://missav.fans",
        "https://missav.media",
    ]
    /// iPhone Safari UA the mirrors serve plain HTML to (also used by the verify sheet so `cf_clearance` matches).
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
    static let probePath = "/dm539/cn/new"
    /// Video CDNs that answer without Cloudflare (bare surrit.com is CF-gated; mrstcdn.store is kept as fallback).
    static let videoHost = "c.surrit.com"
    static let fallbackVideoHosts = ["c.surrit.com", "surrit.mrstcdn.store"]
    static let coverHosts = ["fourhoi.mrstcdn.store", "fourhoi.com"]

    /// Simplified-Chinese listing paths (`/dmNNN/cn/slug`); `sort=` is the site's own ordering parameter.
    let categories: [SiteCategory] = [
        .init(id: "today-hot", title: "今日热门", path: "/dm298/cn/today-hot", isRank: true),
        .init(id: "weekly-hot", title: "本周热门", path: "/dm170/cn/weekly-hot", isRank: true),
        .init(id: "monthly-hot", title: "月度热门", path: "/dm266/cn/monthly-hot", isRank: true),
        .init(id: "chinese-subtitle", title: "中文字幕", path: "/dm278/cn/chinese-subtitle?sort=released_at"),
        .init(id: "chinese-subtitle-week", title: "中文字幕 · 本周最多看", path: "/dm278/cn/chinese-subtitle?sort=weekly_views", isRank: true),
        .init(id: "release", title: "最新发布", path: "/dm632/cn/release?sort=released_at"),
        .init(id: "new", title: "最近更新", path: "/dm539/cn/new"),
        .init(id: "uncensored-leak", title: "无码流出", path: "/dm816/cn/uncensored-leak?sort=released_at"),
        .init(id: "fc2", title: "FC2", path: "/dm473/cn/fc2?sort=released_at"),
        .init(id: "siro", title: "SIRO 素人", path: "/dm36/cn/siro?sort=released_at"),
        .init(id: "madou", title: "麻豆", path: "/dm63/cn/madou?sort=released_at"),
    ]

    static var headers: [String: String] { ["User-Agent": DramaSource.missav.userAgent, "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.6"] }

    static func pageURL(_ path: String, page: Int) -> String {
        guard page > 1 else { return path }
        return path + (path.contains("?") ? "&" : "?") + "page=\(page)"
    }

    /// GET starting from the current mirror, rotating across all remaining mirrors on failure/timeout.
    private func get(_ path: String, ttl: TimeInterval = 120) async throws -> SiteHTTP.Response {
        let base = try await MissAVSite.shared.current()
        let mirrors = [base] + Self.mirrors.filter { $0 != base }
        let r = try await SiteHTTP.shared.get(source, mirrors: mirrors, path: path, headers: Self.headers, ttl: ttl)
        if r.base != base { await MissAVSite.shared.prefer(r.base) }
        return r
    }

    func list(_ c: SiteCategory, page: Int) async throws -> HGPage {
        let r = try await get(Self.pageURL(c.path, page: page))
        return Self.parseList(r.text, base: r.base, page: page)
    }

    func search(_ q: String, page: Int) async throws -> HGPage {
        let enc = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? q
        let r = try await get(Self.pageURL("/cn/search/\(enc)", page: page))
        return Self.parseList(r.text, base: r.base, page: page)
    }

    /// Prefer the CF-free cover host; rebuild from the video id when the card only has a placeholder.
    static func cover(_ raw: String?, id: String, kind: String = "cover-t") -> String {
        var u = (raw ?? "").trimmingCharacters(in: .whitespaces)
        if u.hasPrefix("data:") || u.isEmpty || u.hasSuffix(".mp4") { u = "" }
        if u.contains("//fourhoi.com/") { u = u.replacingOccurrences(of: "//fourhoi.com/", with: "//\(coverHosts[0])/") }
        if u.isEmpty, !id.isEmpty { u = "https://\(coverHosts[0])/\(id.lowercased())/\(kind).jpg" }
        return u
    }

    static func parseList(_ h: String, base: String, page: Int) -> HGPage {
        var items: [HGSeries] = []
        var seen = Set<String>()
        let chunks = h.components(separatedBy: "class=\"thumbnail").dropFirst()
        for chunk in chunks {
            let card = String(chunk.prefix(6000))
            guard let href = HTML.groups("<a\\s+href=\"([^\"]+)\"", card)?[1] else { continue }
            let url = HTML.resolve(base, href)
            guard !url.contains("/search/"), let slug = URL(string: url)?.lastPathComponent,
                  slug.rangeOfCharacter(from: .decimalDigits) != nil, seen.insert(slug).inserted else { continue }
            let img = HTML.groups("<img[^>]*?data-src=\"([^\"]+)\"", card)?[1] ?? HTML.groups("<img[^>]*?\\ssrc=\"(https?[^\"]+)\"", card)?[1]
            var title = HTML.groups("<div class=\"my-2[^\"]*\">\\s*<a[^>]*>(.*?)</a>", card).map { HTML.cleanText($0[1]) } ?? ""
            if title.isEmpty { title = HTML.groups("<img[^>]*?alt=\"([^\"]*)\"", card).map { HTML.unescape($0[1]) } ?? slug.uppercased() }
            let dur = HTML.groups("bottom-1 right-1[^\"]*\">\\s*([0-9:]+)\\s*<", card).map { SiteParse.clock($0[1]) } ?? 0
            items.append(HGSeries(source: .missav, seriesId: slug, title: title, cover: cover(img, id: slug),
                                  subtitle: SiteParse.code(title) ?? slug.uppercased(), duration: dur,
                                  orientation: "landscape", page: url))
        }
        let more = h.contains("page=\(page + 1)")
        return HGPage(items: items, hasMore: !items.isEmpty && more, nextOffset: page + 1)
    }

    private static func detailPath(for s: HGSeries) -> String {
        // Stored URLs may point at an older mirror; only the path is reused.
        s.page.flatMap(HTML.sitePath) ?? "/cn/\(s.seriesId)"
    }

    private func page(_ s: HGSeries) async throws -> SiteHTTP.Response {
        try await get(Self.detailPath(for: s), ttl: 600)
    }

    func detail(_ s: HGSeries) async throws -> HGSeriesDetail {
        let r = try await page(s)
        return Self.parseDetail(r.text, series: s, url: r.url)
    }

    static func field(_ h: String, _ labels: String) -> String? {
        HTML.groups("<span>(?:\(labels)):</span>(.*?)</div>", h).map { $0[1] }
    }

    static func parseDetail(_ h: String, series s: HGSeries, url: String) -> HGSeriesDetail {
        let title = HTML.groups("og:title\"\\s+content=\"([^\"]+)\"", h).map { HTML.unescape($0[1]) } ?? s.title
        let cover = cover(HTML.groups("og:image\"\\s+content=\"([^\"]+)\"", h)?[1], id: s.seriesId, kind: "cover-n")
        let date = HTML.groups("<time datetime=\"[^\"]*\"[^>]*>([^<]+)</time>", h)?[1] ?? ""
        let code = field(h, "番號|番号").map(HTML.cleanText) ?? SiteParse.code(title) ?? ""
        let actors = field(h, "女優|女优").map { HTML.all("<a[^>]*>([^<]+)</a>", $0).map { HTML.cleanText($0[1]) } } ?? []
        let tags = field(h, "類型|类型").map { HTML.all("<a[^>]*>([^<]+)</a>", $0).map { HTML.cleanText($0[1]) } } ?? []
        let maker = field(h, "發行商|发行商").map(HTML.cleanText)
        let desc = HTML.groups("og:description\"\\s+content=\"([^\"]*)\"", h).map { HTML.unescape($0[1]) } ?? ""
        let meta = [code.isEmpty ? nil : "番号 \(code)", date.isEmpty ? nil : "发行 \(date)"].compactMap { $0 }.joined(separator: " · ")
        return HGSeriesDetail(source: .missav, seriesId: s.seriesId, title: title, cover: cover,
                              desc: [meta, desc].filter { !$0.isEmpty }.joined(separator: "\n"),
                              author: maker, actors: actors, onlineTime: 0, totalEps: 1,
                              episodes: SiteParse.singleEpisode(s, page: url, duration: s.duration),
                              tags: Array(tags.prefix(16)), episodeLabel: s.duration > 0 ? Fmt.clock(s.duration) : "长视频")
    }

    /// Video CDN host and UUID from the unpacked player script (supports BunnyCDN `*.b-cdn.net`, `c.surrit.com`, and `surrit.*`).
    static func streamSource(_ h: String) -> (host: String, uuid: String)? {
        let uuid = "([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})"
        for js in JSUnpacker.unpackedScripts(h) {
            if let m = HTML.groups("https?://([a-z0-9.-]+)/\(uuid)/(?:playlist|[0-9]+(?:x[0-9]+|p)/video|[^\"'\\s\\\\]+)\\.m3u8", js) {
                return (m[1].lowercased(), m[2].lowercased())
            }
            if let m = HTML.groups("https?://([a-z0-9.-]*surrit\\.[a-z0-9.]+)/\(uuid)/", js) {
                return (m[1].lowercased(), m[2].lowercased())
            }
        }
        if let m = HTML.groups("https?:\\\\?/\\\\?/([a-z0-9.-]+)\\\\?/\(uuid)\\\\?/(?:playlist|[0-9]+(?:x[0-9]+|p)\\\\?/video)\\.m3u8", h) {
            return (m[1].lowercased(), m[2].lowercased())
        }
        if let m = HTML.groups("([a-z0-9.-]*surrit\\.[a-z0-9.]+)\\\\?/\(uuid)\\\\?/", h) {
            return (m[1].lowercased(), m[2].lowercased())
        }
        return nil
    }

    static func videoUUID(_ h: String) -> String? {
        streamSource(h)?.uuid
    }

    static func isPlaylist(_ text: String) -> Bool {
        text.contains("#EXTM3U") && (text.contains("#EXTINF") || text.contains("#EXT-X-STREAM-INF") || text.contains("#EXT-X-TARGETDURATION"))
    }

    /// Extracts sorted quality variants plus the `自动` master stream from a master `#EXTM3U` playlist.
    static func streamsFromMaster(_ master: String, root: String, headers: [String: String]) -> [HGStream] {
        guard isPlaylist(master) else { return [] }
        let masterURL = "\(root)/playlist.m3u8"
        var byHeight: [Int: String] = [:]
        for v in HLSPlaylist.variants(master, masterURL) where v.height > 0 {
            if byHeight[v.height] == nil { byHeight[v.height] = v.url }
        }
        var out = byHeight.keys.sorted(by: >).map { h in
            HGStream(streamId: "missav-\(h)p", quality: "\(h)P", url: byHeight[h]!, key: "", height: h, kind: .hls, headers: headers)
        }
        if !out.isEmpty {
            out.append(HGStream(streamId: "missav-auto", quality: "自动", url: masterURL, key: "", kind: .hls, headers: headers))
        }
        return out
    }

    static func streamHeaders(forHost host: String, site: String) -> [String: String] {
        // c.surrit.com rejects mirror Referers (e.g. missav.fans / missav.media) with 403; use an accepted origin.
        let origin = (host.hasSuffix("surrit.com") && (site.contains("missav.fans") || site.contains("missav.media")))
            ? "https://missav.ws"
            : site
        return ["Referer": origin + "/", "Origin": origin, "User-Agent": DramaSource.missav.userAgent]
    }

    /// Candidate video CDN hosts in probe order: the host extracted from the page, then the known-good list.
    static func candidateVideoHosts(extracted: String?) -> [String] {
        var hosts: [String] = []
        if let h = extracted?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !h.isEmpty, h != "surrit.com", !h.hasSuffix("mrstcdn.store") {
            hosts.append(h)
        }
        for h in fallbackVideoHosts where !hosts.contains(h) { hosts.append(h) }
        if let h = extracted?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !h.isEmpty, !hosts.contains(h) {
            hosts.append(h)
        }
        return hosts
    }

    /// 1080P/720P/480P/360P variants that actually answer across candidate CDN hosts, plus the master as 自动.
    static func streams(uuid: String, site: String, preferredHost: String? = nil) async -> [HGStream] {
        let hosts = candidateVideoHosts(extracted: preferredHost)
        if hosts.isEmpty { return [] }
        let fastStreams = await withTaskGroup(of: [HGStream].self, returning: [HGStream].self) { g in
            for (index, host) in hosts.enumerated() {
                let hdr = streamHeaders(forHost: host, site: site)
                let root = "https://\(host)/\(uuid)"
                let masterURL = "\(root)/playlist.m3u8"
                g.addTask {
                    if index > 0 {
                        try? await Task.sleep(for: .milliseconds(150 * index))
                    }
                    guard !Task.isCancelled,
                          let master = try? await SiteHTTP.shared.probe(masterURL, headers: hdr, timeout: 4) else {
                        return []
                    }
                    return streamsFromMaster(master, root: root, headers: hdr)
                }
            }
            for await result in g {
                if !result.isEmpty {
                    g.cancelAll()
                    return result
                }
            }
            return []
        }
        if !fastStreams.isEmpty { return fastStreams }
        let fixed = [1080, 720, 480, 360]
        for host in hosts {
            let hdr = streamHeaders(forHost: host, site: site)
            let root = "https://\(host)/\(uuid)"
            var ok: [Int: String] = [:]
            await withTaskGroup(of: (Int, String, String?).self) { g in
                for height in fixed {
                    let url = "\(root)/\(height)p/video.m3u8"
                    g.addTask {
                        let t = try? await SiteHTTP.shared.probe(url, headers: hdr, timeout: 4)
                        return (height, url, t)
                    }
                }
                for await (height, url, text) in g {
                    guard let text, isPlaylist(text) else { continue }
                    ok[height] = url
                }
            }
            let out = ok.keys.sorted(by: >).map { h in
                HGStream(streamId: "missav-\(h)p", quality: "\(h)P", url: ok[h]!, key: "", height: h, kind: .hls, headers: hdr)
            }
            if !out.isEmpty { return out }
        }
        return []
    }

    func resolve(_ s: HGSeries, _ ep: HGEpisode) async throws -> HGResolvedVideo {
        let path = Self.detailPath(for: s)
        var r = try await page(s)
        var src = Self.streamSource(r.text)
        var tried = 1
        if src == nil {
            SiteLog.add("[MissAV] 未找到视频 ID · \(r.url) · len=\(r.text.count) · title=\(CFDetect.title(r.text))")
            for mirror in Self.mirrors where mirror != r.base {
                tried += 1
                do {
                    let alt = try await SiteHTTP.shared.get(source, mirrors: [mirror], path: path, headers: Self.headers, ttl: 0)
                    if let found = Self.streamSource(alt.text) {
                        r = alt
                        src = found
                        await MissAVSite.shared.prefer(mirror)
                        SiteLog.add("[MissAV] 切换镜像成功 \(mirror)")
                        break
                    }
                    SiteLog.add("[MissAV] 镜像仍无视频 ID · \(alt.url) · len=\(alt.text.count) · title=\(CFDetect.title(alt.text))")
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    SiteLog.add("[MissAV] 镜像切换失败 \(mirror) · \(error.localizedDescription)")
                }
            }
        }
        guard let src else {
            throw SiteError.parse("MissAV 页面里没有找到视频 ID（已尝试 \(tried) 个镜像，可在「站点诊断日志」查看详情）")
        }
        let list = await Self.streams(uuid: src.uuid, site: r.base, preferredHost: src.host)
        guard let first = list.first else { throw ProviderError.upstream("MissAV 视频 CDN（\(src.host)）无响应") }
        return HGResolvedVideo(vid: s.seriesId, url: first.url, key: nil, duration: Double(s.duration), expiresAt: nil, err: nil, streams: list)
    }
}

/// ensureSite: probe mirrors in order, keep the first that serves a real list page (not a challenge).
/// The pick is cached in memory and in UserDefaults; Cloudflare is only surfaced when every mirror is behind it.
actor MissAVSite {
    static let shared = MissAVSite()
    private static let key = "stv.missav.site.v2"
    private var picked: String? = UserDefaults.standard.string(forKey: key).flatMap { MissAVProvider.mirrors.contains($0) ? $0 : nil }
    private var probing: Task<ProbeResult, Error>?
    /// Last probe result per mirror, for 片源管理 / debugging.
    private(set) var report: [String: String] = [:]

    func currentPicked() -> String? { picked }

    func clearTransientState() { probing = nil }

    func prefer(_ site: String) {
        guard MissAVProvider.mirrors.contains(site) else { return }
        picked = site
        UserDefaults.standard.set(site, forKey: Self.key)
    }

    static func looksLikeList(_ html: String) -> Bool {
        guard !isChallenge(html) else { return false }
        return html.contains("thumbnail") || html.contains("text-secondary") || html.contains("fourhoi") || html.contains("surrit")
    }

    static func isChallenge(_ html: String) -> Bool {
        let lower = html.lowercased()
        let hasCards = lower.contains("thumbnail") || lower.contains("text-secondary") || lower.contains("surrit")
        if hasCards && html.count > 12_000 { return false }   // real pages also embed cdn-cgi/challenge scripts
        if CFDetect.isChallengeTitle(CFDetect.title(html)) { return true }
        let human = lower.contains("verify you are human") || lower.contains("performing security verification")
            || lower.contains("checking your browser") || lower.contains("cf-browser-verification")
        return human && html.count < 20_000
    }

    /// After a Cloudflare pass: forget the pick so the next request re-probes with the new cookies/UA
    /// (the verified mirror may differ from the cached one).
    func reset() async {
        picked = nil
        UserDefaults.standard.removeObject(forKey: Self.key)
        await SiteHTTP.shared.clearPreferred()
    }

    func current(invalidating bad: String? = nil) async throws -> String {
        if let bad, picked == bad { picked = nil; UserDefaults.standard.removeObject(forKey: Self.key); await SiteHTTP.shared.clearPreferred() }
        if let picked { return picked }
        if let probing { return try await probing.value.site }
        let t = Task { try await Self.probeAll(excluding: bad) }
        probing = t
        defer { probing = nil }
        let result = try await t.value
        report = result.report
        let site = result.site
        picked = site
        UserDefaults.standard.set(site, forKey: Self.key)
        return site
    }

    private struct MirrorOutcome: Sendable {
        let index: Int
        let base: String
        let statusLabel: String
        let ok: Bool
        let challengedURL: String?
        let ms: Int?
    }

    private static func probeOne(index: Int, base: String, timeout: TimeInterval) async -> MirrorOutcome {
        let url = base + MissAVProvider.probePath
        let start = ContinuousClock.now
        do {
            let (text, status, hdrs) = try await SiteHTTP.shared.raw(url, referer: base + "/", headers: MissAVProvider.headers, timeout: timeout)
            let dur = start.duration(to: .now)
            let ms = max(1, Int(dur.components.seconds) * 1000 + Int(dur.components.attoseconds / 1_000_000_000_000_000))
            if (200..<300).contains(status), looksLikeList(text) {
                return MirrorOutcome(index: index, base: base, statusLabel: "OK", ok: true, challengedURL: nil, ms: ms)
            }
            if isChallenge(text) || SiteHTTP.looksLikeChallenge(status: status, headers: hdrs, body: text) {
                SiteLog.add("[MissAV] 探测 \(base) → Cloudflare \(status) · cookies \(CFCookies.names(for: url).joined(separator: ","))")
                return MirrorOutcome(index: index, base: base, statusLabel: "Cloudflare \(status)", ok: false, challengedURL: url, ms: ms)
            }
            return MirrorOutcome(index: index, base: base, statusLabel: "HTTP \(status)", ok: false, challengedURL: nil, ms: ms)
        } catch {
            SiteLog.add("[MissAV] 探测 \(base) → \(error.localizedDescription)")
            let msg = (error as? URLError).map { "网络错误 \($0.code.rawValue)" } ?? error.localizedDescription
            return MirrorOutcome(index: index, base: base, statusLabel: msg, ok: false, challengedURL: nil, ms: nil)
        }
    }

    /// Happy Eyeballs staggered concurrent mirror race; returns the first healthy mirror immediately.
    private static func probeAll(solved: Bool = false, excluding bad: String? = nil) async throws -> ProbeResult {
        var rep: [String: String] = [:]
        var challengedByIdx: (Int, String)?
        let candidates = MissAVProvider.mirrors.filter { $0 != bad } + (bad.map { MissAVProvider.mirrors.contains($0) ? [$0] : [] } ?? [])
        let winner: MirrorOutcome? = await withTaskGroup(of: MirrorOutcome?.self) { g in
            for (i, base) in candidates.enumerated() {
                g.addTask {
                    if i > 0 { try? await Task.sleep(for: .milliseconds(i * 180)) }
                    guard !Task.isCancelled else { return nil }
                    return await probeOne(index: i, base: base, timeout: 6)
                }
            }
            for await outcome in g {
                guard let o = outcome else { continue }
                rep[o.base] = o.statusLabel
                if o.ok {
                    g.cancelAll()
                    return o
                }
                if let ch = o.challengedURL, challengedByIdx == nil || o.index < challengedByIdx!.0 {
                    challengedByIdx = (o.index, ch)
                }
            }
            return nil
        }
        if let winner {
            SiteLog.add("[MissAV] 选中镜像 \(winner.base)（\(winner.ms ?? 0)ms）")
            return ProbeResult(site: winner.base, report: rep)
        }
        if let (_, challenged) = challengedByIdx {
            if !solved, await CFSolverHook.solve(.missav, challenged) { return try await probeAll(solved: true) }
            throw SiteError.needsVerification(.missav, challenged)
        }
        throw ProviderError.upstream("MissAV 所有镜像均不可用：" + MissAVProvider.mirrors.map { "\(URL(string: $0)?.host ?? $0) \(rep[$0] ?? "-")" }.joined(separator: "；"))
    }

    /// Concurrent full benchmark across all mirrors (for settings speed-test UI); prefers the fastest healthy mirror.
    func benchmarkAll(timeout: TimeInterval = 5) async -> [(mirror: String, status: String, ms: Int?)] {
        let outcomes = await withTaskGroup(of: MirrorOutcome.self) { g in
            for (i, base) in MissAVProvider.mirrors.enumerated() {
                g.addTask { await Self.probeOne(index: i, base: base, timeout: timeout) }
            }
            var list: [MirrorOutcome] = []
            for await o in g { list.append(o) }
            return list.sorted { $0.index < $1.index }
        }
        var rep: [String: String] = [:]
        for o in outcomes { rep[o.base] = o.statusLabel }
        report = rep
        if let fastest = outcomes.filter(\.ok).min(by: { ($0.ms ?? .max) < ($1.ms ?? .max) }) {
            prefer(fastest.base)
            await SiteHTTP.shared.setPreferred(fastest.base, for: .missav)
            SiteLog.add("[MissAV] 测速优选 \(fastest.base)（\(fastest.ms ?? 0)ms）")
        }
        return outcomes.map { ($0.base, $0.statusLabel, $0.ms) }
    }

    struct ProbeResult: Sendable {
        let site: String
        let report: [String: String]
    }
}
