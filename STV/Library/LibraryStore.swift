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
            if let idx = episodes.firstIndex(where: { $0.vid == episodeID }) { return idx }
            if !episodes.isEmpty, episodes.allSatisfy({ HongguoClient.looksWebVID($0.vid) }) {
                return episodes.indices.contains(episodeIndex) ? episodeIndex : nil
            }
            return nil
        }
        // Records created before episode IDs were stored still support index-based resume.
        return episodes.indices.contains(episodeIndex) ? episodeIndex : nil
    }
    var fraction: Double { duration > 0 ? min(1, seconds / duration) : 0 }
    /// "看到第3集" for dramas, "看到 41:12" for single long videos.
    var resumeLabel: String { series.source.isLongVideo ? "看到 " + Fmt.clock(Int(seconds)) : "看到第\(episodeNumber)集" }
}

/// Local-only watch history + favorites, persisted as JSON in UserDefaults.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    /// Watch records as of the last structural change (new title, other episode, player closed). Samples taken while
    /// something plays stay in `live`: publishing them every few seconds redrew every page that shows history or
    /// favorites, and re-encoded the whole history on the main thread.
    @Published private var localProgress: [String: WatchProgress] = [:]
    private var live: [String: WatchProgress] = [:]
    private var persistTask: Task<Void, Never>?
    /// Bumped by every direct write, so a background encode that started earlier never overwrites it.
    private var writes = 0
    /// Every favorite incl. hidden sources; UI reads `favorites`, which hides locked/disabled sites.
    @Published private var localFavorites: [HGSeries] = []
    var favorites: [HGSeries] { allFavorites.filter { SourceGate.shared.isVisible($0) } }
    @Published private(set) var searchHistory: [String] = []

    private let d = UserDefaults.standard
    private init() {
        let loadedProgress: [String: WatchProgress] = load("stv.progress") ?? [:]
        var progressChanged = false
        var normalizedProgress: [String: WatchProgress] = [:]
        for (_, var entry) in loadedProgress {
            let c = entry.series.source.canonical
            if c != entry.series.source {
                entry.series.source = c
                progressChanged = true
            }
            if let existing = normalizedProgress[entry.id] {
                if entry.updatedAt > existing.updatedAt {
                    normalizedProgress[entry.id] = entry
                }
                progressChanged = true
            } else {
                normalizedProgress[entry.id] = entry
            }
        }
        localProgress = normalizedProgress
        if progressChanged { save(localProgress, "stv.progress") }

        let loadedFavorites: [HGSeries] = load("stv.favorites") ?? []
        var favoritesChanged = false
        var seenFavorites = Set<String>()
        var normalizedFavorites: [HGSeries] = []
        for var item in loadedFavorites {
            let c = item.source.canonical
            if c != item.source {
                item.source = c
                favoritesChanged = true
            }
            if seenFavorites.insert(item.id).inserted {
                normalizedFavorites.append(item)
            } else {
                favoritesChanged = true
            }
        }
        localFavorites = normalizedFavorites
        if favoritesChanged { save(localFavorites, "stv.favorites") }

        searchHistory = load("stv.searchHistory") ?? []
    }

    /// Guest history merged with the signed-in Hongguo account library. The account owns every
    /// Hongguo record; other sources always stay on this device.
    var progress: [String: WatchProgress] {
        let local = localProgress.merging(live) { $1 }
        let account = HGAccountSync.shared
        guard account.active else { return local }
        return local.filter { $0.value.series.source != .hongguo || account.state.progress[$0.key] == nil }
            .merging(account.state.progress, uniquingKeysWith: { _, cloud in cloud })
    }

    /// Guest favorites merged with the signed-in Hongguo account library.
    var allFavorites: [HGSeries] {
        let account = HGAccountSync.shared
        guard account.active else { return localFavorites }
        return account.state.favorites + localFavorites.filter { $0.source != .hongguo }
    }

    var continueWatching: [WatchProgress] {
        progress.values.filter { SourceGate.shared.isVisible($0.series) }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func progress(for s: HGSeries) -> WatchProgress? {
        var s = s
        s.source = s.source.canonical
        return live[s.id] ?? progress[s.id]
    }

    func record(_ s: HGSeries, index: Int, ep: Int, episodeID: String? = nil, seconds: Double, duration: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        var s = s
        s.source = s.source.canonical
        let old = progress(for: s)
        let entry = WatchProgress(series: s, episodeIndex: index, episodeNumber: ep, episodeID: episodeID,
                                  seconds: seconds, duration: duration.isFinite ? duration : 0, updatedAt: Date())
        if s.source == .hongguo, HGAccountSync.shared.active, entry.episodeID != nil {
            HGAccountSync.shared.record(entry)
            return
        }
        live[s.id] = entry
        if old == nil || old?.episodeIndex != index { publish() }
        persistSoon()
    }

    /// The player closed or the app went to the background: make the latest samples visible and durable.
    func flush() {
        if HGAccountSync.shared.active { HGAccountSync.shared.flush() }
        guard !live.isEmpty || persistTask != nil else { return }
        publish()
        saveProgress()
    }

    private func saveProgress() {
        writes += 1
        persistTask?.cancel(); persistTask = nil
        save(localProgress, "stv.progress")
    }

    private func publish() {
        guard !live.isEmpty else { return }
        localProgress.merge(live) { $1 }
        live.removeAll()
    }

    private func persistSoon() {
        guard persistTask == nil else { return }
        persistTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.persistTask = nil
            let snapshot = self.localProgress.merging(self.live) { $1 }
            let stamp = self.writes
            let data = await Task.detached(priority: .utility) { try? JSONEncoder().encode(snapshot) }.value
            if let data, stamp == self.writes { self.d.set(data, forKey: "stv.progress") }
        }
    }

    /// Records from another store (TVBox v1 history): never replaces what is already known.
    func merge(_ list: [WatchProgress]) {
        let normalized = list.map { item -> WatchProgress in
            var copy = item
            copy.series.source = copy.series.source.canonical
            return copy
        }
        let new = normalized.filter { progress(for: $0.series) == nil }
        guard !new.isEmpty else { return }
        publish()
        for p in new { localProgress[p.id] = p }
        saveProgress()
    }

    func removeProgress(_ s: HGSeries) {
        var s = s
        s.source = s.source.canonical
        if s.source == .hongguo, HGAccountSync.shared.active {
            HGAccountSync.shared.removeHistory([s.id])
        }
        live[s.id] = nil; localProgress[s.id] = nil; saveProgress()
    }
    /// Clears the visible history (hidden / locked sources keep theirs, like continueWatching).
    func clearHistory() {
        publish()
        let visible = continueWatching
        let account = HGAccountSync.shared
        if account.active {
            account.removeHistory(visible.filter { $0.series.source == .hongguo }.map(\.id))
        }
        for p in visible { localProgress[p.series.id] = nil }
        saveProgress()
    }

    func isFavorite(_ s: HGSeries) -> Bool {
        var s = s
        s.source = s.source.canonical
        return allFavorites.contains { $0.id == s.id }
    }

    func toggleFavorite(_ s: HGSeries) {
        var s = s
        s.source = s.source.canonical
        if s.source == .hongguo, HGAccountSync.shared.active {
            HGAccountSync.shared.favorite(s, enabled: !isFavorite(s))
            return
        }
        if isFavorite(s) { localFavorites.removeAll { $0.id == s.id } } else { localFavorites.insert(s, at: 0) }
        save(localFavorites, "stv.favorites")
    }

    func addSearch(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        searchHistory.removeAll { $0 == t }; searchHistory.insert(t, at: 0)
        searchHistory = Array(searchHistory.prefix(10)); save(searchHistory, "stv.searchHistory")
    }
    func removeSearch(_ q: String) { searchHistory.removeAll { $0 == q }; save(searchHistory, "stv.searchHistory") }
    func clearSearch() { searchHistory = []; save(searchHistory, "stv.searchHistory") }

    func reloadFromDefaults() {
        writes += 1
        persistTask?.cancel()
        persistTask = nil
        live.removeAll()
        localProgress = load("stv.progress") ?? [:]
        localFavorites = load("stv.favorites") ?? []
        searchHistory = load("stv.searchHistory") ?? []
    }

    private func load<T: Decodable>(_ k: String) -> T? { d.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func save<T: Encodable>(_ v: T, _ k: String) { if let data = try? JSONEncoder().encode(v) { d.set(data, forKey: k) } }
}
