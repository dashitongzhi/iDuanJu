import Foundation

enum HGAccountCloudError: LocalizedError {
    case unavailable(String), invalidResponse, expired, storage
    var errorDescription: String? {
        switch self {
        case .unavailable(let detail): return detail
        case .invalidResponse: return "红果同步响应不完整，本机记录已保留"
        case .expired: return "红果账号会话已失效，请重新登录"
        case .storage: return "无法安全保存红果账号或同步记录"
        }
    }
}

/// The account transport is deliberately separate from anonymous playback.
actor HGAccountCloud {
    struct Snapshot {
        var favorites: [HGSeries]
        var progress: [String: WatchProgress]
    }

    private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private let device: HGDevice
    private let cookie: String
    private let network: URLSession
    private static let base = "https://api5-normal-lq.fqnovel.com"
    private static let path = "/reading/bookapi"
    private static let placeholder = "红果剧集"

    init(auth: HGAccountQR.Authorization, device: HGDevice) throws {
        self.device = device
        guard Self.validID(auth.uid),
              ["sessionid", "sessionid_ss"].contains(where: { !(auth.cookies[$0] ?? "").isEmpty }) else {
            throw HGAccountCloudError.expired
        }
        let allowed = Set(["sessionid", "sessionid_ss", "sid_guard", "uid_tt", "uid_tt_ss",
                           "sid_tt", "odin_tt", "passport_csrf_token", "passport_csrf_token_default",
                           "ttwid", "multi_sids", "sid_ucp_v1", "ssid_ucp_v1"])
        var cookies = auth.cookies.filter { allowed.contains($0.key) }
        guard Self.validID(device.deviceId), Self.validID(device.iid) else { throw HGAccountCloudError.invalidResponse }
        cookies["install_id"] = device.iid
        guard cookies.values.allSatisfy({ value in
            value.utf8.count <= 4096 && value.utf8.allSatisfy { (33...126).contains($0) && $0 != 59 }
        }) else { throw HGAccountCloudError.invalidResponse }
        cookie = cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 20
        network = URLSession(configuration: config, delegate: RejectRedirect(), delegateQueue: nil)
    }

    deinit { network.invalidateAndCancel() }

    static func validID(_ value: String) -> Bool {
        (1...20).contains(value.utf8.count) && value != "0" && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private func json(_ suffix: String, metadata: Bool = false, query: [(String, String)] = [], body: [String: Any]? = nil) async throws -> [String: Any] {
        try Task.checkCancellation()
        let path = metadata ? "/novel/player/multi_video_detail/preload/v1" : Self.path + suffix
        let bytes = try body.map { try JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) } ?? Data()
        let version = HGDevice.appVersion
        let vc = HGDevice.versionCode
        let pairs = [
            ("aid", "8662"), ("app_name", "novelread"), ("device_id", device.deviceId), ("iid", device.iid),
            ("cdid", device.cdid), ("openudid", device.openudid), ("ac", "wifi"),
            ("channel", "ry_hongguo_offlinestore_04"), ("device_platform", "android"), ("os", "android"),
            ("version_name", version), ("version_code", vc), ("manifest_version_code", vc),
            ("update_version_code", vc), ("device_type", "sdk_gphone64_arm64"), ("device_brand", "google"),
            ("os_api", "35"), ("os_version", "15"), ("language", "zh"), ("ssmix", "a")
        ] + query
        let signature = HGPlayerSign.signPOST(path: path, pairs: pairs.sorted { $0.0 < $1.0 },
                                             nowMillis: Int64(Date().timeIntervalSince1970 * 1000),
                                             deviceID: device.deviceId, versionName: version, body: Array(bytes))
        guard let url = URL(string: Self.base + path + "?" + signature.query) else {
            throw HGAccountCloudError.invalidResponse
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.assumesHTTP3Capable = false
        request.httpMethod = body == nil ? "GET" : "POST"
        if body != nil { request.httpBody = bytes }
        for (key, value) in signature.headers { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue(HGDevice.ua, forHTTPHeaderField: "User-Agent")
        request.setValue("6031190", forHTTPHeaderField: "Passport-Sdk-Version")
        request.setValue("8662", forHTTPHeaderField: "X-SS-DP")
        request.setValue("cn", forHTTPHeaderField: "X-Tt-Store-Region")
        request.setValue("did", forHTTPHeaderField: "X-Tt-Store-Region-Src")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")

        var lastError: Error?
        var data = Data()
        var status = 0
        for attempt in 0..<2 {
            try Task.checkCancellation()
            do {
                let (d, response) = try await network.data(for: request)
                data = d
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if attempt == 0 && (500...599).contains(status) {
                    try? await Task.sleep(for: .milliseconds(400))
                    continue
                }
                lastError = nil
                break
            } catch let urlErr as URLError where attempt == 0 && [
                URLError.Code.timedOut, .networkConnectionLost, .cannotConnectToHost,
                .cannotFindHost, .notConnectedToInternet, .dnsLookupFailed
            ].contains(urlErr.code) {
                lastError = urlErr
                try? await Task.sleep(for: .milliseconds(400))
            } catch {
                throw error
            }
        }
        if let lastError { throw lastError }
        if status == 401 { throw HGAccountCloudError.expired }
        if status == 429 { throw HGAccountCloudError.unavailable("红果限制了同步请求，请稍后再试") }
        guard status == 200, !data.isEmpty else {
            throw HGAccountCloudError.unavailable("红果未返回可用的同步数据（HTTP \(status)）")
        }
        guard data.count <= 8 * 1024 * 1024,
              let packet = try? J.parse(data),
              J.str(packet["code"]) == "0",
              [packet["error_code"], J.dict(packet["data"])["error_code"]].allSatisfy({
                  $0 == nil || J.str($0) == "0"
              }) else { throw HGAccountCloudError.invalidResponse }
        return packet
    }

    static func parseHistory(_ row: [String: Any]) -> WatchProgress? {
        let sid = J.firstNonEmpty(J.str(row["book_id_str"]), J.str(row["book_id"]))
        let vid = J.firstNonEmpty(J.str(row["vid_str"]), J.str(row["vid"]))
        let episode = Int(J.str(row["vid_index"])) ?? 0
        let ms = J.double(row["read_timestamp_ms"])
        let seconds = J.double(row["current_play_position"]) / 1000
        let duration = J.double(row["duration"]) / 1000
        guard validID(sid), validID(vid), (1...10000).contains(episode),
              ms.isFinite, ms > 0, seconds.isFinite, (0...86400).contains(seconds) else { return nil }
        let series = HGSeries(seriesId: sid, title: J.str(row["book_name"]), cover: J.str(row["thumb_url"]))
        return WatchProgress(series: series, episodeIndex: episode - 1, episodeNumber: episode, episodeID: vid,
                             seconds: seconds, duration: duration.isFinite && duration > 0 ? duration : 0,
                             updatedAt: Date(timeIntervalSince1970: ms > 100_000_000_000 ? ms / 1000 : ms))
    }

    func read(uid: String, known: [String: HGSeries]) async throws -> Snapshot {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(90))
        func checkDeadline() throws {
            try Task.checkCancellation()
            guard clock.now < deadline else {
                throw HGAccountCloudError.unavailable("红果同步读取超时，本机记录已保留")
            }
        }
        var progress: [String: WatchProgress] = [:]
        var offset = 0
        var pages = Set<[String]>()
        for page in 0..<40 {
            try checkDeadline()
            let packet = try await json("/read_history/list/v", query: [
                ("book_type", "2"), ("limit", "0"), ("offset", String(offset)),
                ("full_field", "false"), ("query_soft_deleted", "false"), ("last_min_read_timestamp_ms", "0"),
                ("is_first_load", offset == 0 ? "true" : "false")
            ])
            let data = J.dict(packet["data"])
            guard let rows = data["data_list"] as? [[String: Any]] else { throw HGAccountCloudError.invalidResponse }
            if !rows.isEmpty {
                let ids = rows.map { J.firstNonEmpty(J.str($0["book_id_str"]), J.str($0["book_id"])) }
                guard pages.insert(ids).inserted else { throw HGAccountCloudError.invalidResponse }
            }
            for row in rows where !J.bool(row["is_delete"]) {
                guard var entry = Self.parseHistory(row) else { continue }
                if entry.series.title.isEmpty {
                    entry.series = known[entry.id] ?? HGSeries(seriesId: entry.series.seriesId, title: Self.placeholder, cover: "")
                }
                if progress[entry.id].map({ $0.updatedAt >= entry.updatedAt }) != true { progress[entry.id] = entry }
            }
            if !J.bool(data["has_more"]) { break }
            guard !rows.isEmpty, page < 39 else { throw HGAccountCloudError.invalidResponse }
            let next = Int(J.str(data["next_offset"])) ?? 0
            offset = next > offset && next < 10_000_000 ? next : offset + 500
        }
        var favorites: [HGSeries] = []
        var seen = Set<String>()
        var shelfOffset = 0
        for _ in 0..<10 {
            try checkDeadline()
            var shelfQuery = [("target_user_id", uid)]
            if shelfOffset > 0 { shelfQuery.append(("offset", String(shelfOffset))) }
            let packet = try await json("/bookshelf/video/list/v", query: shelfQuery)
            let data = J.dict(packet["data"])
            guard let rows = data["video_shelf_info"] as? [[String: Any]] else {
                throw HGAccountCloudError.invalidResponse
            }
            var added = 0
            for row in rows {
                let sid = J.firstNonEmpty(J.str(row["series_id_str"]), J.str(row["series_id"]))
                guard Self.validID(sid) else { throw HGAccountCloudError.invalidResponse }
                guard seen.insert(sid).inserted else { continue }
                added += 1
                let key = "hongguo:" + sid
                var series = progress[key]?.series ?? known[key] ?? HGSeries(seriesId: sid, title: "", cover: "")
                if series.title.isEmpty { series.title = J.firstNonEmpty(J.str(row["series_name"]), J.str(row["book_name"]), Self.placeholder) }
                if series.cover.isEmpty { series.cover = J.firstNonEmpty(J.str(row["cover_url"]), J.str(row["thumb_url"])) }
                favorites.append(series)
            }
            guard J.bool(data["has_more"]), !rows.isEmpty, added > 0 else { break }
            let next = Int(J.str(data["next_offset"])) ?? 0
            let nextOffset = next > shelfOffset ? next : (shelfOffset + rows.count)
            guard nextOffset > shelfOffset else { break }
            shelfOffset = nextOffset
        }
        // Membership is authoritative even when card metadata cannot be refreshed.
        var cards = Dictionary((favorites + progress.values.map(\.series)).map { ($0.id, $0) },
                               uniquingKeysWith: { first, second in first.title == Self.placeholder ? second : first })
        let missing = cards.values.filter { $0.title == Self.placeholder || $0.title.isEmpty }.map(\.seriesId).sorted()
        for chunk in stride(from: 0, to: min(missing.count, 100), by: 20) {
            let batch = Array(missing[chunk..<min(chunk + 20, missing.count)])
            try checkDeadline()
            let result = try? await json("", metadata: true, body: [
                "dr_scene": "preload", "series_id": batch.joined(separator: ","),
                "biz_param": ["detail_page_version": 0, "disable_digg_stat": false,
                              "disable_video_relate_book": false, "need_all_video_definition": false,
                              "need_mp4_align": false, "source": 7, "use_os_player": false, "use_server_dns": false]
            ])
            let payload = J.dict(result?["data"])
            for sid in batch {
                let card = J.dict(J.dict(payload[sid])["video_data"])
                let title = J.str(card["series_title"])
                guard J.firstNonEmpty(J.str(card["series_id_str"]), J.str(card["series_id"])) == sid, !title.isEmpty
                else { continue }
                cards["hongguo:" + sid] = HGSeries(seriesId: sid, title: title,
                    cover: J.firstNonEmpty(J.str(card["series_cover"]), J.str(card["cover_url"])))
            }
        }
        favorites = favorites.map { cards[$0.id] ?? $0 }
        for key in Array(progress.keys) {
            if let card = cards[key] { progress[key]?.series = card }
        }
        // The history list carries the video ID and seek time. Accept a newer
        // progress row only if it supplies a complete matching position.
        let ids = cards.values.compactMap { UInt64($0.seriesId) }.sorted()
        let batches = stride(from: 0, to: ids.count, by: 200).map { start in
            Array(ids[start..<min(start + 200, ids.count)])
        }
        for groupStart in stride(from: 0, to: batches.count, by: 4) {
            try checkDeadline()
            let groupBatches = Array(batches[groupStart..<min(groupStart + 4, batches.count)])
            let collected: [[[String: Any]]] = try await withThrowingTaskGroup(of: [[String: Any]].self) { group in
                for batch in groupBatches {
                    group.addTask {
                        do {
                            let packet = try await self.json("/read_progress/get/v", body: ["book_ids": ["2": batch]])
                            let nested = J.dict(packet["data"])
                            return (packet["video_data"] ?? nested["video_data"]) as? [[String: Any]] ?? []
                        } catch HGAccountCloudError.expired {
                            throw HGAccountCloudError.expired
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            return []
                        }
                    }
                }
                var allRows: [[[String: Any]]] = []
                for try await rows in group { allRows.append(rows) }
                return allRows
            }
            for rows in collected {
                for row in rows {
                    let sid = J.firstNonEmpty(J.str(row["series_id_str"]), J.str(row["series_id"]))
                    let key = "hongguo:" + sid
                    let stamp = J.double(row["last_watch_time"])
                    let index = Int(J.str(row["vid_index"])) ?? 0
                    let vid = J.firstNonEmpty(J.str(row["item_id"]), J.str(row["vid_str"]), J.str(row["vid"]))
                    let pos = Double(J.str(row["current_play_time"])).map { $0 / 1000 }
                    guard let card = cards[key], validPosition(pos), Self.validID(vid), let pos,
                          stamp.isFinite, stamp > 0, (1...10000).contains(index)
                    else { continue }
                    let date = Date(timeIntervalSince1970: stamp > 100_000_000_000 ? stamp / 1000 : stamp)
                    if progress[key].map({ $0.updatedAt >= date }) != true {
                        progress[key] = WatchProgress(series: card, episodeIndex: index - 1, episodeNumber: index,
                            episodeID: vid, seconds: pos, duration: 0, updatedAt: date)
                    }
                }
            }
        }
        return Snapshot(favorites: favorites, progress: progress)
    }

    private func validPosition(_ value: Double?) -> Bool {
        value.map { $0.isFinite && (0...86400).contains($0) } ?? false
    }

    func writeFavorite(_ series: HGSeries, enabled: Bool) async throws {
        guard series.source == .hongguo, Self.validID(series.seriesId) else { throw HGAccountCloudError.invalidResponse }
        _ = try await json("/bookshelf/video/update/v", body: [
            "is_cancelled": false,
            "shark_extra": ["enter_from": "0", "previous_page": "0", "page_list": "0", "is_active_behavior": "1", "inactive_type": "0"],
            "update_bookshelf_video_list": [[
                "book_id": series.seriesId, "book_type": 2, "modify_time": Int64(Date().timeIntervalSince1970 * 1000),
                "video_shelf_operate_type": enabled ? 0 : 1
            ]]
        ])
    }

    func writeProgress(_ p: WatchProgress) async throws {
        guard p.series.source == .hongguo, Self.validID(p.series.seriesId),
              let vid = p.episodeID, Self.validID(vid),
              let sidNumber = UInt64(p.series.seriesId), let vidNumber = UInt64(vid),
              (1...10000).contains(p.episodeNumber), p.seconds.isFinite, (0...86400).contains(p.seconds)
        else { throw HGAccountCloudError.invalidResponse }
        let stamp = Int64(p.updatedAt.timeIntervalSince1970 * 1000)
        let pos = Int64(p.seconds * 1000)
        let dur = Int64(min(86400, max(0, p.duration.isFinite ? p.duration : 0)) * 1000)
        let history: [String: Any] = [
            "book_id": sidNumber, "book_type": 2, "vid": vidNumber, "vid_index": p.episodeNumber,
            "chapter_index": 0, "current_play_position": pos, "player_accumulate_total_time": pos,
            "read_timestamp_ms": stamp, "update_timestamp_ms": stamp, "is_delete": false,
            "is_interactive_game": false, "is_listen_mode": false, "is_multi_season": 0,
            "season_index": 0, "duration": dur, "episode_cnt": p.series.episodeCount
        ]
        _ = try await json("/read_history/update/v", body: ["update_datas": [history]])
        let progress: [String: Any] = [
            "book_id": p.series.seriesId, "book_type": 2, "item_id": vid, "vid_index": p.episodeNumber,
            "current_play_time": pos, "player_cumulative_total_duration": pos, "read_timestamp_ms": stamp,
            "progress_type": 0, "channel_id": 0, "cur_channel_id": 0, "check_timestamp": true,
            "is_listen_mode": false, "is_local_book": false, "listen_and_read": false, "page_index": 0,
            "page_progress_rate": 0, "paragraph_offset": 0, "tone_id": 0
        ]
        _ = try await json("/read_progress/upload/v", body: ["books": [progress]])
    }
}
