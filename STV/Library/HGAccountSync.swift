import Foundation
import Observation
import Security

/// Separate account records from guest records; activation never uploads the guest library.
@MainActor @Observable
final class HGAccountSync {
    static let shared = HGAccountSync()

    private struct Session: Codable {
        var auth: HGAccountQR.Authorization
        var device: HGDevice
    }

    struct FavoriteChange: Codable, Equatable {
        var series: HGSeries
        var enabled: Bool
        var revision = UUID()
    }

    struct State: Codable {
        var favorites: [HGSeries] = []
        var progress: [String: WatchProgress] = [:]
        var pendingFavorites: [String: FavoriteChange] = [:]
        var pendingProgress: [String: WatchProgress] = [:]
        var hiddenHistory: [String: Date] = [:]
        var lastSync: Date?
        var writes = false

        mutating func merge(_ remote: HGAccountCloud.Snapshot) {
            favorites = remote.favorites
            for change in pendingFavorites.values {
                setFavorite(change.series, enabled: change.enabled)
            }
            for (id, entry) in remote.progress {
                if let pending = pendingProgress[id], entry.updatedAt > pending.updatedAt {
                    pendingProgress[id] = nil
                }
                guard hiddenHistory[id].map({ $0 >= entry.updatedAt }) != true else { continue }
                if progress[id].map({ $0.updatedAt >= entry.updatedAt }) != true { progress[id] = entry }
            }
        }

        mutating func setFavorite(_ series: HGSeries, enabled: Bool) {
            if enabled {
                if !favorites.contains(where: { $0.id == series.id }) { favorites.insert(series, at: 0) }
            } else {
                favorites.removeAll { $0.id == series.id }
            }
        }
    }

    private var session: Session?
    private(set) var state: State = State()
    private(set) var challenge: HGAccountQR.Challenge?
    private(set) var signingIn = false
    private(set) var syncing = false
    private(set) var error: String?
    @ObservationIgnored private var login: Task<Void, Never>?
    @ObservationIgnored private var sync: Task<Void, Never>?
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var diskPersistTask: Task<Void, Never>?
    @ObservationIgnored private var cloud: HGAccountCloud?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var needsFollowupWrite = false
    @ObservationIgnored private var diskDirty = false
    @ObservationIgnored private var diskWriteSeq: UInt64 = 0
    private var lastAttempt = Date.distantPast
    private static let keychainService = "com.local.STV.hongguo-account.v1"

    var name: String? { session?.auth.name }
    var active: Bool { session != nil }
    var pending: Int { state.pendingFavorites.count + state.pendingProgress.count }

    private init() {
        if let saved = try? Self.readSession(), let client = try? HGAccountCloud(auth: saved.auth, device: saved.device) {
            session = saved
            cloud = client
            state = Self.readState(saved.auth.uid)
        }
    }

    func startLogin() {
        guard !active, !signingIn else { return }
        signingIn = true
        error = nil
        let attempt = generation
        login = Task {
            defer {
                if self.generation == attempt { self.challenge = nil; self.signingIn = false; self.login = nil }
            }
            do {
                let qr = HGAccountQR()
                let code = try await qr.start()
                try Task.checkCancellation()
                guard self.generation == attempt else { return }
                self.challenge = code
                let auth = try await qr.authorize()
                try Task.checkCancellation()
                guard self.generation == attempt else { return }
                self.challenge = nil
                // A fresh account registration never modifies the existing anonymous player identity.
                let cfg = URLSessionConfiguration.ephemeral
                cfg.httpShouldSetCookies = false
                cfg.httpCookieStorage = nil
                let registration = URLSession(configuration: cfg)
                defer { registration.invalidateAndCancel() }
                let device = try await HGDevice.register(session: registration, persist: false)
                try Task.checkCancellation()
                guard self.generation == attempt else { return }
                let saved = Session(auth: auth, device: device)
                let client = try HGAccountCloud(auth: auth, device: device)
                try Self.saveSession(saved)
                self.state = Self.readState(auth.uid)
                self.session = saved
                self.cloud = client
                self.refresh()
            } catch is CancellationError {
            } catch {
                if self.generation == attempt, !Task.isCancelled { self.error = Self.safeMessage(error) }
            }
        }
    }

