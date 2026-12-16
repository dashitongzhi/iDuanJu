import XCTest
import AVFoundation
import AVKit
import MediaPlayer
@testable import STV

@MainActor final class PlayerTransportTests: XCTestCase {
    func testEpisodeSwitchOverlayNeverFlashesAutoAdvanceToastOrChrome() {
        XCTAssertFalse(
            EpisodeSwitchOverlayPolicy.shouldShowEpisodeToast(
                isIOS18OrNewer: true,
                isLive: false,
                isChannelList: false,
                isAutoAdvance: true,
                hideEpisodeToast: false
            ),
            "iOS 18+ auto-advance must not flash center episode toast"
        )
        XCTAssertFalse(
            EpisodeSwitchOverlayPolicy.shouldShowEpisodeToast(
                isIOS18OrNewer: false,
                isLive: false,
                isChannelList: false,
                isAutoAdvance: true,
                hideEpisodeToast: false
            ),
            "iOS < 18 auto-advance must not flash center episode toast"
        )
        XCTAssertTrue(
            EpisodeSwitchOverlayPolicy.shouldShowEpisodeToast(
                isIOS18OrNewer: false,
                isLive: false,
                isChannelList: false,
                isAutoAdvance: false,
                hideEpisodeToast: false
            )
        )
        XCTAssertFalse(
            EpisodeSwitchOverlayPolicy.shouldShowEpisodeToast(
                isIOS18OrNewer: true,
                isLive: true,
                isChannelList: true,
                isAutoAdvance: false,
                hideEpisodeToast: true
            )
        )
        XCTAssertFalse(EpisodeSwitchOverlayPolicy.revealChromeOnEpisodeToast)
    }

    func testLayoutMetricsIgnoresKeyboardHeightCollapse() {
        // Standard iPhone portrait viewport (393 x 759) collapses to 393 x 457 when the software keyboard appears.
        let fullPhone = CGSize(width: 393, height: 759)
        let withKeyboard = CGSize(width: 393, height: 457)
        let resolved = LayoutMetrics.resolveViewportSize(stable: fullPhone, fallback: withKeyboard)
        XCTAssertEqual(resolved.width, 393, accuracy: 0.5)
        XCTAssertEqual(resolved.height, 759, accuracy: 0.5)
        let metrics = LayoutMetrics(width: resolved.width, height: resolved.height)
        XCTAssertGreaterThanOrEqual(metrics.height, 740, "keyboard collapse must not trigger < 740 short-viewport sizing")
        XCTAssertFalse(metrics.isLandscape)

        // Genuine rotation changes width, so fallback takes effect immediately without 1-frame lag.
        let rotated = CGSize(width: 759, height: 393)
        let afterRotate = LayoutMetrics.resolveViewportSize(stable: fullPhone, fallback: rotated)
        XCTAssertEqual(afterRotate.width, 759, accuracy: 0.5)
        XCTAssertEqual(afterRotate.height, 393, accuracy: 0.5)

        // Unseeded stable size (first layout pass) falls back cleanly to live geometry.
        let initial = LayoutMetrics.resolveViewportSize(stable: .zero, fallback: fullPhone)
        XCTAssertEqual(initial, fullPhone)

        // Genuinely short display (e.g. iPhone SE / folded Duo outer display) still reports < 740.
        let foldedDuo = CGSize(width: 466, height: 678)
        let foldedResolved = LayoutMetrics.resolveViewportSize(stable: foldedDuo, fallback: CGSize(width: 466, height: 380))
        XCTAssertEqual(foldedResolved.height, 678, accuracy: 0.5)
        XCTAssertLessThan(foldedResolved.height, 740)
    }

    private var oldAutoNext: Any?
    override func setUp() async throws {
        await MainActor.run { oldAutoNext = UserDefaults.standard.object(forKey:"stv.player.autoNext") }
    }
    override func tearDown() async throws {
        await MainActor.run { UserDefaults.standard.set(oldAutoNext,forKey:"stv.player.autoNext") }
    }
    private func coordinator(_ engine: TestPlayerEngine) -> PlaybackCoordinator {
        let id = "transport-" + UUID().uuidString
        let series = HGSeries(source: .telegram, seriesId: id, title: "transport", cover: "")
        let co = PlaybackCoordinator(series: series, engine: engine, resolve: { _ in .file(URL(fileURLWithPath: "/fixture.mp4")) })
        co.detail = HGSeriesDetail(source: .telegram, seriesId: id, title: "transport", author: nil, actors: [], onlineTime: 0, totalEps: 3,
            episodes: (1...3).map { HGEpisode(ep: $0, vid: "ep\($0)", duration: 60, title: "episode") })
        co.autoNext = true
        co.start()
        return co
    }

