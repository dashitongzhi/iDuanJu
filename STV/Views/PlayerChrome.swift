import SwiftUI

/// Hybrid player color tokens:
/// Crisp pure white controls & dark smoked glass with Apple default systemBlue highlights for active
/// speed/toolbar states and the expanded filmstrip scrubbing state.
enum PlayerPalette {
    static let signal = Color(uiColor: .systemBlue)
    static let signalSoft = Color(uiColor: .systemBlue).opacity(0.20)
    static let ivory = Color.white
    static let hudSurface = Color.black.opacity(0.72)
}

/// Round Liquid Glass button floating over video (40 pt glass, 44 pt hit area).
struct PlayerIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .liquidGlass(Circle(), tone: .clear, interactive: true, onMedia: true)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }.buttonStyle(PressScale()).accessibilityLabel(label)
    }
}

/// One icon of a `PlayerIconCluster` (the cluster owns the glass).
struct PlayerClusterIcon: View {
    let symbol: String
    let label: String
    var tint: Color = .white
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 44, height: 40)
                .contentShape(Rectangle())
        }.buttonStyle(PressScale()).accessibilityLabel(label)
    }
}

/// Neighbouring icon buttons share one glass capsule, like a system toolbar group.
struct PlayerIconCluster<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 4)
            .frame(height: 40)
            .liquidGlassCapsule(tone: .clear, interactive: true, onMedia: true)
            .frame(height: 44)
    }
}

/// Small glass capsule with text (收起 / 展开选集 / 跳过片头 / notices).
struct PlayerGlassPill: View {
    let title: String
    var symbol: String? = nil
    var trailing: String? = nil
    var height: CGFloat = 34
    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            if let trailing { Image(systemName: trailing).font(.system(size: 9, weight: .bold)) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 13).frame(height: height)
        .liquidGlassCapsule(tone: .clear, interactive: true, onMedia: true)
        .contentShape(Capsule())
    }
}

// MARK: - Progress

/// Vertical fine-scrubbing curve mirroring iOS native AVPlayer / Music scrubbers.
enum ScrubPrecision {
    static func multiplier(verticalDistance dy: CGFloat) -> Double {
        if dy <= 44 { return 1.0 }
        if dy <= 96 { return 0.5 }
        if dy <= 156 { return 0.25 }
        return 0.1
    }

    static func label(for multiplier: Double) -> String? {
        if multiplier >= 0.999 { return nil }
        if multiplier >= 0.499 { return "半速精细调节 0.5×" }
        if multiplier >= 0.249 { return "四分之一速调节 0.25×" }
        return "极精细调节 0.1×"
    }
}

private final class DisplayLinkProxy: NSObject {
    weak var target: NativeProMotionScrubber?
    init(_ target: NativeProMotionScrubber) { self.target = target }
    @objc func tick(_ link: CADisplayLink) { target?.handleDisplayLink() }
}

/// 120 Hz ProMotion UIKit scrubber rendered straight into CALayers via CADisplayLink (zero SwiftUI diffing)
/// with raw UIKit touch tracking and vertical fine-scrubbing.
final class NativeProMotionScrubber: UIControl {
    weak var co: PlaybackCoordinator? { didSet { syncState() } }
    var mini: Bool { didSet { syncState() } }
    var compactOpacity: Bool = false { didSet { renderFrame() } }
    var duration: Double = 0 { didSet { syncState() } }
    var forcedFraction: Double? { didSet { syncState() } }
    var onBegin: ((Double) -> Void)?
    var onChange: ((Double, Double) -> Void)?
    var onEnd: ((Double) -> Void)?
    var onCancel: (() -> Void)?

