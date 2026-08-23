import SwiftUI

struct DesktopMusicShell: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    let availableSize: CGSize
    let openImporter: () -> Void
    let openPlayer: () -> Void
    @State private var destination: DesktopDestination = .library
    @State private var actionTrack: Track?
    @State private var showsCreatePlaylist = false
    @State private var playlistName = ""
    @Namespace private var sidebarSelection

    private var sidebarWidth: CGFloat {
        QuietLayout.sidebarWidth(for: availableSize.width)
    }

    private var mainWidth: CGFloat {
        max(availableSize.width - sidebarWidth - 1, 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: sidebarWidth)
                Rectangle()
                    .fill(MusicTheme.separator)
                    .frame(width: 1)
                mainContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(MusicTheme.canvas)
            }
            Divider().opacity(0.45)
            DesktopPlayerBar(openPlayer: openPlayer)
                .frame(height: QuietLayout.playerBarHeight(for: availableSize.height))
        }
        .background(MusicTheme.canvas)
        .tint(MusicTheme.accent)
        .sheet(item: $actionTrack) { track in
            TrackActionsView(trackID: track.id, library: library, player: player)
        }
        .alert("新建歌单", isPresented: $showsCreatePlaylist) {
            TextField("歌单名称", text: $playlistName)
            Button("取消", role: .cancel) { playlistName = "" }
            Button("创建") {
                if let playlist = library.createPlaylist(named: playlistName) {
                    destination = .playlist(playlist.id)
                }
                playlistName = ""
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(MusicTheme.accent)
                    Image(systemName: "waveform")
                        .font(.headline)
                        .foregroundStyle(.white)
                }
                .frame(width: 38, height: 38)
                Text("净听")
                    .font(.title2.bold())
            }
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 26)

            VStack(spacing: 5) {
                sidebarButton(.library, title: "我的音乐", icon: "music.note.list")
                sidebarButton(.browse, title: "浏览与整理", icon: "square.grid.2x2")
                sidebarButton(.mv, title: "本地 MV", icon: "play.rectangle")
                sidebarButton(.grabber, title: "搜索 B 站视频", icon: "magnifyingglass")
                sidebarButton(.stats, title: "听歌统计", icon: "chart.bar.xaxis")
                sidebarButton(.files, title: "音乐文件", icon: "folder")
                sidebarButton(.settings, title: "设置", icon: "gearshape")
            }
            .padding(.horizontal, 12)

            Divider()
                .padding(.horizontal, 20)
                .padding(.vertical, 18)

            HStack {
                Text("创建的歌单")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showsCreatePlaylist = true
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.bold())
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建歌单")
            }
            .padding(.horizontal, 22)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(library.playlists) { playlist in
                        sidebarButton(
                            .playlist(playlist.id),
                            title: playlist.name,
                            icon: "music.note"
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }

            Spacer(minLength: 8)
        }
        .background(MusicTheme.sidebar)
    }

    private func sidebarButton(
        _ item: DesktopDestination,
        title: String,
        icon: String
    ) -> some View {
        let isSelected = destination == item
        let tint = sidebarTint(for: item)

        return Button {
            withAnimation(QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion)) {
                destination = item
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline.weight(destination == item ? .semibold : .medium))
                    .lineLimit(1)
                Spacer()
            }
            .foregroundStyle(isSelected ? tint : Color.primary.opacity(0.72))
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(tint.opacity(0.12))
                        .matchedGeometryEffect(id: "sidebar-selection", in: sidebarSelection)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .leading)
        .buttonStyle(QuietPressButtonStyle(pressedScale: 0.985))
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func sidebarTint(for item: DesktopDestination) -> Color {
        switch item {
        case .library: MusicTheme.accent
        case .browse: MusicTheme.indigo
        case .mv: MusicTheme.teal
        case .grabber: MusicTheme.amber
        case .stats: Color(red: 0.52, green: 0.37, blue: 0.74)
        case .files: Color(red: 0.23, green: 0.49, blue: 0.72)
        case .settings: Color(red: 0.40, green: 0.43, blue: 0.50)
        case .playlist: MusicTheme.accent
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        ZStack(alignment: .topLeading) {
            Group {
                switch destination {
                case .library:
                    DesktopLibraryView(
                        availableWidth: mainWidth,
                        openImporter: openImporter,
                        openFiles: { destination = .files },
                        showActions: { actionTrack = $0 }
                    )
                case .mv:
                    NavigationStack { MVLibraryView() }
                case .browse:
                    NavigationStack { LibraryBrowserView() }
                case .grabber:
                    NavigationStack { VideoGrabberView() }
                case .stats:
                    NavigationStack { ListeningStatsView() }
                case .files:
                    NavigationStack { MediaFolderView() }
                case .settings:
                    NavigationStack { SettingsView(openImporter: openImporter) }
                case let .playlist(id):
                    NavigationStack { PlaylistDetailView(playlistID: id) }
                }
            }
            .id(destination)
            .transition(
                .asymmetric(
                    insertion: .opacity.combined(with: .offset(x: 14)),
                    removal: .opacity
                )
            )
        }
        .animation(
            QuietMotion.whenAllowed(QuietMotion.navigation, reduceMotion: reduceMotion),
            value: destination
        )
    }
}