    private func ready(_ co: PlaybackCoordinator, _ index: Int) async throws {
        for _ in 0..<200 {
            if co.readyIndex == index { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("episode \(index) never became ready")
    }

    func testAVPlayerTeardownAfterLocalPlayback() async throws {
        guard let media = Bundle(for: PlayerTransportTests.self).url(
            forResource: "player_landscape", withExtension: "mp4", subdirectory: "Fixtures"
        ) else { throw XCTSkip("Local player fixture is not in the test bundle") }
        let id = "avplayer-teardown-" + UUID().uuidString
        let series = HGSeries(source: .telegram, seriesId: id, title: "AVPlayer teardown", cover: "")
        let co = PlaybackCoordinator(series: series, resolve: { _ in .file(media) })
        defer { co.teardown() }
        co.detail = HGSeriesDetail(source: .telegram, seriesId: id, title: "AVPlayer teardown", author: nil, actors: [], onlineTime: 0, totalEps: 1,
            episodes: [HGEpisode(ep: 1, vid: "local", duration: 60, title: "fixture")])
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        co.start()
        co.select(0)
        try await ready(co, 0)
        XCTAssertNotNil(co.av.player.currentItem)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String, "AVPlayer teardown")
        try await Task.sleep(for: .milliseconds(250))

        co.teardown()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(co.av.player.currentItem, "leaving the player must release the current AVPlayerItem")
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo, "leaving the player must clear Now Playing metadata")
    }

    func testTeardownIsIdempotentButAllowsANewPlaybackLifecycle() async throws {
        let e = TestPlayerEngine(); let co = coordinator(e)
        defer { co.teardown() }
        co.select(0); try await ready(co, 0)
        co.teardown()
        co.teardown()
        XCTAssertEqual(e.stopCount, 1, "exit and onDisappear must not stop the same engine twice")

        co.start()
        co.teardown()
        XCTAssertEqual(e.stopCount, 2, "a later mounted lifecycle must still clean up")
    }

    func testInternalPauseDuringEpisodeReplacementDoesNotCancelAutoplay() async throws {
        let e = TestPlayerEngine(); let co = coordinator(e)
        defer { co.teardown() }
        co.select(0); try await ready(co,0)
        XCTAssertFalse(e.isPaused)
        // The old item must pause while a new item is opened. Even a queued transport
        // callback in that interval must not overwrite the requested next-episode play.
        e.notifyInternalPause = true
        e.onEnded?()
        try await ready(co,1)
        XCTAssertEqual(co.current,1)
        XCTAssertFalse(e.isPaused)
        XCTAssertFalse(co.paused)
    }

    func testPiPPauseAndPlayRequestsRemainConsistentWhenReturningToApp() async throws {
        let e = TestPlayerEngine(); let co = coordinator(e)
        defer { co.teardown() }
        co.select(0); try await ready(co,0)
        co.didEnterBackground()
        e.onPlaybackRequested?(false)
        XCTAssertTrue(co.paused); XCTAssertTrue(e.isPaused)
        co.didBecomeActive()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(e.isPaused,"foreground must respect the PiP pause button")
        e.onPlaybackRequested?(true)
        XCTAssertFalse(co.paused); XCTAssertFalse(e.isPaused)
    }

    func testOldPiPStopDoesNotTearDownTheReplacementEpisode() async throws {
        let e = TestPlayerEngine(); e.exposePiP = true
        let co = coordinator(e); defer { co.teardown() }
        co.select(0); try await ready(co,0)
        guard let old = e.lastPiP else { throw XCTSkip("PiP controller unavailable in this simulator") }
        co.pictureInPictureControllerWillStartPictureInPicture(old)
        co.didEnterBackground()
        e.replacePiPOnLoad = true
        e.onEnded?(); try await ready(co,1)
        co.pictureInPictureControllerDidStopPictureInPicture(old)
        XCTAssertTrue(e.pictureIsActive,"stopping the old window must not release the replacement renderer")
        XCTAssertFalse(co.paused); XCTAssertFalse(e.isPaused)
        co.didBecomeActive()
        XCTAssertFalse(e.pictureIsActive,"foreground inline playback no longer needs the handover flag")
    }

