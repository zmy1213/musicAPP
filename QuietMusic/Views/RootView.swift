import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @State private var selectedTab: AppTab = .library
    @State private var isImporting = false
    @State private var showsPlayer = false
    @State private var folderMonitorTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if usesWideLayout(for: proxy.size.width) {
                    DesktopMusicShell(
                        availableSize: proxy.size,
                        openImporter: { isImporting = true },
                        openPlayer: { showsPlayer = true }
                    )
                    .ignoresSafeArea(.container, edges: .bottom)
                    .transition(.opacity.combined(with: .scale(scale: 0.992)))
                } else {
                    compactLayout
                        .transition(.opacity)
                }
            }
            .animation(
                QuietMotion.whenAllowed(QuietMotion.navigation, reduceMotion: reduceMotion),
                value: usesWideLayout(for: proxy.size.width)
            )
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.audio, .movie, .image, .lrcLyrics, .plainText],
            allowsMultipleSelection: true
        ) { result in
            guard case let .success(urls) = result else { return }
            Task { await library.importFiles(urls) }
        }
        .fullScreenCover(isPresented: $showsPlayer) {
            NowPlayingView(player: player)
        }
        .overlay(alignment: .top) {
            if let message = library.importMessage {
                ToastView(message: message) {
                    library.importMessage = nil
                }
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(
            QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion),
            value: library.importMessage
        )
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                startFolderMonitor()
            } else {
                folderMonitorTask?.cancel()
                folderMonitorTask = nil
            }
        }
        .onAppear { startFolderMonitor() }
        .onDisappear {
            folderMonitorTask?.cancel()
            folderMonitorTask = nil
        }
        .alert(
            "播放失败",
            isPresented: Binding(
                get: { player.playbackError != nil },
                set: { if !$0 { player.clearPlaybackError() } }
            )
        ) {
            Button("知道了") { player.clearPlaybackError() }
        } message: {
            Text(player.playbackError ?? "媒体播放失败")
        }
    }

    private func usesWideLayout(for width: CGFloat) -> Bool {
        horizontalSizeClass != .compact && width >= QuietLayout.wideLayoutBreakpoint
    }

    private func startFolderMonitor() {
        folderMonitorTask?.cancel()
        folderMonitorTask = Task { @MainActor in
            await library.scanWatchedFolder()
            while !Task.isCancelled {
                // Folder imports do not need minute-level polling. A five
                // minute cadence avoids repeated disk wakeups while the app
                // remains in the foreground.
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled else { return }
                await library.scanWatchedFolder()
            }
        }
    }

    private var compactLayout: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                NavigationStack {
                    LibraryView(
                        openImporter: { isImporting = true },
                        openPlayer: { showsPlayer = true }
                    )
                }
                .tag(AppTab.library)
                .tabItem { Label("曲库", systemImage: "music.note.list") }

                NavigationStack {
                    PlaylistsView()
                }
                .tag(AppTab.playlists)
                .tabItem { Label("歌单", systemImage: "music.note.house.fill") }

                NavigationStack {
                    LibraryBrowserView()
                }
                .tag(AppTab.browse)
                .tabItem { Label("浏览", systemImage: "square.grid.2x2.fill") }

                NavigationStack {
                    MVLibraryView()
                }
                .tag(AppTab.mv)
                .tabItem { Label("MV", systemImage: "play.rectangle.fill") }

                NavigationStack {
                    SettingsView(openImporter: { isImporting = true })
                }
                .tag(AppTab.settings)
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
            }
            .tint(MusicTheme.accent)

            if player.currentTrack != nil {
                MiniPlayer {
                    showsPlayer = true
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 49)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(
            QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion),
            value: player.currentTrack?.id
        )
    }
}

private enum AppTab: Hashable {
    case library
    case playlists
    case browse
    case mv
    case settings
}
