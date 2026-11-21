import Foundation
import Combine

struct WatchProgress: Codable, Hashable, Identifiable {
    var series: HGSeries
    var episodeIndex: Int
    var episodeNumber: Int
    /// Hongguo cloud records identify episodes by video ID, not catalog row order.
    var episodeID: String? = nil
    var seconds: Double
    var duration: Double
    var updatedAt: Date
    var id: String { series.id }
    func resumeIndex(in episodes: [HGEpisode]) -> Int? {
        if let episodeID, !episodeID.isEmpty {
            return episodes.firstIndex { $0.vid == episodeID }
        }
        // Records created before episode IDs were stored still support index-based resume.
        return episodes.indices.contains(episodeIndex) ? episodeIndex : nil
    }

    var fraction: Double { duration > 0 ? min(1, seconds / duration) : 0 }
    /// "看到第3集" for dramas, "看到 41:12" for single long videos.
    var resumeLabel: String { series.source.isLongVideo ? "看到 " + Fmt.clock(Int(seconds)) : "看到第\(episodeNumber)集" }
}

/// Guest watch history and favorites, with an isolated Hongguo account library when signed in.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private var localProgress: [String: WatchProgress] = [:]
    var progress: [String: WatchProgress] {
        let account = HGAccountSync.shared
        guard account.active else { return localProgress }
        return localProgress.filter { $0.value.series.source != .hongguo }
            .merging(account.state.progress, uniquingKeysWith: { _, cloud in cloud })
    }
    /// Every favorite incl. hidden sources; UI reads `favorites`, which hides locked/disabled sites.
    @Published private var localFavorites: [HGSeries] = []
    var allFavorites: [HGSeries] {
        let account = HGAccountSync.shared
        guard account.active else { return localFavorites }
        return account.state.favorites + localFavorites.filter { $0.source != .hongguo }
    }
    var favorites: [HGSeries] { allFavorites.filter { SourceGate.shared.isVisible($0) } }
    @Published private(set) var searchHistory: [String] = []

    private let d = UserDefaults.standard
    private init() {
        localProgress = load("stv.progress") ?? [:]
        localFavorites = load("stv.favorites") ?? []
        searchHistory = load("stv.searchHistory") ?? []
    }

    var continueWatching: [WatchProgress] {
        progress.values.filter { SourceGate.shared.isVisible($0.series) }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func progress(for s: HGSeries) -> WatchProgress? { progress[s.id] }

    func record(_ s: HGSeries, index: Int, ep: Int, episodeID: String? = nil, seconds: Double, duration: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let entry = WatchProgress(series: s, episodeIndex: index, episodeNumber: ep, episodeID: episodeID,
                                  seconds: seconds, duration: duration.isFinite ? duration : 0, updatedAt: Date())
        if s.source == .hongguo, HGAccountSync.shared.active {
            HGAccountSync.shared.record(entry)
        } else {
            localProgress[s.id] = entry
            save(localProgress, "stv.progress")
        }
    }

    func removeProgress(_ s: HGSeries) {
        if s.source == .hongguo, HGAccountSync.shared.active {
            HGAccountSync.shared.removeHistory([s.id])
        } else {
            localProgress[s.id] = nil
            save(localProgress, "stv.progress")
        }
    }

    /// Clears the visible history from this device only.
    func clearHistory() {
        let visible = continueWatching
        let account = HGAccountSync.shared
        if account.active {
            account.removeHistory(visible.filter { $0.series.source == .hongguo }.map(\.id))
        }
        for p in visible where !account.active || p.series.source != .hongguo { localProgress[p.id] = nil }
        save(localProgress, "stv.progress")
    }

    func isFavorite(_ s: HGSeries) -> Bool { allFavorites.contains { $0.id == s.id } }

    func toggleFavorite(_ s: HGSeries) {
        if s.source == .hongguo, HGAccountSync.shared.active {
            HGAccountSync.shared.favorite(s, enabled: !isFavorite(s))
        } else {
            if isFavorite(s) { localFavorites.removeAll { $0.id == s.id } } else { localFavorites.insert(s, at: 0) }
            save(localFavorites, "stv.favorites")
        }
    }

    func addSearch(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        searchHistory.removeAll { $0 == t }; searchHistory.insert(t, at: 0)
        searchHistory = Array(searchHistory.prefix(10)); save(searchHistory, "stv.searchHistory")
    }
    func removeSearch(_ q: String) { searchHistory.removeAll { $0 == q }; save(searchHistory, "stv.searchHistory") }
    func clearSearch() { searchHistory = []; save(searchHistory, "stv.searchHistory") }

    private func load<T: Decodable>(_ k: String) -> T? { d.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func save<T: Encodable>(_ v: T, _ k: String) { if let data = try? JSONEncoder().encode(v) { d.set(data, forKey: k) } }
}