    func testRestoringPiPKeepsPlaybackRunningAcrossForegroundCallbacks() async throws {
        let e = TestPlayerEngine()
        let co = coordinator(e); defer { co.teardown() }
        co.select(0); try await ready(co, 0)

        // Path 1: User taps the PiP window's restore button (restoreUserInterface -> didBecomeActive -> didStop)
        co.handlePiPWillStart()
        co.didEnterBackground()
        XCTAssertTrue(co.handlePiPRestoreUI())
        // Simulate AVKit pausing the player transiently and didBecomeActive arriving before didStop.
        e.isPaused = true
        co.didBecomeActive()
        co.handlePiPDidStop()
        XCTAssertFalse(co.paused, "restoring from PiP must not pause playback")
        XCTAssertFalse(e.isPaused, "engine must resume when returning from PiP")
        // Even a stray late AVKit rate=0 callback right after didStop must not pause playback.
        e.isPaused = true
        e.onPlaybackRequested?(false)
        XCTAssertFalse(co.paused, "late AVKit pause right after PiP restore must be ignored")
        XCTAssertFalse(e.isPaused)

        // Path 2: User returns to app via icon / app switcher (willEnterForeground -> didBecomeActive -> didStop)
        co.handlePiPWillStart()
        co.didEnterBackground()
        co.willEnterForeground()
        co.didBecomeActive()
        e.isPaused = true
        co.handlePiPDidStop()
        XCTAssertFalse(co.paused, "foregrounding app from active PiP must keep playback running")
        XCTAssertFalse(e.isPaused)

        // Path 3: User paused inside PiP, then restores to app -> must stay paused.
        co.handlePiPWillStart()
        co.didEnterBackground()
        e.onPlaybackRequested?(false)
        XCTAssertTrue(co.paused)
        XCTAssertTrue(co.handlePiPRestoreUI())
        co.didBecomeActive()
        co.handlePiPDidStop()
        XCTAssertTrue(co.paused, "restoring a PiP window that the user paused must stay paused")
        XCTAssertTrue(e.isPaused)

        // Path 4: didEnterBackground arrives 1 tick before automatic PiP WillStart -> recovers playback.
        co.togglePause()
        XCTAssertFalse(co.paused)
        co.didEnterBackground()
        co.handlePiPWillStart()
        XCTAssertFalse(co.paused, "automatic PiP starting right after backgrounding must resume playback")
        XCTAssertFalse(e.isPaused)

        // Path 5: User taps X close button on PiP while backgrounded (no restoreUserInterface / willEnterForeground)
        co.handlePiPDidStop()
        XCTAssertTrue(co.paused, "closing PiP with X button must pause playback")
        XCTAssertTrue(e.isPaused)
    }

    func testInterruptedIconShowsPausedAndOneExplicitPlayRecovers() async throws {
        let e = TestPlayerEngine(); let co = coordinator(e)
        defer { co.teardown() }
        co.select(0); try await ready(co,0)
        e.isPaused = true
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        XCTAssertTrue(co.paused)
        co.didEnterBackground(); co.didBecomeActive()
        XCTAssertTrue(co.paused,"an unended interruption must not display playing")
        co.togglePause()
        XCTAssertFalse(co.paused); XCTAssertFalse(e.isPaused)
    }

    func testPauseDuringLoadWinsOverAutoplay() async throws {
        let e = TestPlayerEngine(); e.loadDelay = .milliseconds(100)
        let co = coordinator(e); defer { co.teardown() }
        co.select(0); co.togglePause()
        try await ready(co,0)
        XCTAssertTrue(co.paused); XCTAssertTrue(e.isPaused)
    }

    func testExplicitPlayDuringInterruptedLoadIsAppliedWhenReady() async throws {
        let e = TestPlayerEngine(); e.loadDelay = .milliseconds(100)
        let co = coordinator(e); defer { co.teardown() }
        co.select(0)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        XCTAssertTrue(co.paused)
        co.togglePause()
        try await ready(co,0)
        XCTAssertFalse(e.isPaused); XCTAssertFalse(co.paused)
    }

    func testForegroundRecoveryDoesNotUndoNewPause() async throws {
        let e = TestPlayerEngine(); let co = coordinator(e)
        defer { co.teardown() }
        co.select(0); try await ready(co,0)
        co.didEnterBackground(); e.isPaused = true; co.didBecomeActive()
        XCTAssertFalse(e.isPaused)
        co.togglePause()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(e.isPaused); XCTAssertTrue(co.paused)
    }

    func testLateEndNotificationDoesNotOverrideExplicitPause() async throws {
        let e = TestPlayerEngine(); let co = coordinator(e)
        defer { co.teardown() }
        co.select(0); try await ready(co,0)
        co.togglePause(); e.onEnded?()
        XCTAssertEqual(co.current,0)
        XCTAssertTrue(co.paused)
    }

