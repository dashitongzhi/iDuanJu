import Foundation

/// Dean Edwards `eval(function(p,a,c,k,e,d){…})` unpacker — pure string substitution, never runs remote JS.
/// Port of UAV-Downloader `sites/missav.py::_unpack_js_eval` (Apache-2.0), incl. its guards.
enum JSUnpacker {
    private static let packedPattern =
        "eval\\(function\\(p,a,c,k,e,d\\)\\{.*?\\}\\('(.*?)',\\s*(\\d+),\\s*(\\d+),\\s*'([^']*)'\\s*\\.split\\('\\|'\\)"

    static func unpack(_ script: String) -> String? {
        guard let m = HTML.groups(packedPattern, script),
              let a = Int(m[2]), let c = Int(m[3]) else { return nil }
        return decode(packed: m[1], base: a, count: c, keysRaw: m[4])
    }

    /// Unpacks every `eval(function(p,a,c,k,e,d)...)` call in `script`, including nested layers up to depth 3.
    static func unpackAll(_ script: String) -> [String] {
        var out: [String] = []
        var queue: [(String, Int)] = [(script, 0)]
        var seen = Set<String>()
        while !queue.isEmpty {
            let (current, depth) = queue.removeFirst()
            for m in HTML.all(packedPattern, current) {
                guard let a = Int(m[2]), let c = Int(m[3]),
                      let decoded = decode(packed: m[1], base: a, count: c, keysRaw: m[4]) else { continue }
                if seen.insert(decoded).inserted {
                    out.append(decoded)
                    if depth < 2, decoded.contains("eval(function(p,a,c,k,e,d)") {
                        queue.append((decoded, depth + 1))
                    }
                }
            }
        }
        return out
    }

    private static func decode(packed: String, base a: Int, count c: Int, keysRaw: String) -> String? {
        // base <= 1 would loop forever; absurd counts would allocate unbounded tables.
        guard a > 1, a <= 62, c >= 0, c <= 200_000 else { return nil }
        let keys = keysRaw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        var lookup: [String: String] = [:]
        for i in 0..<c {
            let k = toBase(i, a)
            lookup[k] = (i < keys.count && !keys[i].isEmpty) ? keys[i] : k
        }
        let ns = packed as NSString
        var out = ""
        var last = 0
        for w in HTML.re("\\b(\\w+)\\b").matches(in: packed, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: w.range.location - last))
            let token = ns.substring(with: w.range)
            out += lookup[token] ?? token
            last = w.range.location + w.range.length
        }
        out += ns.substring(from: last)
        return out.replacingOccurrences(of: "\\'", with: "'")
    }

    private static func toBase(_ n: Int, _ base: Int) -> String {
        let digits = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        if n == 0 { return "0" }
        var n = n, s = ""
        while n > 0 { s = String(digits[n % base]) + s; n /= base }
        return s
    }

    /// All packed `<script>` blocks of a page, unpacked.
    static func unpackedScripts(_ html: String) -> [String] {
        HTML.all("<script[^>]*>(.*?)</script>", html).flatMap { m in
            m[1].contains("eval(function(p,a,c,k,e,d)") ? unpackAll(m[1]) : []
        }
    }
}