private enum DesktopDestination: Hashable {
    case library
    case browse
    case mv
    case grabber
    case stats
    case files
    case settings
    case playlist(UUID)
}

private struct DesktopLibraryView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var settings: AppSettings
    let availableWidth: CGFloat
    let openImporter: () -> Void
    let openFiles: () -> Void
    let showActions: (Track) -> Void
    @State private var searchText = ""
    @State private var filter: DesktopLibraryFilter = .audio
    @State private var selectedVideo: Track?
    @State private var extractingTrackID: UUID?
    @State private var trackPendingDeletion: Track?
    @State private var selectionMode = false
    @State private var selectedIDs = Set<UUID>()
    @State private var batchSheet: DesktopBatchSheet?
    @State private var confirmsBatchDelete = false

    private var contentPadding: CGFloat {
        QuietLayout.contentPadding(for: availableWidth)
    }

    private var albumColumnWidth: CGFloat {
        availableWidth >= 1_020 ? 190 : 142
    }

    private var filterControlWidth: CGFloat {
        min(max(availableWidth * 0.28, 224), 300)
    }

    private var searchControlWidth: CGFloat {
        min(max(availableWidth * 0.46, 360), 540)
    }

    private var tracks: [Track] {
        let filtered = library.tracks.filter { track in
            let matchesType: Bool
            switch filter {
            case .audio:
                matchesType = track.kind == .audio
            case .video:
                matchesType = track.kind == .video
            }
            let matchesSearch = searchText.isEmpty
                || track.title.localizedCaseInsensitiveContains(searchText)
                || track.artist.localizedCaseInsensitiveContains(searchText)
                || track.album.localizedCaseInsensitiveContains(searchText)
            return matchesType && matchesSearch
        }
        return library.sortedTracks(filtered, by: settings.sort, ascending: settings.sortAscending)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(libraryTitle)
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                        Text("\(tracks.count) 个媒体文件")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                    Spacer()
                    Button(action: openFiles) {
                        Label("App 内目录", systemImage: "tray.full")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MusicTheme.accent)
                }

                HStack(spacing: 12) {
                    Picker("媒体类型", selection: $filter) {
                        ForEach(DesktopLibraryFilter.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: filterControlWidth)

                    Button {
                        if let first = tracks.first {
                            play(first)
                        }
                    } label: {
                        Label("播放", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(MusicTheme.accentGradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(QuietPressButtonStyle())
                    .disabled(tracks.isEmpty)

                    Button(action: openImporter) {
                        Label("批量导入", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MusicTheme.accent)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(
                                MusicTheme.accentSoft,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                    }
                    .buttonStyle(QuietPressButtonStyle())
                    .help("可一次选择多首歌曲或多个媒体文件")
                    Menu {
                        Picker("排序字段", selection: $settings.sort) {
                            ForEach(LibrarySort.allCases) { sort in
                                Label(sort.title, systemImage: sort.systemImage).tag(sort)
                            }
                        }
                        Divider()
                        Button {
                            settings.sortAscending.toggle()
                        } label: {
                            Label(settings.sortAscending ? "升序" : "降序", systemImage: settings.sortAscending ? "arrow.up" : "arrow.down")
                        }
                    } label: {
                        Label("排序", systemImage: "arrow.up.arrow.down")
                    }
                    .buttonStyle(.borderless)
                    Button(selectionMode ? "完成" : "选择") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectionMode.toggle()
                            if !selectionMode { selectedIDs.removeAll() }
                        }
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                }
            }
            .frame(maxWidth: QuietLayout.maximumContentWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, contentPadding)
            .padding(.bottom, 18)
            .animation(QuietMotion.quick, value: tracks.count)

            trackList
            if !selectedIDs.isEmpty {
                HStack {
                    Text("已选 \(selectedIDs.count) 项").font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("加入歌单") { batchSheet = .playlist }
                    Button("批量修改") { batchSheet = .metadata }
                    Button("删除", role: .destructive) { confirmsBatchDelete = true }
                }
                .frame(maxWidth: QuietLayout.maximumContentWidth)
                .padding(.horizontal, contentPadding)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(.bar)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $batchSheet) { sheet in
            switch sheet {
            case .playlist:
                BatchPlaylistPickerView(trackIDs: selectedIDs, library: library) {
                    selectedIDs.removeAll(); selectionMode = false
                }
            case .metadata:
                MetadataEditorView(trackIDs: selectedIDs, library: library)
            }
        }
        .alert("删除所选媒体？", isPresented: $confirmsBatchDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                for id in selectedIDs { player.prepareForDeletion(trackID: id) }
                library.delete(trackIDs: selectedIDs)
                selectedIDs.removeAll(); selectionMode = false
            }
        } message: {
            Text("将删除 \(selectedIDs.count) 个媒体及不再使用的关联资源。")
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索歌曲、歌手或专辑", text: $searchText)
                .textFieldStyle(.plain)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 15)
        .frame(width: searchControlWidth)
        .frame(height: 42)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(MusicTheme.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(MusicTheme.searchGradient, lineWidth: 1)
                }
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, contentPadding)
        .padding(.top, 20)
        .padding(.bottom, 20)
    }

    private var libraryTitle: String {
        switch filter {
        case .audio: "本地音乐"
        case .video: "本地 MV"
        }
    }

    private var trackList: some View {
        ZStack {
            List {
                tableHeader
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    DesktopTrackRow(
                        index: index + 1,
                        track: track,
                        albumColumnWidth: albumColumnWidth,
                        isActive: player.currentTrack?.id == track.id,
                        play: {
                            if selectionMode {
                                if !selectedIDs.insert(track.id).inserted { selectedIDs.remove(track.id) }
                            } else {
                                play(track)
                            }
                        },
                        showActions: { showActions(track) },
                        isExtracting: extractingTrackID == track.id,
                        extractAudio: { extractAudio(from: track) },
                        requestDelete: { trackPendingDeletion = track },
                        selectionMode: selectionMode,
                        isSelected: selectedIDs.contains(track.id),
                        toggleSelection: {
                            if !selectedIDs.insert(track.id).inserted { selectedIDs.remove(track.id) }
                        }
                    )
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .contentMargins(.horizontal, contentPadding, for: .scrollContent)
            .contentMargins(.bottom, 12, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 1)

            if tracks.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "曲库是空的" : "没有搜索结果",
                    systemImage: "music.note",
                    description: Text(
                        searchText.isEmpty
                            ? "导入本地音乐或 MV 后会显示在这里。"
                            : "换一个关键词试试。"
                    )
                )
                .background(MusicTheme.canvas)
            }
        }
        .frame(maxWidth: QuietLayout.maximumContentWidth)
        .frame(maxWidth: .infinity)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .fullScreenCover(item: $selectedVideo) { track in
            MVPlayerView(track: track, library: library, musicPlayer: player)
        }
        .alert(
            "删除这个媒体？",
            isPresented: deleteAlertIsPresented,
            presenting: trackPendingDeletion
        ) { track in
            Button("取消", role: .cancel) {
                trackPendingDeletion = nil
            }
            Button("删除", role: .destructive) {
                player.prepareForDeletion(trackID: track.id)
                library.delete(track)
                trackPendingDeletion = nil
            }
        } message: { track in
            Text("《\(track.title)》及其本地文件将被删除，此操作无法撤销。")
        }
    }

    private var deleteAlertIsPresented: Binding<Bool> {
        Binding(
            get: { trackPendingDeletion != nil },
            set: { if !$0 { trackPendingDeletion = nil } }
        )
    }

    private func play(_ track: Track) {
        if track.kind == .video {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) {
                selectedVideo = track
            }
        } else {
            player.play(track, in: tracks.filter { $0.kind == .audio })
        }
    }

    private func extractAudio(from track: Track) {
        guard track.kind == .video, extractingTrackID == nil else { return }
        extractingTrackID = track.id
        Task { @MainActor in
            defer { extractingTrackID = nil }
            do {
                let result = try await AudioExtractor.extract(
                    from: Storage.mediaURL(for: track)
                )
                defer { try? FileManager.default.removeItem(at: result.url) }
                let extractedTrack = try await library.addExtractedAudio(
                    url: result.url,
                    from: track
                )
                let quality = result.preservedOriginalTrack
                    ? "原音轨无损封装"
                    : "高质量 M4A"
                library.importMessage = "《\(extractedTrack.title)》已提取（\(quality)）"
            } catch is CancellationError {
                return
            } catch {
                library.importMessage = "音频提取失败：\(error.localizedDescription)"
            }
        }
    }

    private var tableHeader: some View {
        HStack(spacing: 12) {
            Text("#").frame(width: 30)
            Text("标题").frame(maxWidth: .infinity, alignment: .leading)
            Text(filter == .video ? "时长" : "专辑")
                .frame(width: albumColumnWidth, alignment: .leading)
            Text("播放次数").frame(width: 90, alignment: .leading)
            Text("添加时间").frame(width: 100, alignment: .leading)
            Color.clear.frame(width: 34)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(MusicTheme.surface.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private enum DesktopBatchSheet: String, Identifiable {
    case playlist
    case metadata
    var id: String { rawValue }
}

private enum DesktopLibraryFilter: String, CaseIterable, Identifiable {
    case audio
    case video
    var id: String { rawValue }
    var title: String {
        switch self {
        case .audio: "音乐"
        case .video: "MV"
        }
    }
}

private struct DesktopTrackRow: View {
    @EnvironmentObject private var library: MusicLibrary
    let index: Int
    let track: Track
    let albumColumnWidth: CGFloat
    let isActive: Bool
    let play: () -> Void
    let showActions: () -> Void
    let isExtracting: Bool
    let extractAudio: () -> Void
    let requestDelete: () -> Void
    let selectionMode: Bool
    let isSelected: Bool
    let toggleSelection: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if selectionMode {
                Button(action: toggleSelection) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? MusicTheme.accent : .secondary)
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
            Text(String(format: "%02d", index))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 30)
            Button(action: selectionMode ? toggleSelection : play) {
                trackCell
            }
            .buttonStyle(QuietPressButtonStyle(pressedScale: 0.99))
            .frame(maxWidth: .infinity)
            .accessibilityHint(selectionMode ? "切换选择" : "播放")

            Text(
                track.kind == .video
                    ? track.duration.playbackTime
                    : (track.album.isEmpty ? "未知专辑" : track.album)
            )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: albumColumnWidth, alignment: .leading)
            Text("\(track.playCount) 次")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            Text(track.dateAdded.formatted(date: .numeric, time: .omitted))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .leading)
            Button(action: showActions) {
                Image(systemName: "ellipsis")
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(height: 62)
        .background(
            isActive ? Color.primary.opacity(0.045) : Color.clear,
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay(alignment: .leading) {
            if isActive {
                Capsule()
                    .fill(MusicTheme.accent)
                    .frame(width: 3, height: 30)
                    .padding(.leading, 2)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .hoverEffect(.highlight)
        .contextMenu {
            Button(action: play) {
                Label("播放", systemImage: "play.fill")
            }
            if track.kind == .audio {
                Button { library.toggleFavorite(trackID: track.id) } label: {
                    Label(track.isFavorite ? "取消喜欢" : "喜欢", systemImage: track.isFavorite ? "heart.slash" : "heart")
                }
            }
            if track.kind == .video {
                Button(action: extractAudio) {
                    Label(isExtracting ? "正在提取音频…" : "提取音频", systemImage: "waveform")
                }
                .disabled(isExtracting)
            }
            if !library.playlists.isEmpty {
                Menu {
                    ForEach(library.playlists) { playlist in
                        Button(playlist.name) {
                            library.add(trackID: track.id, to: playlist.id)
                        }
                    }
                } label: {
                    Label("添加到歌单", systemImage: "text.badge.plus")
                }
            }
            Divider()
            Button(action: showActions) {
                Label("上传封面、歌词与更多操作", systemImage: "ellipsis.circle")
            }
            Divider()
            Button(role: .destructive, action: requestDelete) {
                Label("删除", systemImage: "trash")
            }
        }
        .animation(QuietMotion.quick, value: isActive)
    }

    private var trackCell: some View {
        HStack(spacing: 12) {
            if track.kind == .video {
                VideoFirstFrameView(track: track)
                    .frame(width: 76, height: 44)
                    .fixedSize()
            } else {
                ArtworkView(track: track, cornerRadius: 9)
                    .frame(width: 48, height: 48)
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isActive ? MusicTheme.accent : Color.primary)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
        }
    }
}

private struct DesktopPlayerBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var player: PlayerController
    let openPlayer: () -> Void
    @State private var draggedTime: Double?

    var body: some View {
        HStack(spacing: 20) {
            nowPlaying
                .frame(maxWidth: .infinity, alignment: .leading)
            controls
                .frame(width: 330)
            HStack(spacing: 12) {
                Menu {
                    ForEach(PlaybackMode.allCases, id: \.self) { mode in
                        Button {
                            player.setPlaybackMode(mode)
                        } label: {
                            Label(
                                mode.title,
                                systemImage: mode == player.playbackMode ? "checkmark" : mode.systemImage
                            )
                        }
                    }
                } label: {
                    Label(player.playbackMode.title, systemImage: player.playbackMode.systemImage)
                }
                .buttonStyle(.plain)
                .contentTransition(.symbolEffect(.replace))
                .help("切换播放模式")
                Button(action: openPlayer) {
                    Label("歌词", systemImage: "quote.bubble")
                }
                .buttonStyle(.plain)
                Button(action: { player.skipBackward() }) {
                    Image(systemName: "gobackward.15")
                }
                .buttonStyle(.plain)
                Button(action: { player.skipForward() }) {
                    Image(systemName: "goforward.15")
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 24)
        .background(.ultraThinMaterial)
        .animation(
            QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion),
            value: player.currentTrack?.id
        )
    }

    @ViewBuilder
    private var nowPlaying: some View {
        if let track = player.currentTrack {
            Button(action: openPlayer) {
                HStack(spacing: 12) {
                    ArtworkView(track: track, cornerRadius: 12)
                        .frame(width: 58, height: 58)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(QuietPressButtonStyle())
            .transition(.opacity.combined(with: .offset(x: -8)))
        } else {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(MusicTheme.surface)
                    .overlay { Image(systemName: "music.note").foregroundStyle(.secondary) }
                    .frame(width: 58, height: 58)
                Text("选择一首歌开始播放")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 26) {
                Button(action: player.playPrevious) {
                    Image(systemName: "backward.fill")
                }
                Button(action: player.togglePlayback) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 48, height: 48)
                        .background(MusicTheme.accent, in: Circle())
                        .shadow(color: MusicTheme.accent.opacity(0.24), radius: 10, y: 5)
                }
                .buttonStyle(QuietPressButtonStyle(pressedScale: 0.94))
                Button(action: player.playNext) {
                    Image(systemName: "forward.fill")
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Text(player.currentTime.playbackTime)
                Slider(
                    value: Binding(
                        get: { draggedTime ?? player.currentTime },
                        set: { draggedTime = $0 }
                    ),
                    in: 0...max(player.duration, 1),
                    onEditingChanged: { editing in
                        if !editing, let draggedTime {
                            player.seek(to: draggedTime)
                            self.draggedTime = nil
                        }
                    }
                )
                .tint(MusicTheme.accent)
                Text(player.duration.playbackTime)
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}
