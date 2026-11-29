import XCTest
@testable import STV

@MainActor
final class HGAccountSyncTests: XCTestCase {
    private let drama = HGSeries(seriesId: "9007199254740993", title: "测试剧", cover: "")

    private func watch(_ stamp: TimeInterval, episode: Int) -> WatchProgress {
        WatchProgress(series: drama, episodeIndex: episode - 1, episodeNumber: episode,
                      episodeID: "9007199254740994", seconds: 42, duration: 90,
                      updatedAt: Date(timeIntervalSince1970: stamp))
    }

    func testNewerCloudProgressWinsWithoutUndoingPendingUnfavorite() {
        var state = HGAccountSync.State()
        let old = watch(100, episode: 4), cloud = watch(200, episode: 2)
        state.progress[drama.id] = old
        state.pendingProgress[drama.id] = old
        state.pendingFavorites[drama.id] = .init(series: drama, enabled: false)

        state.merge(.init(favorites: [drama], progress: [drama.id: cloud]))

        XCTAssertEqual(state.progress[drama.id], cloud)
        XCTAssertNil(state.pendingProgress[drama.id])
        XCTAssertTrue(state.favorites.isEmpty)
        XCTAssertEqual(state.pendingFavorites[drama.id]?.enabled, false)
    }

    func testOlderCloudHistoryDoesNotUndoLocalDeletionOrNewerProgress() {
        var state = HGAccountSync.State()
        let old = watch(100, episode: 1), recent = watch(200, episode: 2)
        state.hiddenHistory[drama.id] = recent.updatedAt
        state.merge(.init(favorites: [], progress: [drama.id: old]))
        XCTAssertNil(state.progress[drama.id])

        state.hiddenHistory[drama.id] = nil
        state.progress[drama.id] = recent
        state.pendingProgress[drama.id] = recent
        state.merge(.init(favorites: [], progress: [drama.id: old]))
        XCTAssertEqual(state.progress[drama.id], recent)
        XCTAssertEqual(state.pendingProgress[drama.id], recent)
    }

    func testQRRedirectStaysOnTheOfficialHTTPSDomain() throws {
        XCTAssertTrue(HGAccountQR.validRedirect(try XCTUnwrap(URL(string: "https://hongguoduanju.com/"))))
        for raw in ["http://hongguoduanju.com/", "https://hongguoduanju.com.evil.invalid/",
                    "https://user@hongguoduanju.com/", "https://hongguoduanju.com:8443/"] {
            XCTAssertFalse(HGAccountQR.validRedirect(try XCTUnwrap(URL(string: raw))))
        }
    }

    func testHistoryKeepsExactIdentifiersAndConvertsMilliseconds() throws {
        let payload = Data("""
        {"book_id":9007199254740993,"vid":9007199254740994,"vid_index":3,
         "read_timestamp_ms":1795161600000,"current_play_position":80250,"duration":95000}
        """.utf8)
        let progress = try XCTUnwrap(HGAccountCloud.parseHistory(try J.parse(payload)))
        XCTAssertEqual(progress.series.seriesId, "9007199254740993")
        XCTAssertEqual(progress.episodeID, "9007199254740994")
        XCTAssertEqual(progress.episodeNumber, 3)
        XCTAssertEqual(progress.seconds, 80.25)
        XCTAssertEqual(progress.updatedAt.timeIntervalSince1970, 1_795_161_600)
    }

    func testCloudValidIDAndNewerPendingMerge() {
        XCTAssertTrue(HGAccountCloud.validID("7704261333029489688"))
        XCTAssertFalse(HGAccountCloud.validID("v1_abc123"))
        XCTAssertFalse(HGAccountCloud.validID(""))

        var state = HGAccountSync.State()
        let newerLocal = watch(300, episode: 5)
        let olderCloud = watch(200, episode: 3)
        state.progress[drama.id] = newerLocal
        state.pendingProgress[drama.id] = newerLocal
        state.merge(.init(favorites: [], progress: [drama.id: olderCloud]))
        XCTAssertEqual(state.progress[drama.id], newerLocal)
        XCTAssertEqual(state.pendingProgress[drama.id], newerLocal)
    }
}