    private let trackLayer = CALayer()
    private let bufferLayer = CALayer()
    private let filmstripTicksContainer = CALayer()
    private let unpassedMajorLayer = CAShapeLayer()
    private let unpassedMinorLayer = CAShapeLayer()
    private let passedGroupLayer = CALayer()
    private let passedMaskLayer = CALayer()
    private let passedMajorLayer = CAShapeLayer()
    private let passedMinorLayer = CAShapeLayer()
    private let fillLayer = CALayer()
    private let thumbLayer = CALayer()
    private var cachedTickWidth: CGFloat = 0
    private var displayLink: CADisplayLink?

    private var dragFraction: Double = 0
    private var lastTouchX: CGFloat = 0
    private var activeMultiplier: Double = 1.0
    private var expandProgress: CGFloat = 0

    init(mini: Bool) {
        self.mini = mini
        super.init(frame: .zero)
        isExclusiveTouch = true
        isAccessibilityElement = false
        backgroundColor = .clear
        layer.masksToBounds = false
        for sub in [trackLayer, bufferLayer, filmstripTicksContainer, fillLayer, thumbLayer] {
            layer.addSublayer(sub)
        }
        filmstripTicksContainer.masksToBounds = true
        unpassedMinorLayer.strokeColor = UIColor.white.withAlphaComponent(0.16).cgColor
        unpassedMinorLayer.fillColor = nil
        unpassedMinorLayer.lineWidth = 0.8
        unpassedMajorLayer.strokeColor = UIColor.white.withAlphaComponent(0.36).cgColor
        unpassedMajorLayer.fillColor = nil
        unpassedMajorLayer.lineWidth = 1.2
        passedMinorLayer.strokeColor = UIColor.white.withAlphaComponent(0.38).cgColor
        passedMinorLayer.fillColor = nil
        passedMinorLayer.lineWidth = 0.8
        passedMajorLayer.strokeColor = UIColor.white.withAlphaComponent(0.78).cgColor
        passedMajorLayer.fillColor = nil
        passedMajorLayer.lineWidth = 1.2
        passedMaskLayer.backgroundColor = UIColor.black.cgColor
        passedGroupLayer.mask = passedMaskLayer
        passedGroupLayer.addSublayer(passedMinorLayer)
        passedGroupLayer.addSublayer(passedMajorLayer)
        filmstripTicksContainer.addSublayer(unpassedMinorLayer)
        filmstripTicksContainer.addSublayer(unpassedMajorLayer)
        filmstripTicksContainer.addSublayer(passedGroupLayer)
        syncState()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            displayLink?.invalidate()
            displayLink = nil
        } else {
            ensureDisplayLink()
            syncState()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        renderFrame()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if !mini && isUserInteractionEnabled && gestureRecognizer.view !== self {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    private func ensureDisplayLink() {
        guard displayLink == nil, window != nil else { return }
        let proxy = DisplayLinkProxy(self)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func syncState() {
        isUserInteractionEnabled = !mini && duration > 0
        if forcedFraction != nil { expandProgress = 1 }
        ensureDisplayLink()
        let isPlaying = !(co?.paused ?? true) && co?.readyIndex != nil && duration > 0
        let targetExpand: CGFloat = (isTracking || forcedFraction != nil) ? 1.0 : 0.0
        let animatingExpand = !mini && abs(expandProgress - targetExpand) > 0.01
        displayLink?.isPaused = (window == nil) || (!isPlaying && !isTracking && !animatingExpand)
        renderFrame()
    }

    @objc fileprivate func handleDisplayLink() {
        let targetExpand: CGFloat = (isTracking || forcedFraction != nil) ? 1.0 : 0.0
        if abs(expandProgress - targetExpand) > 0.005 {
            expandProgress += (targetExpand - expandProgress) * 0.28
        } else {
            expandProgress = targetExpand
        }
        renderFrame()
        let isPlaying = !(co?.paused ?? true) && co?.readyIndex != nil && duration > 0
        let animatingExpand = !mini && abs(expandProgress - targetExpand) > 0.005
        if !isPlaying && !isTracking && !animatingExpand {
            displayLink?.isPaused = true
        }
    }

    func renderFrame() {
        let w = bounds.width, h = bounds.height
        guard w > 0, h > 0 else { return }

        let sample = co?.clock.sample
        let dur = max(0, duration > 0 ? duration : (sample?.duration ?? 0))
        let shown: Double
        if isTracking {
            shown = dragFraction
        } else if let forced = forcedFraction {
            shown = min(1, max(0, forced))
        } else if let co, dur > 0 {
            let liveTime = (!co.paused && co.readyIndex != nil) ? co.playhead : (sample?.time ?? 0)
            shown = min(1, max(0, liveTime / dur))
        } else if let sample {
            shown = max(0, min(1, sample.fraction))
        } else {
            shown = 0
        }
        let buffered = dur > 0 ? min(1, max(shown, (sample?.bufferedUntil ?? 0) / dur)) : 0

        let signalUIColor = UIColor.systemBlue.resolvedColor(with: traitCollection)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if mini {
            let barH: CGFloat = 2
            let y = (h - barH) * 0.5
            let corner: CGFloat = compactOpacity ? 0 : barH * 0.5
            trackLayer.frame = CGRect(x: 0, y: y, width: w, height: barH)
            trackLayer.cornerRadius = corner
            trackLayer.borderWidth = 0
            trackLayer.borderColor = nil
            trackLayer.backgroundColor = UIColor.white.withAlphaComponent(compactOpacity ? 0.18 : 0.16).cgColor
            bufferLayer.isHidden = true
            filmstripTicksContainer.isHidden = true
            fillLayer.frame = CGRect(x: 0, y: y, width: max(0, w * CGFloat(shown)), height: barH)
            fillLayer.cornerRadius = corner
            fillLayer.backgroundColor = UIColor.white.withAlphaComponent(compactOpacity ? 0.60 : 0.90).cgColor
            thumbLayer.isHidden = true
        } else {
            let expanded = expandProgress
            if expanded > 0.05 {
                let needleX = min(max(1.5, w * CGFloat(shown)), max(1.5, w - 1.5))
                let boxH: CGFloat = 4.0 + (18.0 - 4.0) * expanded
                let boxY = (h - boxH) * 0.5
                let boxRadius: CGFloat = 2.0 + (6.0 - 2.0) * expanded
                trackLayer.frame = CGRect(x: 0, y: boxY, width: w, height: boxH)
                trackLayer.cornerRadius = boxRadius
                trackLayer.backgroundColor = UIColor.black.withAlphaComponent(0.22 + 0.23 * expanded).cgColor
                trackLayer.borderWidth = 0.5 * expanded
                trackLayer.borderColor = UIColor.white.withAlphaComponent(0.14 * expanded).cgColor
                bufferLayer.isHidden = true

                ensureFilmstripTicks(width: w, boxHeight: 18)
                filmstripTicksContainer.isHidden = false
                filmstripTicksContainer.frame = trackLayer.frame
                filmstripTicksContainer.cornerRadius = boxRadius
                filmstripTicksContainer.opacity = Float(expanded)
                passedGroupLayer.frame = CGRect(x: 0, y: 0, width: w, height: boxH)
                passedMaskLayer.frame = CGRect(x: 0, y: 0, width: needleX, height: boxH)

                let bottomLineH: CGFloat = 2.5
                fillLayer.frame = CGRect(x: 0, y: boxY + boxH - bottomLineH, width: max(3, needleX), height: bottomLineH)
                fillLayer.cornerRadius = bottomLineH * 0.5
                fillLayer.backgroundColor = signalUIColor.withAlphaComponent(0.95).cgColor

                let needleW: CGFloat = 3.5
                let needleH: CGFloat = 22.0
                thumbLayer.isHidden = false
                thumbLayer.bounds = CGRect(x: 0, y: 0, width: needleW, height: needleH)
                thumbLayer.position = CGPoint(x: needleX, y: h * 0.5)
                thumbLayer.cornerRadius = needleW * 0.5
                thumbLayer.backgroundColor = signalUIColor.cgColor
                thumbLayer.shadowColor = signalUIColor.cgColor
                thumbLayer.shadowOpacity = 0.55
                thumbLayer.shadowRadius = 5
                thumbLayer.shadowOffset = .zero
            } else {
                let barH: CGFloat = 4.0
                let y = (h - barH) * 0.5
                let corner = barH * 0.5
                trackLayer.frame = CGRect(x: 0, y: y, width: w, height: barH)
                trackLayer.cornerRadius = corner
                trackLayer.borderWidth = 0
                trackLayer.borderColor = nil
                trackLayer.backgroundColor = UIColor.white.withAlphaComponent(0.22).cgColor
                bufferLayer.isHidden = false
                bufferLayer.frame = CGRect(x: 0, y: y, width: w * CGFloat(buffered), height: barH)
                bufferLayer.cornerRadius = corner
                bufferLayer.backgroundColor = UIColor.white.withAlphaComponent(0.40).cgColor
                filmstripTicksContainer.isHidden = true
                fillLayer.frame = CGRect(x: 0, y: y, width: max(barH, w * CGFloat(shown)), height: barH)
                fillLayer.cornerRadius = corner
                fillLayer.backgroundColor = UIColor.white.cgColor

                let knob: CGFloat = 14.0
                thumbLayer.isHidden = false
                thumbLayer.bounds = CGRect(x: 0, y: 0, width: knob, height: knob)
                thumbLayer.position = CGPoint(x: w * CGFloat(shown), y: h * 0.5)
                thumbLayer.cornerRadius = knob * 0.5
                thumbLayer.backgroundColor = UIColor.white.cgColor
                thumbLayer.shadowColor = UIColor.black.cgColor
                thumbLayer.shadowOpacity = 0.35
                thumbLayer.shadowRadius = 3
                thumbLayer.shadowOffset = CGSize(width: 0, height: 1)
            }
        }
        CATransaction.commit()
    }

    private func ensureFilmstripTicks(width w: CGFloat, boxHeight: CGFloat) {
        guard abs(w - cachedTickWidth) > 0.5 else { return }
        cachedTickWidth = w
        let minorPath = CGMutablePath()
        let majorPath = CGMutablePath()
        let minorStep: CGFloat = 8
        let count = Int(w / minorStep)
        for idx in 1..<count {
            let x = CGFloat(idx) * minorStep
            let major = idx % 5 == 0
            let tickH: CGFloat = major ? 9 : 5
            let target = major ? majorPath : minorPath
            target.move(to: CGPoint(x: x, y: boxHeight - 2))
            target.addLine(to: CGPoint(x: x, y: boxHeight - 2 - tickH))
        }
        let boundsRect = CGRect(x: 0, y: 0, width: w, height: boxHeight)
        for layer in [unpassedMinorLayer, passedMinorLayer] {
            layer.frame = boundsRect
            layer.path = minorPath
        }
        for layer in [unpassedMajorLayer, passedMajorLayer] {
            layer.frame = boundsRect
            layer.path = majorPath
        }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard !mini, duration > 0 else { return false }
        let pt = touch.location(in: self)
        let f = min(1, max(0, Double(pt.x / max(1, bounds.width))))
        dragFraction = f
        lastTouchX = pt.x
        activeMultiplier = 1.0
        UISelectionFeedbackGenerator().selectionChanged()
        displayLink?.isPaused = false
        renderFrame()
        onBegin?(f)
        onChange?(f, 1.0)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard !mini, duration > 0 else { return false }
        let pt = touch.location(in: self)
        let w = max(1, bounds.width)
        let dy = abs(pt.y - bounds.midY)
        let mult = ScrubPrecision.multiplier(verticalDistance: dy)
        if abs(mult - activeMultiplier) > 0.001 {
            activeMultiplier = mult
            UISelectionFeedbackGenerator().selectionChanged()
        }
        if mult >= 0.999 {
            dragFraction = min(1, max(0, Double(pt.x / w)))
        } else {
            let dx = Double((pt.x - lastTouchX) / w) * mult
            dragFraction = min(1, max(0, dragFraction + dx))
        }
        lastTouchX = pt.x
        renderFrame()
        onChange?(dragFraction, mult)
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        super.endTracking(touch, with: event)
        if let pt = touch?.location(in: self), activeMultiplier >= 0.999 {
            dragFraction = min(1, max(0, Double(pt.x / max(1, bounds.width))))
        }
        let finalFraction = dragFraction
        syncState()
        onEnd?(finalFraction)
    }

    override func cancelTracking(with event: UIEvent?) {
        super.cancelTracking(with: event)
        syncState()
        onCancel?()
    }
}

private struct ProMotionScrubberView: UIViewRepresentable {
    let co: PlaybackCoordinator?
    let mini: Bool
    var compactOpacity: Bool = false
    let duration: Double
    var forcedFraction: Double? = nil
    var onBegin: (Double) -> Void = { _ in }
    var onChange: (Double, Double) -> Void = { _, _ in }
    var onEnd: (Double) -> Void = { _ in }
    var onCancel: () -> Void = {}

    final class Coordinator {
        var onBegin: (Double) -> Void = { _ in }
        var onChange: (Double, Double) -> Void = { _, _ in }
        var onEnd: (Double) -> Void = { _ in }
        var onCancel: () -> Void = {}
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> NativeProMotionScrubber {
        let view = NativeProMotionScrubber(mini: mini)
        let coord = context.coordinator
        view.onBegin = { coord.onBegin($0) }
        view.onChange = { coord.onChange($0, $1) }
        view.onEnd = { coord.onEnd($0) }
        view.onCancel = { coord.onCancel() }
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ uiView: NativeProMotionScrubber, context: Context) {
        context.coordinator.onBegin = onBegin
        context.coordinator.onChange = onChange
        context.coordinator.onEnd = onEnd
        context.coordinator.onCancel = onCancel
        uiView.co = co
        uiView.mini = mini
        uiView.compactOpacity = compactOpacity
        uiView.duration = duration
        uiView.forcedFraction = forcedFraction
        uiView.syncState()
    }
}

/// Progress bar: 120 Hz ProMotion UIKit track (`CADisplayLink` + `CALayer`) with vertical fine-scrubbing
/// and a floating preview window ("小窗": thumbnail when available + "t / d" + ±delta). Drag or tap anywhere.
struct PlayerProgressBar: View {
    let co: PlaybackCoordinator
    @ObservedObject private var clock: PlaybackClock
    @Binding var scrubbing: Bool
    var onInteract: () -> Void
    /// Non-interactive hairline shown when the chrome is hidden.
    var mini: Bool
    var episodeIndex: Int?
    @State private var drag: Double?
    @State private var dragStart: Double = 0
    @State private var scrubSpeed: Double = 1.0
    @State private var thumb: UIImage?

    init(co: PlaybackCoordinator, scrubbing: Binding<Bool>, onInteract: @escaping () -> Void = {}, mini: Bool = false, episodeIndex: Int? = nil) {
        self.co = co
        _clock = ObservedObject(wrappedValue: co.clock)
        _scrubbing = scrubbing
        self.onInteract = onInteract
        self.mini = mini
        self.episodeIndex = episodeIndex
    }

    private static let miniH: CGFloat = 2

    var body: some View {
        let sample = clock.sample
        let duration = max(0, sample.duration)
        let snapshotPlayed = drag == nil && !co.paused && co.readyIndex != nil ? co.playhead : sample.time
        let snapshotFrac = duration > 0 ? min(1, max(0, snapshotPlayed / duration)) : 0
        let a11yShown = drag ?? snapshotFrac
        GeometryReader { g in
            let w = g.size.width
            ProMotionScrubberView(
                co: co,
                mini: mini,
                duration: duration,
                forcedFraction: drag,
                onBegin: { f in
                    let startTime = !co.paused && co.readyIndex != nil ? co.playhead : sample.time
                    dragStart = duration > 0 ? min(1, max(0, startTime / duration)) : 0
                    scrubSpeed = 1.0
                    drag = f
                    scrubbing = true
                },
                onChange: { f, mult in
                    drag = f
                    scrubSpeed = mult
                    co.scrubLive(fraction: f)
                    onInteract()
                },
                onEnd: { f in
                    co.seek(fraction: f)
                    drag = nil
                    scrubSpeed = 1.0
                    clock.scrubPreview = nil
                    scrubbing = false
                    onInteract()
                },
                onCancel: {
                    drag = nil
                    scrubSpeed = 1.0
                    clock.scrubPreview = nil
                    scrubbing = false
                    onInteract()
                }
            )
            .frame(width: w, height: mini ? Self.miniH : 34)
            .overlay(alignment: .topLeading) {
                if let f = drag, duration > 0 {
                    let speedLabel = ScrubPrecision.label(for: scrubSpeed)
                    let bubbleY: CGFloat = thumbAvailable ? (speedLabel != nil ? -92 : -82) : (speedLabel != nil ? -36 : -26)
                    bubble(f * duration, duration, delta: (f - dragStart) * duration, speedLabel: speedLabel)
                        .fixedSize()
                        .position(x: min(max(w * f, 92), max(92, w - 92)), y: bubbleY)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("player.progress.bubble")
                }
            }
        }
        .frame(height: mini ? Self.miniH : 34)
        .onChange(of: episodeIndex) { _, _ in
            drag = nil
            scrubSpeed = 1.0
            clock.scrubPreview = nil
            scrubbing = false
            thumb = nil
        }
        .task(id: drag.map {
            let bucket = PlayerThumbnailer.bucket(for: max(1, clock.sample.duration))
            return "\(bucket)|\(Int($0 * max(1, clock.sample.duration) / bucket))"
        }) {
            guard let f = drag, clock.sample.duration > 0, co.thumbnails.available else { return }
            let bucket = PlayerThumbnailer.bucket(for: max(1, clock.sample.duration))
            let t = f * clock.sample.duration
            if let c = co.thumbnails.cached(at: t, bucket: bucket) { thumb = c; return }
            try? await Task.sleep(for: .milliseconds(45))
            if let img = await co.thumbnails.image(at: t, bucket: bucket), drag != nil { thumb = img }
        }
        #if DEBUG
        .task(id: co.scrubDemo) {   // screenshots only: `STV_SCRUB_DEMO=0.62` freezes the dragging look (no seek)
            if !mini, let f = co.scrubDemo {
                dragStart = 0.2; drag = f; scrubbing = true; clock.scrubPreview = f * clock.sample.duration
            }
        }
        .task {
            if !mini, co.scrubDemo == nil, let f = Double(ProcessInfo.processInfo.environment["STV_SCRUB_DEMO"] ?? "") {
                try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["STV_SCRUB_DELAY"] ?? "") ?? 3))
                if co.scrubDemo == nil { co.scrubDemo = f }
            }
        }
        #endif
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(Fmt.duration(Int(a11yShown * duration))) / \(Fmt.duration(Int(duration)))")
        .accessibilityIdentifier(mini ? "player.progress.mini" : "player.progress")
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? 10.0 : -10.0
            if duration > 0 { co.seek(fraction: max(0, min(1, (clock.sample.time + delta) / duration))) }
            onInteract()
        }
    }

