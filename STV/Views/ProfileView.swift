import SwiftUI
import UniformTypeIdentifiers

struct ProfileView: View {
    @State private var message: String?
    @State private var backupBusy: String?
    @State private var refreshTick = 0
    @ObservedObject private var webdav = WebDAVSync.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("我的").dsFont(32, .heavy, relativeTo: .largeTitle).foregroundStyle(STVTheme.text).padding(.horizontal, 20)
                    .accessibilityAddTraits(.isHeader)
                ProfileLibrary()
                ProfileLinks(refreshTick: refreshTick)
                DSSection(
                    "数据备份与迁移",
                    footer: "支持 WebDAV 多端同步进度与插件；换证书自签或换机前也可导出本地备份，退到后台会自动写入系统「文件 → 我的 iPhone → i短剧 → AutoBackup」防掉签。",
                    separatorInset: 58
                ) {
                    DSLinkRow("WebDAV 多端同步", route: Route.webdav, icon: "icloud.and.arrow.up", value: webdav.statusBadge)
                    DSRow(
                        backupBusy == "export" ? "正在打包备份…" : "导出全量备份",
                        icon: "square.and.arrow.up",
                        subtitle: "插件、片源、观看历史、收藏、书源与小说"
                    ) { Task { await exportBackup() } }
                    DSRow(
                        backupBusy == "import" ? "正在恢复备份…" : "导入备份恢复",
                        icon: "arrow.down.doc",
                        subtitle: "导入 .idjbackup 无损合并恢复"
                    ) { Task { await importBackup() } }
                }
                DSSection("维护", separatorInset: 58) {
                    maintenance("清空封面缓存", "photo.stack") { await CoverStore.shared.clear(); message = "封面缓存已清空" }
                    maintenance("清空播放缓存", "trash") {
                        await Task.detached { try? FileManager.default.removeItem(at: EpisodePlaybackLoader.cacheDir) }.value
                        message = "播放缓存已清空"
                    }
                }
                Text("未启用红果账号同步时，观看记录和收藏保存在本机；开启隐藏片源锁后，18+ 收藏与记录需解锁后显示。\n\(Self.versionText)")
                    .dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.tertiary).lineSpacing(3).padding(.horizontal, 20)
            }
            .padding(.top, 8).padding(.bottom, 24)
            .compatScrollContent()
        }
        .scrollIndicators(.hidden)
        .dsStatusFade()
        .dsAmbient(cool: true)
        .toolbar(.hidden, for: .navigationBar)
        .dsToast($message, icon: "checkmark.circle.fill", bottom: 16)
    }

    static var versionText: String {
        let i = Bundle.main.infoDictionary
        return "i短剧 \(i?["CFBundleShortVersionString"] as? String ?? "") (\(i?["CFBundleVersion"] as? String ?? ""))"
    }

    private func maintenance(_ t: String, _ icon: String, _ action: @escaping () async -> Void) -> some View {
        DSRow(t, icon: icon) { Task { await action() } }
    }

    private func exportBackup() async {
        guard backupBusy == nil else { return }
        backupBusy = "export"
        defer { backupBusy = nil }
        do {
            let url = try await AppBackup.exportTemporaryFile()
            await SystemFilePicker.shareFile(url)
        } catch {
            message = "备份失败：\(error.localizedDescription)"
        }
    }

    private func importBackup() async {
        guard backupBusy == nil else { return }
        let urls = await SystemFilePicker.pick(types: [.data, .json, .item])
        guard let url = urls.first else { return }
        backupBusy = "import"
        defer { backupBusy = nil }
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try SystemFilePicker.readAndClean(url, maxBytes: 128 << 20)
            }.value
            let summary = try await AppBackup.restore(from: loaded.data)
            refreshTick += 1
            message = summary.toastText
        } catch CocoaError.fileReadTooLarge {
            message = "备份文件过大（超过 128 MB）"
        } catch {
            message = "恢复失败：\(error.localizedDescription)"
        }
    }
}

// Every block observes only what it shows: playback progress, plugin installs or a profile refresh re-render one block.