    func cancelLogin() {
        guard signingIn, !active else { return }
        generation = UUID()
        login?.cancel()
        login = nil
        challenge = nil
        signingIn = false
    }

    func signOut() {
        let status = SecItemDelete(Self.keychainQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            error = HGAccountCloudError.storage.localizedDescription
            return
        }
        generation = UUID()
        login?.cancel(); login = nil
        sync?.cancel(); sync = nil
        scheduled?.cancel(); scheduled = nil
        diskPersistTask?.cancel(); diskPersistTask = nil
        needsFollowupWrite = false
        diskDirty = false
        session = nil
        cloud = nil
        state = State()
        challenge = nil
        signingIn = false
        syncing = false
        lastAttempt = .distantPast
        error = nil
    }

    func setWrites(_ enabled: Bool) {
        guard active, !syncing, !enabled || state.lastSync != nil else { return }
        var next = state
        next.writes = enabled
        persist(next)
        if enabled { refresh() }
    }

    func favorite(_ series: HGSeries, enabled: Bool) {
        guard active else { return }
        var next = state
        next.setFavorite(series, enabled: enabled)
        next.pendingFavorites[series.id] = FavoriteChange(series: series, enabled: enabled)
        persist(next)
        scheduleWrite()
    }

    func record(_ progress: WatchProgress) {
        guard active, progress.episodeID != nil else { return }
        var next = state
        next.progress[progress.id] = progress
        next.pendingProgress[progress.id] = progress
        next.hiddenHistory[progress.id] = nil
        state = next
        diskDirty = true
        diskWriteSeq &+= 1
        persistSoon()
        scheduleWrite()
    }

    func removeHistory(_ ids: [String]) {
        var next = state
        for id in ids {
            next.progress[id] = nil
            next.pendingProgress[id] = nil
            next.hiddenHistory[id] = Date()
        }
        persist(next)
    }

    private func scheduleWrite() {
        guard state.writes else { return }
        if syncing {
            needsFollowupWrite = true
            return
        }
        guard scheduled == nil else { return }
        scheduled = Task {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            scheduled = nil
            flushWrites()
        }
    }

    func flush() {
        guard active else { return }
        diskPersistTask?.cancel()
        diskPersistTask = nil
        if diskDirty {
            persist(state)
        }
        if state.writes && pending > 0 {
            flushWrites()
        }
    }

    func flushWrites() {
        guard let cloud, active, state.writes, pending > 0 else { return }
        if syncing {
            needsFollowupWrite = true
            return
        }
        scheduled?.cancel()
        scheduled = nil
        syncing = true
        error = nil
        let attempt = generation
        sync = Task {
            defer {
                if self.generation == attempt {
                    self.syncing = false
                    self.sync = nil
                    if self.needsFollowupWrite && self.state.writes && self.pending > 0 {
                        self.needsFollowupWrite = false
                        self.flushWrites()
                    }
                }
            }
            do {
                try await self.uploadPending(cloud: cloud, attempt: attempt)
            } catch is CancellationError {
            } catch {
                if self.generation == attempt, !Task.isCancelled { self.error = Self.safeMessage(error) }
            }
        }
    }

    func refreshIfDue() {
        if Date().timeIntervalSince(lastAttempt) >= 30 { refresh() }
    }

