import Foundation
import ImageIO

/// One website authorization attempt. Credentials remain in this attempt's cookie jar.
actor HGAccountQR {
    struct Challenge: Sendable {
        let png: Data
        let expiresAt: Date
    }

    struct Authorization: Codable, Sendable {
        let uid: String
        let name: String
        let cookies: [String: String]
    }

    private enum Failure: LocalizedError {
        case request, response, expired, cancelled
        var errorDescription: String? {
            switch self {
            case .request: return "红果登录服务暂时不可用，请重试"
            case .response: return "红果未确认登录，请重新获取二维码"
            case .expired: return "二维码已过期，请重新获取"
            case .cancelled: return "已取消红果扫码登录"
            }
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private static let origin = URL(string: "https://hongguoduanju.com/")!
    private let network: URLSession
    private let cookies: HTTPCookieStorage?
    private var token: String?
    private var deadline: ContinuousClock.Instant?

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpShouldSetCookies = true
        cfg.timeoutIntervalForResource = 16
        cookies = cfg.httpCookieStorage
        network = URLSession(configuration: cfg, delegate: NoRedirect(), delegateQueue: nil)
    }

    deinit { network.invalidateAndCancel() }

    func start() async throws -> Challenge {
        guard token == nil, cookies != nil else { throw Failure.response }
        let data = try await requestJSON("get_qrcode/", fields: [("next", Self.origin.absoluteString)])
        let key = J.str(data["token"])
        guard !key.isEmpty, key.utf8.count <= 8192,
              let image = Self.png(J.str(data["qrcode"])) else { throw Failure.response }
        let date = Date()
        let value = Double(J.str(data["expire_time"]))
        var seconds = value ?? 180
        if seconds > 1_000_000_000_000 { seconds /= 1000 }
        if seconds > 1_000_000_000 { seconds -= date.timeIntervalSince1970 }
        guard seconds.isFinite, seconds > 0 else { throw Failure.expired }
        let valid = min(600, seconds)
        token = key
        deadline = ContinuousClock().now.advanced(by: .seconds(valid))
        return Challenge(png: image, expiresAt: date.addingTimeInterval(valid))
    }

    func authorize() async throws -> Authorization {
        guard let key = token, let deadline else { throw Failure.expired }
        defer { token = nil; self.deadline = nil }
        let clock = ContinuousClock()
        var failures = 0
        while clock.now < deadline {
            try await Task.sleep(for: .milliseconds(1800))
            guard clock.now < deadline else { break }
            let data: [String: Any]
            do {
                data = try await requestJSON("check_qrconnect/", fields: [
                    ("next", Self.origin.absoluteString), ("token", key)
                ])
                failures = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                failures += 1
                guard failures < 3 else { throw error }
                continue
            }
            switch J.str(data["status"]) {
            case "", "1", "2", "new", "pending", "scanned":
                continue
            case "3", "confirmed":
                let target = J.str(data["redirect_url"])
                if !target.isEmpty { try await follow(target) }
                let profile = try await requestJSON("account/info/v2/", fields: [], web: false)
                return try authorization(profile)
            case "4", "cancelled": throw Failure.cancelled
            case "5", "expired": throw Failure.expired
            default: throw Failure.response
            }
        }
        throw Failure.expired
    }

    private func authorization(_ profile: [String: Any]) throws -> Authorization {
        let numeric = J.str(profile["user_id"])
        let uid = J.firstNonEmpty(J.str(profile["user_id_str"]), numeric)
        guard HGAccountCloud.validID(uid), numeric.isEmpty || numeric == uid else { throw Failure.response }
        let values = Dictionary((cookies?.cookies(for: Self.origin) ?? []).map { ($0.name, $0.value) },
                                uniquingKeysWith: { first, _ in first })
        guard ["sessionid", "sessionid_ss"].contains(where: { !(values[$0] ?? "").isEmpty })
        else { throw Failure.response }
        let name = J.firstNonEmpty(J.str(profile["name"]), J.str(profile["screen_name"]), J.str(profile["username"]), "红果用户")
        return Authorization(uid: uid, name: String(name.prefix(80)), cookies: values)
    }

    private func requestJSON(_ route: String, fields: [(String, String)], web: Bool = true) async throws -> [String: Any] {
        let params = [
            ("aid", "513755"), ("passport_jssdk_version", "3.4.10"), ("passport_jssdk_type", "normal"),
            ("account_sdk_source", "web"), ("is_from_ttaccountsdk", "1"), ("language", "zh")
        ] + fields
        let path = (web ? "passport/web/" : "passport/") + route
        guard let url = URL(string: Self.origin.absoluteString + path + "?" + HGPlayerSign.encodeQuery(params))
        else { throw Failure.response }
        let (bytes, response) = try await request(url)
        guard response.statusCode == 200, bytes.count <= 2 * 1024 * 1024,
              let packet = try? J.parse(bytes), let data = packet["data"] as? [String: Any],
              J.str(packet["message"]) == "success",
              [packet["code"], packet["error_code"], data["error_code"]].allSatisfy({
                  $0 == nil || J.str($0) == "0"
              }) else { throw Failure.response }
        return data
    }

    private func request(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard Self.validRedirect(url) else { throw Failure.response }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("https://hongguoduanju.com", forHTTPHeaderField: "Origin")
        request.setValue(Self.origin.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("application/json, text/javascript", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await network.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw Failure.request }
        return (bytes, response)
    }

    private func follow(_ target: String) async throws {
        guard var url = URL(string: target, relativeTo: Self.origin)?.absoluteURL
        else { throw Failure.response }
        for _ in 0..<5 {
            let (_, response) = try await request(url)
            if response.statusCode == 200 { return }
            guard [301, 302, 303, 307, 308].contains(response.statusCode),
                  let location = response.value(forHTTPHeaderField: "Location"),
                  let next = URL(string: location, relativeTo: url)?.absoluteURL
            else { throw Failure.response }
            url = next
        }
        throw Failure.response
    }

    static func validRedirect(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.fragment == nil, url.port == nil || url.port == 443, let host = url.host?.lowercased()
        else { return false }
        return host == "hongguoduanju.com" || host.hasSuffix(".hongguoduanju.com")
    }

    private static func png(_ text: String) -> Data? {
        let image = text.hasPrefix("data:image/png;base64,") ? String(text.dropFirst("data:image/png;base64,".count)) : text
        guard image.utf8.count <= 1_048_576, let data = Data(base64Encoded: image),
              data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (32...2048).contains(width), (32...2048).contains(height) else { return nil }
        return data
    }
}