private struct ProfileLibrary: View {
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var gate = SourceGate.shared
    var body: some View {
        let watching = Array(library.continueWatching.prefix(10)), favorites = library.favorites
        if !watching.isEmpty { ContinueRow(items: watching) }
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "我的收藏") {
                NavigationLink(value: Route.favorites) { MoreLabel(title: "全部 \(favorites.count)") }.buttonStyle(.plain)
            }
            if favorites.isEmpty {
                Text("在播放页右侧点 ♥ 收藏").dsFont(14, relativeTo: .subheadline).foregroundStyle(STVTheme.secondary).padding(.horizontal, 16)
            } else {
                NumberedGrid(items: Array(favorites.prefix(6)), numbered: false, hasMore: true)
            }
        }
        DSSection(separatorInset: 58) {
            DSLinkRow("观看历史", route: Route.history, icon: "clock.arrow.circlepath", value: watching.isEmpty ? nil : "\(library.continueWatching.count)")
            DSLinkRow("我的收藏", route: Route.favorites, icon: "heart", value: "\(favorites.count)")
        }
    }
}

private struct ProfileLinks: View {
    var refreshTick = 0
    @ObservedObject private var gate = SourceGate.shared
    @ObservedObject private var plugins = PluginStore.shared
    @ObservedObject private var cms = CMSStore.shared
    @ObservedObject private var tvbox = TVBoxStore.shared
    /// Counts of stores that load from disk: read after the first frame instead of while 我的 is being built.
    @State private var counts = Counts()
    private struct Counts: Equatable { var channels: String?; var manga: String?; var downloads: String?; var hasManga: Bool = false }

    var body: some View {
        let totalExt = plugins.visiblePlugins.count + cms.visibleSites.count
        let enabledExt = plugins.visiblePlugins.filter(\.enabled).count + cms.visibleSites.filter(\.enabled).count
        let pluginsBadge = totalExt > 0 ? "已启用 \(enabledExt) / \(totalExt)" : nil
        let sourcesBadge = gate.lockEnabled && !gate.unlocked
            ? "已锁定"
            : (gate.enabledCount > 0 ? "18+ 已开 \(gate.enabledCount) 个" : "仅内置常规")
        Group {
            DSSection("扩展与插件", separatorInset: 58) {
                DSLinkRow("插件", route: Route.plugins, icon: "puzzlepiece.extension", value: pluginsBadge)
                DSLinkRow("TVBox 配置", route: Route.tvboxConfig, icon: "tv", value: tvbox.repos.isEmpty ? nil : "\(tvbox.repos.count) 个")
                DSLinkRow("片源管理", route: Route.sources, icon: "square.stack.3d.down.right", value: sourcesBadge)
                DSLinkRow("红果账号同步", route: Route.hongguoAccount, icon: "arrow.triangle.2.circlepath", value: HGAccountSync.shared.active ? "已登录" : nil)
            }
            DSSection("阅读与频道", separatorInset: 58) {
                DSLinkRow("Telegram 频道", route: Route.channels, icon: "paperplane", value: counts.channels)
                if counts.hasManga {
                    DSLinkRow("漫画", route: Route.mangaHome, icon: "book", value: counts.manga)
                }
                DSLinkRow("小说", route: Route.novel, icon: "text.book.closed")
                DSLinkRow("下载管理", route: Route.downloads, icon: "arrow.down.circle", value: counts.downloads)
            }
            DSSection(separatorInset: 58) {
                DSLinkRow("开源许可", route: Route.licenses, icon: "doc.text")
            }
        }
        .task(id: "\(plugins.revision)|\(gate.unlocked)|\(gate.adultManga)|\(gate.adultChannels)|\(refreshTick)") {
            await Task.yield()
            let hasManga = MangaSourceID.allCases.contains { !$0.isAdult || gate.showAdultManga }
            counts = Counts(channels: TGStore.shared.visibleChannels.isEmpty ? nil : "\(TGStore.shared.visibleChannels.count) 个",
                            manga: MangaStore.shared.favorites.isEmpty ? nil : "收藏 \(MangaStore.shared.favorites.count)",
                            downloads: TGDownloads.shared.visible.isEmpty ? nil : "\(TGDownloads.shared.visible.count)",
                            hasManga: hasManga)
        }
    }
}