    func testFailedPlaybackShowsPlayAndTheButtonRetries() async throws {
        let e = TestPlayerEngine(); e.failLoad = true
        let co = coordinator(e); defer { co.teardown() }
        co.select(0)
        for _ in 0..<200 where co.errors[0] == nil { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertNotNil(co.errors[0]); XCTAssertTrue(co.paused)
        e.failLoad = false
        co.togglePause(); try await ready(co,0)
        XCTAssertNil(co.errors[0]); XCTAssertFalse(e.isPaused); XCTAssertFalse(co.paused)
    }

    /// Two lines of three episodes; the resolver serves the same fixture for every index.
    private func multiLine(_ engine: TestPlayerEngine) -> PlaybackCoordinator {
        let co = coordinator(engine)
        func eps(_ p: String) -> [HGEpisode] { (1...3).map { HGEpisode(ep: $0, vid: "\(p)\($0)", duration: 60, title: "第\($0)集") } }
        co.detail?.lines = [HGPlayLine(id: "a", name: "甲", episodes: eps("a")), HGPlayLine(id: "b", name: "乙", episodes: eps("b")),
                            HGPlayLine(id: "c", name: "丙", episodes: eps("c")), HGPlayLine(id: "d", name: "丁", episodes: eps("d")),
                            HGPlayLine(id: "e", name: "戊", episodes: eps("e"))]
        return co
    }

    func testLockedAVPlayerDowngrades4KTo1080PInsteadOfSwitchingCore() async throws {
        let oldPref = PlayerEngineSettings.preferred
        PlayerEngineSettings.resetDecoderMemory()
        defer {
            PlayerEngineSettings.preferred = oldPref
            PlayerEngineSettings.resetDecoderMemory()
        }
        PlayerEngineSettings.preferred = .avplayer

        let e = TestPlayerEngine()
        let co = coordinator(e); defer { co.teardown() }
        let s4k = HGStream(streamId: "4k", quality: "4K", url: "https://cdn.example/4k.m3u8", key: "", width: 3840, height: 2160, codec: "hevc", kind: .hls)
        let s1080 = HGStream(streamId: "1080p", quality: "1080P", url: "https://cdn.example/1080p.m3u8", key: "", width: 1920, height: 1080, codec: "h264", kind: .hls)
        let s720 = HGStream(streamId: "720p", quality: "720P", url: "https://cdn.example/720p.m3u8", key: "", width: 1280, height: 720, codec: "h264", kind: .hls)
        co.streams[0] = [s4k, s1080, s720]
        co.chosen[0] = s4k
        co.select(0); try await ready(co, 0)

        let src = PlaybackCoordinator.Source.remote(URL(string: s4k.url)!, [:])
        XCTAssertFalse(co.canTryOtherEngine(0, src, .hls), "locked AVPlayer must never switch to MPVKit")
        co.playbackFailed(0, src: src, container: .hls, engine: .avplayer, error: AVError(.decoderNotFound), stalled: false)
        try await ready(co, 0)

        XCTAssertEqual(co.chosen[0]?.id, "1080p", "4K decoder failure under locked AVPlayer must downgrade to 1080P")
        XCTAssertEqual(co.notice, "4K 当前播放器不支持，已自动切换至 1080P")
        XCTAssertEqual(co.engineKind, .avplayer)
    }

    func testAutoModeRemembers4KAVPlayerDecoderFailurePerHostAndQuality() async throws {
        let oldPref = PlayerEngineSettings.preferred
        PlayerEngineSettings.resetDecoderMemory()
        defer {
            PlayerEngineSettings.preferred = oldPref
            PlayerEngineSettings.resetDecoderMemory()
        }
        PlayerEngineSettings.preferred = .auto

        let e = TestPlayerEngine()
        let co = coordinator(e); defer { co.teardown() }
        let s4k = HGStream(streamId: "4k", quality: "4K", url: "https://4k-cdn.example/ep1.m3u8", key: "", width: 3840, height: 2160, kind: .hls)
        let s1080 = HGStream(streamId: "1080p", quality: "1080P", url: "https://4k-cdn.example/ep1-1080.m3u8", key: "", width: 1920, height: 1080, kind: .hls)
        co.streams[0] = [s4k, s1080]
        co.chosen[0] = s4k
        co.select(0); try await ready(co, 0)

        let src = PlaybackCoordinator.Source.remote(URL(string: s4k.url)!, [:])
        co.playbackFailed(0, src: src, container: .hls, engine: .avplayer, error: AVError(.decoderNotFound), stalled: false)

        XCTAssertTrue(
            PlayerEngineSettings.shouldPreferMPVFromMemory(sourceKey: co.series.source.rawValue, host: "4k-cdn.example", stream: s4k),
            "Auto mode must remember 4K decoder failure so next episode starts directly on MPVKit"
        )
        XCTAssertFalse(
            PlayerEngineSettings.shouldPreferMPVFromMemory(sourceKey: co.series.source.rawValue, host: "4k-cdn.example", stream: s1080),
            "1080P on the same host must remain eligible for AVPlayer"
        )
    }

    func testDeadLineFallsThroughToTheNextOneAndKeepsTheEpisode() async throws {
        let e = TestPlayerEngine(); e.failLoads = 1
        let co = multiLine(e); defer { co.teardown() }
        co.select(1); try await ready(co, 1)
        XCTAssertEqual(co.lineIndex, 1)
        XCTAssertEqual(co.episodes[1].vid, "b2")
        XCTAssertNotNil(co.notice)
        XCTAssertNil(co.errors[1]); XCTAssertFalse(co.paused)
    }

    func testAutomaticLineSwitchesAreBoundedAndEndInAnError() async throws {
        let e = TestPlayerEngine(); e.failLoad = true
        let co = multiLine(e); defer { co.teardown() }
        co.select(0)
        for _ in 0..<300 where co.errors[0] == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(co.errors[0])
        XCTAssertEqual(co.lineIndex, PlaybackCoordinator.maxAutoSwitches, "three automatic switches, then stop")
        // 重试 starts over with every line allowed again.
        e.failLoad = false
        co.retry(0); try await ready(co, 0)
        XCTAssertNil(co.errors[0])
    }

    func testManualLineSwitchKeepsEpisodeAndPosition() async throws {
        let e = TestPlayerEngine()
        let co = multiLine(e); defer { co.teardown() }
        co.select(2); try await ready(co, 2)
        e.currentTime = 33
        try await Task.sleep(for: .milliseconds(600))   // let a tick see the frame
        co.selectLine(2); try await ready(co, 2)
        XCTAssertEqual(co.current, 2)
        XCTAssertEqual(co.episodes[2].vid, "c3")
        XCTAssertEqual(e.lastStart ?? 0, 33, accuracy: 0.5)
    }

    func testLiveListIgnoresTimelineAndReconnectsWhenItEnds() async throws {
        let e = TestPlayerEngine(); e.duration = 0
        let co = coordinator(e); defer { co.teardown() }
        co.detail?.isLive = true
        co.select(0); try await ready(co, 0)
        e.currentTime = 5
        co.seek(fraction: 0.5)
        XCTAssertEqual(e.currentTime, 5, "live has no timeline")
        let loads = e.loads
        e.onEnded?()   // a live source that ends dropped its connection: same channel, not the next one
        for _ in 0..<200 where e.loads == loads { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(e.loads, loads + 1)
        XCTAssertEqual(co.current, 0); XCTAssertNil(co.errors[0])
    }

    func testSeekTargetIsShownUntilTheCoreArrives() async throws {
        let e = TestPlayerEngine(); e.holdSeeks = true
        let co = coordinator(e); defer { co.teardown() }
        co.select(0); try await ready(co, 0)
        try await Task.sleep(for: .milliseconds(400))
        co.seek(fraction: 0.5)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(co.time, 30, accuracy: 0.1, "the knob must not jump back to the old position")
        e.currentTime = 30.2
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(co.time, 30.2, accuracy: 0.1)
    }

    func testNativeObserverIgnoresExpectedCommandsAndBackgroundPauses() async throws {
        let player = AVPlayer(); let observer = PlayerTransportObserver()
        var requests: [Bool] = []
        observer.bind(player); observer.acceptingRequests = true
        observer.onRequest = { requests.append($0) }
        func notify(_ reason: AVPlayer.RateDidChangeReason) {
            NotificationCenter.default.post(name: AVPlayer.rateDidChangeNotification, object: player,
                userInfo: [AVPlayer.rateDidChangeReasonKey: reason.rawValue])
        }
        observer.expectPaused(true); notify(.setRateCalled)
        observer.expectPaused(false); notify(.appBackgrounded)
        XCTAssertTrue(requests.isEmpty)
        // A paused player differing from our expected playing state is an external PiP pause.
        notify(.setRateCalled)
        XCTAssertEqual(requests,[false])
        notify(.setRateCalled)
        XCTAssertEqual(requests,[false],"duplicate callback must not toggle intent")
        observer.bind(nil)
    }

    func testSteplessScrubAndAdaptiveThumbnailBuckets() async throws {
        XCTAssertEqual(PlayerThumbnailer.bucket(for: 90), 1.0)
        XCTAssertEqual(PlayerThumbnailer.bucket(for: 600), 2.0)
        XCTAssertEqual(PlayerThumbnailer.bucket(for: 3600), 5.0)

        let e = TestPlayerEngine(); e.duration = 60
        let co = coordinator(e); defer { co.teardown() }
        co.select(0); try await ready(co, 0)

        co.scrubLive(fraction: 0.425)
        XCTAssertEqual(co.clock.scrubPreview ?? -1, 25.5, accuracy: 0.001)
        co.scrubLive(fraction: 1.4)
        XCTAssertEqual(co.clock.scrubPreview ?? -1, 60.0, accuracy: 0.001)
        co.scrubLive(fraction: -0.2)
        XCTAssertEqual(co.clock.scrubPreview ?? -1, 0.0, accuracy: 0.001)

        co.seek(fraction: 0.5)
        XCTAssertNil(co.clock.scrubPreview)
        XCTAssertEqual(co.playhead, 30.0, accuracy: 0.1)
    }

    func testProMotionFineScrubbingAndDirectAVPlayhead() async throws {
        XCTAssertEqual(ScrubPrecision.multiplier(verticalDistance: 0), 1.0)
        XCTAssertEqual(ScrubPrecision.multiplier(verticalDistance: 44), 1.0)
        XCTAssertEqual(ScrubPrecision.multiplier(verticalDistance: 60), 0.5)
        XCTAssertEqual(ScrubPrecision.multiplier(verticalDistance: 120), 0.25)
        XCTAssertEqual(ScrubPrecision.multiplier(verticalDistance: 200), 0.1)
        XCTAssertNil(ScrubPrecision.label(for: 1.0))
        XCTAssertEqual(ScrubPrecision.label(for: 0.5), "半速精细调节 0.5×")
        XCTAssertEqual(ScrubPrecision.label(for: 0.25), "四分之一速调节 0.25×")
        XCTAssertEqual(ScrubPrecision.label(for: 0.1), "极精细调节 0.1×")

        let e = TestPlayerEngine(); e.duration = 60
        let co = coordinator(e); defer { co.teardown() }
        co.select(0); try await ready(co, 0)
        e.currentTime = 12.345
        XCTAssertEqual(co.playhead, 12.345, accuracy: 0.001)
    }

    func testEpisodeGridMinimumCellWidthForMultiDigitNumbers() {
        XCTAssertEqual(LayoutMetrics.episodeMinCellWidth(for: 1), 48)
        XCTAssertEqual(LayoutMetrics.episodeMinCellWidth(for: 99), 48)
        XCTAssertEqual(LayoutMetrics.episodeMinCellWidth(for: 100), 58)
        XCTAssertEqual(LayoutMetrics.episodeMinCellWidth(for: 999), 58)
        XCTAssertEqual(LayoutMetrics.episodeMinCellWidth(for: 1000), 68)
    }

    func testUpstreamV1647CoreFixes() async throws {
        XCTAssertEqual(FeedDriftMath.offset(feedY: 500, index: 0, page: 800, active: false), 0)
        XCTAssertEqual(FeedDriftMath.offset(feedY: 900, index: 1, page: 800, active: true), -100)

        let m = try JSONDecoder().decode(PluginManifest.Integrity.self, from: Data("\"sha256-test\"".utf8))
        XCTAssertEqual(m.hash, "sha256-test")

        let e = TestPlayerEngine()
        let co = coordinator(e); defer { co.teardown() }
        co.select(0); try await ready(co, 0)
        co.handlePiPWillStart()
        XCTAssertTrue(co.pipActive)
        XCTAssertTrue(co.handlePiPRestoreUI(matchesController: true))
        XCTAssertTrue(co.restoringPiP)
        co.handlePiPDidStop()
        XCTAssertFalse(co.pipActive)
        XCTAssertFalse(co.restoringPiP)
        XCTAssertFalse(co.paused)
    }

    func testAppBackupAndWebDAVExclusion() async throws {
        UserDefaults.standard.set("secret-user", forKey: "stv.webdav.user")
        UserDefaults.standard.set(Data("{\"writes\":true}".utf8), forKey: "stv.hg.account.library.999999")
        defer {
            UserDefaults.standard.removeObject(forKey: "stv.webdav.user")
            UserDefaults.standard.removeObject(forKey: "stv.hg.account.library.999999")
        }
        let raw = try await AppBackup.createBackupData()
        XCTAssertTrue(AppBackup.isBackupData(raw))
        let archive = try AppBackup.decodeArchive(raw)
        let plistData = try XCTUnwrap(archive.defaultsPlistBase64.flatMap { Data(base64Encoded: $0) })
        let dict = try XCTUnwrap(try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any])
        XCTAssertNil(dict["stv.webdav.user"])
        XCTAssertNil(dict["stv.hg.account.library.999999"])
    }

    func testRapidSeeksCoalesceSeriallyWithoutOverlap() async throws {
        let e = TestPlayerEngine()
        e.seekDelay = .milliseconds(60)
        let co = coordinator(e)
        defer { co.teardown() }
        co.select(0); try await ready(co, 0)
        XCTAssertFalse(e.isPaused)

        // Rapidly tap the scrubber 5 times while the first seek is still in flight.
        co.seek(fraction: 0.10)
        co.seek(fraction: 0.25)
        co.seek(fraction: 0.40)
        co.seek(fraction: 0.65)
        co.seek(fraction: 0.80)

        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(e.maxConcurrentSeeks, 1, "rapid scrubber taps must never fire overlapping core seeks")
        XCTAssertLessThan(e.seekTargets.count, 5, "intermediate rapid taps should coalesce to the latest target")
        XCTAssertEqual(e.seekTargets.last ?? -1, 48.0, accuracy: 0.1)
        XCTAssertFalse(e.isPaused, "rapid seeking must leave playback running")
        XCTAssertFalse(e.muted, "rapid seeking must not mute audio")
    }

    func testTeardownKeepsAudioSessionOwnershipWhileReplacementCoordinatorIsActive() async throws {
        PlaybackCoordinator.activeAudioOwners.removeAll()
        let e1 = TestPlayerEngine(); let co1 = coordinator(e1)
        co1.select(0); try await ready(co1, 0)
        XCTAssertEqual(PlaybackCoordinator.activeAudioOwners.count, 1)

        // Replacement player starts before the outgoing player's onDisappear calls teardown().
        let e2 = TestPlayerEngine(); let co2 = coordinator(e2)
        co2.select(0); try await ready(co2, 0)
        XCTAssertEqual(PlaybackCoordinator.activeAudioOwners.count, 2)

        co1.teardown()
        XCTAssertEqual(PlaybackCoordinator.activeAudioOwners.count, 1, "outgoing teardown must preserve the active player's audio session ownership")
        XCTAssertTrue(PlaybackCoordinator.activeAudioOwners.contains(ObjectIdentifier(co2)))

        co2.teardown()
        XCTAssertTrue(PlaybackCoordinator.activeAudioOwners.isEmpty)
    }

    func testFeedDriftStaysCenteredWhenSettledEvenWithStaleOffset() {
        // Stale feed.y = 0 when starting at episode 2 or 10 must never push videoLayer off-screen while settled.
        XCTAssertEqual(FeedDriftMath.offset(feedY: 0, index: 1, page: 852, active: false), 0)
        XCTAssertEqual(FeedDriftMath.offset(feedY: 0, index: 10, page: 852, active: false), 0)
        // Active vertical swipe still follows the finger clamped to ±1 page.
        XCTAssertEqual(FeedDriftMath.offset(feedY: 1052, index: 1, page: 852, active: true), -200)
        XCTAssertEqual(FeedDriftMath.offset(feedY: 0, index: 5, page: 852, active: true), 852)
    }

    func testHasFirstFrameStaysFalseUntilRenderedEvenAfterDurationAndDimensionsArrive() async throws {
        let e = TestPlayerEngine()
        e.duration = 3600
        e.presentationSize = CGSize(width: 1280, height: 720)
        e.isWaiting = true
        e.renderedFrame = false
        let co = coordinator(e)
        defer { co.teardown() }

        co.select(0)
        try await ready(co, 0)
        try await Task.sleep(for: .milliseconds(400))
        // Playlist duration & dimensions already arrived, but engine is still waiting before frame 0 renders.
        XCTAssertEqual(co.duration, 3600, accuracy: 0.1)
        XCTAssertFalse(co.hasFirstFrame, "must not dismiss loading state just because duration/dimensions arrived")
        XCTAssertTrue(co.waitingForMedia)

        // Even if engine transiently reports not waiting before any frame renders or clock advances, stay loading.
        e.isWaiting = false
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertFalse(co.hasFirstFrame)

        // Once the first frame actually renders / playback starts, hasFirstFrame flips true.
        e.renderedFrame = true
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(co.hasFirstFrame)
        XCTAssertFalse(co.waitingForMedia)
    }
}

@MainActor private final class TestPlayerEngine: PlayerEngine {
    let kind: PlayerEngineKind = .avplayer
    var onFailed: ((Error?) -> Void)?
    var onEnded: (() -> Void)?
    var onPlaybackRequested: ((Bool) -> Void)?
    let surface = UIView()
    var currentTime: Double = 0
    var duration: Double = 60
    var bufferedUntil: Double = 60
    var presentationSize: CGSize = .init(width:640,height:360)
    var renderedFrame = true
    var hasRenderedFrame: Bool { renderedFrame && !isWaiting && !isPaused && presentationSize.width > 0 }
    var isWaiting = false
    var isPaused = true
    var muted = false
    var maxRate: Double = 3
    var fill = false
    var audioTracks: [MediaTrack] = []
    var selectedAudio: Int?
    var subtitleTracks: [MediaTrack] = []
    var selectedSubtitle: Int?
    var subtitleText: String?
    var avPlayer: AVPlayer? { nil }
    var exposePiP = false
    var replacePiPOnLoad = false
    var pictureIsActive = false
    var pipLayer = AVPlayerLayer()
    var lastPiP: AVPictureInPictureController?
    var pipIdentity: ObjectIdentifier? { exposePiP ? ObjectIdentifier(pipLayer) : nil }
    var routeLabel: String { "test" }
    var loadDelay: Duration = .zero
    var notifyInternalPause = false
    var failLoad = false
    /// Fail this many loads, then succeed.
    var failLoads = 0
    var loads = 0
    var stopCount = 0
    var lastStart: Double?
    /// Accept seeks without moving the clock (a core still fetching).
    var holdSeeks = false
    var seekDelay: Duration = .zero
    var activeSeeks = 0
    var maxConcurrentSeeks = 0
    var seekTargets: [Double] = []
    func supports(_ src: PlaybackCoordinator.Source) -> Bool { true }
    func load(_ src: PlaybackCoordinator.Source, stream: HGStream?, start: Double?, title: String) async throws {
        try await Task.sleep(for:loadDelay); isPaused = true
        loads += 1
        lastStart = start
        if failLoads > 0 { failLoads -= 1; throw URLError(.cannotOpenFile) }
        if failLoad { throw URLError(.cannotOpenFile) }
        if replacePiPOnLoad { pipLayer = AVPlayerLayer() }
    }
    func play(rate: Double) { isPaused = false }
    func pause() { isPaused = true; if notifyInternalPause { onPlaybackRequested?(false) } }
    func setRate(_ rate: Double) {}
    func seek(to seconds: Double) async {
        activeSeeks += 1
        maxConcurrentSeeks = max(maxConcurrentSeeks, activeSeeks)
        seekTargets.append(seconds)
        if seekDelay > .zero { try? await Task.sleep(for: seekDelay) }
        if !holdSeeks { currentTime = seconds }
        activeSeeks -= 1
    }
    func stop() { stopCount += 1; isPaused = true }
    func selectAudio(_ id: Int) {}
    func selectSubtitle(_ id: Int?) {}
    func tech(stream: HGStream?) async -> PlayerTech { PlayerTech() }
    func makePiPController() -> AVPictureInPictureController? {
        lastPiP = AVPictureInPictureController(playerLayer:pipLayer)
        return lastPiP
    }
    func setPiPActive(_ active: Bool) { pictureIsActive = active }
}

@MainActor
final class StatusBarGateTests: XCTestCase {
    func testStatusBarGateStackPreservesStyleAndHomeIndicatorAutoHiddenUntilLastOwnerReleases() {
        StatusBarGate.shared.resetForTests()
        defer { StatusBarGate.shared.resetForTests() }

        let playerA = UUID()
        let playerB = UUID()
        StatusBarGate.shared.acquire(owner: playerA, hidden: true, style: .lightContent, homeIndicatorAutoHidden: true, animated: false)
        XCTAssertTrue(StatusBarGate.shared.hidden)
        XCTAssertTrue(StatusBarGate.shared.homeIndicatorAutoHidden)
        XCTAssertEqual(StatusBarGate.shared.resolvedStatusBarStyle, .lightContent)

        StatusBarGate.shared.acquire(owner: playerB, hidden: false, style: .lightContent, homeIndicatorAutoHidden: true, animated: false)
        XCTAssertFalse(StatusBarGate.shared.hidden)
        XCTAssertTrue(StatusBarGate.shared.homeIndicatorAutoHidden)
        XCTAssertEqual(StatusBarGate.shared.resolvedStatusBarStyle, .lightContent)

        StatusBarGate.shared.release(owner: playerA, animated: false)
        XCTAssertEqual(StatusBarGate.shared.resolvedStatusBarStyle, .lightContent)
        XCTAssertFalse(StatusBarGate.shared.hidden)
        XCTAssertTrue(StatusBarGate.shared.homeIndicatorAutoHidden)

        StatusBarGate.shared.release(owner: playerB, animated: false)
        XCTAssertEqual(StatusBarGate.shared.resolvedStatusBarStyle, .default)
        XCTAssertFalse(StatusBarGate.shared.hidden)
        XCTAssertFalse(StatusBarGate.shared.homeIndicatorAutoHidden)
    }
}
