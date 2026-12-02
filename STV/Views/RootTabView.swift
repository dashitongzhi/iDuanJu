import SwiftUI

private struct RootTabActiveKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var rootTabActive: Bool {
        get { self[RootTabActiveKey.self] }
        set { self[RootTabActiveKey.self] = newValue }
    }
}

/// Five independent navigation stacks hosted by the system tab bar.
/// Pushed pages hide the tab bar; returning to a root restores it.
///
/// The system tab bar is deliberate: it carries the platform's own tab semantics (iPad sidebar,
/// keyboard shortcuts, accessibility roles) and costs no custom overlay to keep in sync.
struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var musicPlayer = MusicPlayerEngine.shared
    @ObservedObject private var gate = SourceGate.shared
    @State private var tab: Int = {
        let env = ProcessInfo.processInfo.environment
        if env["STV_HOME_TAB"] == "music" || env["STV_HOME_SRC"] == "music" { return 4 }
        return min(max(Int(env["STV_TAB"] ?? "") ?? 0, 0), 4)
    }()
    @State private var paths = [NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath()]

    private var tabBarVisible: Bool {
        paths.indices.contains(tab) ? paths[tab].isEmpty : true
    }

    var body: some View {
        GeometryReader { geo in
            let metrics = LayoutMetrics(width: geo.size.width, height: geo.size.height)
            TabView(selection: $tab) {
                Tab(value: 0) {
                    Stack(path: $paths[0]) { HomeView() }
                        .environment(\.rootTabActive, tab == 0)
                } label: {
                    Label("首页", systemImage: "play.house.fill").accessibilityIdentifier("tab.0")
                }
                Tab(value: 1) {
                    Stack(path: $paths[1]) { TVBoxHubView() }
                        .environment(\.rootTabActive, tab == 1)
                } label: {
                    Label("TVBox", systemImage: "tv.fill").accessibilityIdentifier("tab.1")
                }
                Tab(value: 2) {
                    Stack(path: $paths[2]) { CategoryView() }
                        .environment(\.rootTabActive, tab == 2)
                } label: {
                    Label("找剧", systemImage: "square.grid.2x2.fill").accessibilityIdentifier("tab.2")
                }
                if gate.showMusicTab {
                    Tab(value: 4) {
                        Stack(path: $paths[4]) { MusicHomeView(isRootTab: true) }
                            .environment(\.rootTabActive, tab == 4)
                    } label: {
                        Label("音乐", systemImage: "music.note").accessibilityIdentifier("tab.4")
                    }
                }
                Tab(value: 3) {
                    Stack(path: $paths[3]) { ProfileView() }
                        .environment(\.rootTabActive, tab == 3)
                } label: {
                    Label("我的", systemImage: "person.crop.circle.fill").accessibilityIdentifier("tab.3")
                }
            }
            .tint(STVTheme.accent)
            .environment(\.layoutMetrics, metrics)
            .overlay(alignment: .bottom) {
                if musicPlayer.shouldShowGlobalMiniBar {
                    MusicMiniPlayerBar()
                        .padding(.horizontal, 16)
                        .frame(maxWidth: metrics.useRail ? 440 : 520)
                        .padding(.bottom, tabBarVisible ? (metrics.useRail ? 18 : 62) : 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(DS.select, value: musicPlayer.shouldShowGlobalMiniBar)
        }
        .fullScreenCover(isPresented: $musicPlayer.showFullPlayer) {
            MusicNowPlayingView()
        }
        .onAppear {
            Router.handler = { r in paths[tab].append(r) }
            #if DEBUG
            if ProcessInfo.processInfo.environment["STV_TD_OPEN"] == "1" { Router.push(.tdlib) }
            #endif
        }
        .onChange(of: gate.showMusicTab) { _, on in
            if !on && tab == 4 { tab = 0 }
        }
        // Cold start: restore a saved TDLib login (no network login, nothing is sent).
        .task { await TDLibService.shared.bootstrap() }
        .task { HGAccountSync.shared.refreshIfDue() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { HGAccountSync.shared.refreshIfDue() }
        }
    }
}

private struct Stack<V: View>: View {
    @Binding var path: NavigationPath
    @ViewBuilder var content: V
    @Namespace private var ns
    var body: some View {
        NavigationStack(path: $path) {
            content.routes()
        }
        .toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)
        .environment(\.zoomNS, ns)
    }
}