    func refresh() {
        guard let cloud, let uid = session?.auth.uid, !syncing else { return }
        scheduled?.cancel()
        scheduled = nil
        syncing = true
        lastAttempt = Date()
        error = nil
        let attempt = generation
        sync = Task {
            defer {
                if self.generation == attempt {
                    self.syncing = false
                    self.sync = nil
                    if self.needsFollowupWrite && self.state.writes && self.pending > 0 {
                        self.needsFollowupWrite = false
                        self.flushWrites()
                    }
                }
            }
            do {
                let records = self.state.favorites + self.state.progress.values.map(\.series)
                let known = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { _, newer in newer })
                let remote = try await cloud.read(uid: uid, known: known)
                try Task.checkCancellation()
                guard self.generation == attempt else { return }
                var next = self.state
                next.merge(remote)
                next.lastSync = Date()
                self.persist(next)
                if self.state.writes {
                    try await self.uploadPending(cloud: cloud, attempt: attempt)
                }
            } catch is CancellationError {
            } catch {
                if self.generation == attempt, !Task.isCancelled { self.error = Self.safeMessage(error) }
            }
        }
    }

    private func uploadPending(cloud: HGAccountCloud, attempt: UUID) async throws {
        // Recheck pending versions after every await so an old confirmation cannot erase a newer change.
        for (id, edit) in self.state.pendingFavorites.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            guard self.generation == attempt, self.state.pendingFavorites[id] == edit else { continue }
            do {
                try await cloud.writeFavorite(edit.series, enabled: edit.enabled)
            } catch HGAccountCloudError.invalidResponse {
                // Drop malformed/un-uploadable item instead of blocking future syncs.
            }
            guard self.generation == attempt else { return }
            if self.state.pendingFavorites[id] == edit {
                var update = self.state
                update.pendingFavorites[id] = nil
                self.persist(update)
            }
        }
        for (id, progress) in self.state.pendingProgress.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            guard self.generation == attempt, self.state.pendingProgress[id] == progress else { continue }
            do {
                try await cloud.writeProgress(progress)
            } catch HGAccountCloudError.invalidResponse {
                // Drop malformed/un-uploadable item (e.g. non-numeric episode ID) instead of poisoning the queue.
            }
            guard self.generation == attempt else { return }
            if self.state.pendingProgress[id] == progress {
                var update = self.state
                update.pendingProgress[id] = nil
                self.persist(update)
            }
        }
    }

    private func persistSoon() {
        guard diskPersistTask == nil, let uid = session?.auth.uid else { return }
        let attempt = generation
        let seq = diskWriteSeq
        diskPersistTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, self.generation == attempt else { return }
            self.diskPersistTask = nil
            let snapshot = self.state
            let encoded = await Task.detached(priority: .utility) { try? JSONEncoder().encode(snapshot) }.value
            guard self.generation == attempt, let encoded else { return }
            UserDefaults.standard.set(encoded, forKey: Self.libraryKey(uid))
            if self.diskWriteSeq == seq { self.diskDirty = false }
        }
    }

    private func persist(_ next: State) {
        diskPersistTask?.cancel()
        diskPersistTask = nil
        diskWriteSeq &+= 1
        guard let uid = session?.auth.uid, let bytes = try? JSONEncoder().encode(next) else {
            error = HGAccountCloudError.storage.localizedDescription
            return
        }
        UserDefaults.standard.set(bytes, forKey: Self.libraryKey(uid))
        state = next
        diskDirty = false
    }

    private static func libraryKey(_ uid: String) -> String { "stv.hg.account.library." + uid }

    private static func readState(_ uid: String) -> State {
        UserDefaults.standard.data(forKey: libraryKey(uid))
            .flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    private static var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
         kSecAttrAccount as String: "active"]
    }

    private static func readSession() throws -> Session {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let bytes = result as? Data else {
            throw HGAccountCloudError.storage
        }
        return try JSONDecoder().decode(Session.self, from: bytes)
    }

    private static func saveSession(_ value: Session) throws {
        let bytes = try JSONEncoder().encode(value)
        let update = [kSecValueData as String: bytes]
        var result = SecItemUpdate(keychainQuery as CFDictionary, update as CFDictionary)
        if result == errSecItemNotFound {
            var query = keychainQuery
            query[kSecValueData as String] = bytes
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            result = SecItemAdd(query as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw HGAccountCloudError.storage }
    }

    private static func safeMessage(_ error: Error) -> String {
        if let cloud = error as? HGAccountCloudError { return cloud.localizedDescription }
        if let qr = error as? LocalizedError, !(error is URLError), let message = qr.errorDescription {
            return message
        }
        return "连接红果失败，本机记录已保留，请稍后重试"
    }
}