    private var thumbAvailable: Bool { thumb != nil && co.thumbnails.available }

    private func bubble(_ t: Double, _ d: Double, delta: Double, speedLabel: String?) -> some View {
        VStack(spacing: 4) {
            if let thumb, co.thumbnails.available {
                Image(uiImage: thumb).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 168, height: 95).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white, lineWidth: 1.5) }
                    .padding(.bottom, 4)
                    .accessibilityIdentifier("player.progress.thumb")
            }
            (Text(Fmt.clock(Int(t))).foregroundColor(PlayerPalette.ivory) + Text(" / " + Fmt.clock(Int(d))).foregroundColor(.white.opacity(0.62)))
                .font(.system(size: 16, weight: .bold, design: .monospaced).monospacedDigit())
            Text(abs(delta) >= 1 ? (delta > 0 ? "+" : "−") + Fmt.clock(Int(abs(delta))) : " ")
                .font(.system(size: 12, weight: .semibold, design: .monospaced).monospacedDigit()).foregroundStyle(PlayerPalette.signal)
            if let speedLabel {
                Text(speedLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.black.opacity(0.45)))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(PlayerPalette.hudSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.55), radius: 8, y: 4)
    }
}

/// Full-width precision timeline row: current timecode | 120 Hz ProMotion scrubber | duration (no duplicate buttons crowding the bar).
struct PlayerTimelineV3: View {
    @ObservedObject var co: PlaybackCoordinator
    @ObservedObject private var clock: PlaybackClock
    @Binding var scrubbing: Bool
    var onInteract: () -> Void
    var onFullscreen: (() -> Void)?

    init(co: PlaybackCoordinator, scrubbing: Binding<Bool>, onInteract: @escaping () -> Void = {}, onFullscreen: (() -> Void)? = nil) {
        _co = ObservedObject(wrappedValue: co)
        _clock = ObservedObject(wrappedValue: co.clock)
        _scrubbing = scrubbing
        self.onInteract = onInteract
        self.onFullscreen = onFullscreen
    }

    var body: some View {
        let t = clock.scrubPreview ?? clock.sample.time
        HStack(spacing: 10) {
            Text(Fmt.clock(Int(t)))
                .foregroundStyle(PlayerPalette.ivory)
                .accessibilityIdentifier("player.time")
            PlayerProgressBar(co: co, scrubbing: $scrubbing, onInteract: onInteract, episodeIndex: co.current)
            Text(Fmt.clock(Int(max(0, clock.sample.duration))))
                .foregroundStyle(.white.opacity(0.62))
                .accessibilityIdentifier("player.remaining")
            if let onFullscreen { PlayerFullscreenButton(action: onFullscreen).padding(.leading, 2) }
        }
        .font(.system(size: 11.5, weight: .medium, design: .monospaced).monospacedDigit())
    }
}

struct PlayerFullscreenButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(PlayerPalette.ivory).frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("横屏全屏").accessibilityIdentifier("player.fullscreen")
    }
}

/// 2 pt progress line while the chrome is hidden.
struct PlayerCompactProgress: View {
    @ObservedObject var clock: PlaybackClock
    var co: PlaybackCoordinator? = nil
    var body: some View {
        Group {
            if let co {
                ProMotionScrubberView(
                    co: co,
                    mini: true,
                    compactOpacity: true,
                    duration: max(0, clock.sample.duration)
                )
            } else {
                let sample = clock.sample
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Color.white.opacity(0.18)
                        Color.white.opacity(0.6).frame(width: g.size.width * sample.fraction)
                    }
                }
            }
        }
        .frame(height: 2)
        .accessibilityIdentifier("player.compactProgress")
    }
}

/// 跳过片头: shown while the playhead is inside the intro.
struct PlayerSkipIntro: View {
    @ObservedObject var clock: PlaybackClock
    let introEnd: Double
    let ready: Bool
    let onSkip: () -> Void
    var body: some View {
        if ready, clock.sample.time < introEnd - 1, clock.sample.duration > introEnd + 30 {
            Button(action: onSkip) { PlayerGlassPill(title: "跳过片头", trailing: "play.fill", height: 30) }
                .buttonStyle(PressScale()).accessibilityIdentifier("player.skipIntro")
        }
    }
}

/// Cue text the host draws over the video.
struct PlayerSubtitleOverlay: View {
    @ObservedObject var telemetry: PlaybackTelemetry
    let landscape: Bool
    let bottom: CGFloat
    var body: some View {
        if let sub = telemetry.subtitle {
            VStack {
                Spacer()
                Text(sub).font(.system(size: landscape ? 18 : 16, weight: .semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).shadow(color: .black, radius: 2).shadow(color: .black.opacity(0.8), radius: 4)
                    .padding(.horizontal, 24).padding(.bottom, bottom)
                    .accessibilityIdentifier("player.subtitle")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
    }
}

/// Playback time as an accessibility value (novel media tests), refreshed by the clock without touching the page.
struct PlayerClockValue: ViewModifier {
    @ObservedObject var clock: PlaybackClock
    func body(content: Content) -> some View {
        content.accessibilityValue(String(format: "已播放 %.2f 秒", clock.sample.time))
    }
}

/// Ultra-compact top-edge speed pill while long-pressing (never blocks the center video frame).
struct PlayerSpeedHUD: View {
    var rate: Double
    var pendingLock: Bool
    var pendingCancel: Bool
    var hasLockedRate: Bool
    @State private var pulse = false

    private var statusTag: String {
        if pendingCancel { return "松手恢复 1×" }
        if pendingLock { return "松手锁定" }
        return "倍速播放中"
    }

    private var tint: Color {
        if pendingCancel { return Color(red: 1, green: 0.38, blue: 0.36) }
        return pendingLock ? PlayerPalette.signal : PlayerPalette.ivory
    }

    var body: some View {
        HStack(spacing: 8) {
            if pendingCancel {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            } else if pendingLock {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            } else {
                HStack(spacing: -2) {
                    Image(systemName: "play.fill").opacity(pulse ? 0.35 : 1)
                    Image(systemName: "play.fill").opacity(pulse ? 1 : 0.45)
                }
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(PlayerPalette.signal)
            }

            Text(SpeedPopover.shortLabel(rate))
                .font(.system(size: 14, weight: .bold, design: .monospaced).monospacedDigit())
                .foregroundStyle(PlayerPalette.ivory)

            Rectangle()
                .fill(.white.opacity(0.18))
                .frame(width: 1, height: 11)

            Text(statusTag)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .liquidGlassCapsule(tone: .clear, onMedia: true)
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) { pulse = true }
        }
        .onDisappear { pulse = false }
    }
}

/// Headless chrome states for simulator screenshots (`STV_SHOTS=1`).
struct PlayerChromeShotHost: View {
    enum Phase: Int, CaseIterable { case rightMenu, speedHUD, locked }

    @State private var phase: Phase = .rightMenu

    var body: some View {
        ZStack {
            LinearGradient(colors: [STVTheme.surface, .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(alignment: .leading) {
                HStack {
                    PlayerIconButton(symbol: "chevron.left", label: "返回") {}
                    Spacer()
                    PlayerIconCluster {
                        PlayerClusterIcon(symbol: "heart", label: "收藏") {}
                        PlayerClusterIcon(symbol: "pip.enter", label: "画中画") {}
                    }
                }
                Spacer()
                Text("霸总的秘密助理").font(.title2.weight(.bold)).foregroundStyle(.white)
                Capsule().fill(.white.opacity(0.2)).frame(height: 3)
                    .overlay(alignment: .leading) { Capsule().fill(STVTheme.accent).frame(width: 140, height: 3) }.padding(.vertical)
            }.padding(.horizontal, 20)
            if phase != .rightMenu {
                PlayerSpeedHUD(rate: phase == .locked ? 2 : 1.5, pendingLock: phase == .locked,
                               pendingCancel: false, hasLockedRate: phase == .locked)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task {
            // Timed phases so an external script can screenshot each state.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            phase = .speedHUD
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            phase = .locked
            try? await Task.sleep(nanoseconds: 8_000_000_000)
        }
    }
}
