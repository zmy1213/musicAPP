import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct LibraryBrowserView: View {
    @EnvironmentObject private var library: MusicLibrary

    var body: some View {
        List {
            Section("常用") {
                NavigationLink {
                    TrackCollectionView(title: "我喜欢的音乐", source: .favorites)
                } label: {
                    Label("我喜欢的音乐", systemImage: "heart.fill")
                }
                NavigationLink {
                    TrackCollectionView(title: "最近播放", source: .recentAudio)
                } label: {
                    Label("最近播放", systemImage: "clock")
                }
                NavigationLink {
                    TrackCollectionView(title: "最近观看", source: .recentVideo)
                } label: {
                    Label("最近观看的 MV", systemImage: "play.rectangle")
                }
            }

            Section("分类") {
                NavigationLink {
                    MediaCategoryView(mode: .artist)
                } label: {
                    Label("歌手", systemImage: "person.2")
                }
                NavigationLink {
                    MediaCategoryView(mode: .album)
                } label: {
                    Label("专辑", systemImage: "square.stack")
                }
            }

            Section("曲库维护") {
                NavigationLink {
                    DuplicateManagerView()
                } label: {
                    LabeledContent {
                        Text("\(library.duplicateGroups.count)")
                            .foregroundStyle(.secondary)
                    } label: {
                        Label("重复歌曲管理", systemImage: "doc.on.doc")
                    }
                }
                NavigationLink {
                    MissingMediaView()
                } label: {
                    LabeledContent {
                        Text("\(library.missingTracks.count)")
                            .foregroundStyle(library.missingTracks.isEmpty ? Color.secondary : Color.red)
                    } label: {
                        Label("损坏与缺失文件", systemImage: "exclamationmark.folder")
                    }
                }
                Button {
                    library.cleanupUnreferencedAssets()
                    library.importMessage = "未使用的封面、歌词和字幕已清理"
                } label: {
                    Label("清理无引用资源", systemImage: "sparkles")
                }
            }
        }
        .navigationTitle("浏览与整理")
    }
}

private enum TrackCollectionSource {
    case favorites
    case recentAudio
    case recentVideo
}

private struct TrackCollectionView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var settings: AppSettings
    let title: String
    let source: TrackCollectionSource
    @State private var searchText = ""
    @State private var selectedVideo: Track?

    private var tracks: [Track] {
        let values: [Track]
        switch source {
        case .favorites: values = library.favoriteTracks
        case .recentAudio: values = library.recentlyPlayedTracks
        case .recentVideo: values = library.recentlyWatchedVideos
        }
        let filtered = searchText.isEmpty ? values : values.filter {
            $0.title.localizedCaseInsensitiveContains(searchText)
                || $0.artist.localizedCaseInsensitiveContains(searchText)
                || $0.album.localizedCaseInsensitiveContains(searchText)
        }
        return library.sortedTracks(filtered, by: settings.sort, ascending: settings.sortAscending)
    }

    var body: some View {
        List(tracks) { track in
            Button {
                if track.kind == .audio {
                    player.play(track, in: tracks)
                } else {
                    selectedVideo = track
                }
            } label: {
                TrackRow(track: track, isActive: player.currentTrack?.id == track.id)
            }
            .buttonStyle(.plain)
            .contextMenu {
                if track.kind == .audio {
                    Button { player.enqueueNext(track) } label: {
                        Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                }
                Button { library.toggleFavorite(trackID: track.id) } label: {
                    Label(track.isFavorite ? "取消喜欢" : "喜欢", systemImage: track.isFavorite ? "heart.slash" : "heart")
                }
            }
        }
        .overlay {
            if tracks.isEmpty {
                ContentUnavailableView("没有内容", systemImage: "music.note", description: Text("播放或收藏媒体后会显示在这里。"))
            }
        }
        .navigationTitle(title)
        .searchable(text: $searchText, prompt: "搜索歌曲、歌手或专辑")
        .fullScreenCover(item: $selectedVideo) { track in
            MVPlayerView(track: track, library: library, musicPlayer: player)
        }
    }
}

private enum MediaCategoryMode {
    case artist
    case album
}

private struct MediaCategoryGroup: Identifiable {
    let name: String
    let tracks: [Track]
    var id: String { name }
}

private struct MediaCategoryView: View {
    @EnvironmentObject private var library: MusicLibrary
    let mode: MediaCategoryMode
    @State private var searchText = ""

    private var groups: [MediaCategoryGroup] {
        let audio = library.tracks.filter { $0.kind == .audio }
        let grouped = Dictionary(grouping: audio) { track in
            switch mode {
            case .artist: track.artist.isEmpty ? "未知艺术家" : track.artist
            case .album: track.album.isEmpty ? "未知专辑" : track.album
            }
        }
        return grouped
            .filter { searchText.isEmpty || $0.key.localizedCaseInsensitiveContains(searchText) }
            .map { MediaCategoryGroup(name: $0.key, tracks: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List(groups) { group in
            NavigationLink {
                CategoryTracksView(title: group.name, tracks: group.tracks)
            } label: {
                HStack(spacing: 12) {
                    if let first = group.tracks.first {
                        ArtworkView(track: first, cornerRadius: 9)
                            .frame(width: 48, height: 48)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.name).font(.headline)
                        Text("\(group.tracks.count) 首歌曲")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(mode == .artist ? "歌手" : "专辑")
        .searchable(text: $searchText, prompt: mode == .artist ? "搜索歌手" : "搜索专辑")
    }
}

private struct CategoryTracksView: View {
    @EnvironmentObject private var player: PlayerController
    let title: String
    let tracks: [Track]

    var body: some View {
        List(tracks) { track in
            Button { player.play(track, in: tracks) } label: {
                TrackRow(track: track, isActive: player.currentTrack?.id == track.id)
            }
            .buttonStyle(.plain)
        }
        .navigationTitle(title)
    }
}

struct MetadataEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var library: MusicLibrary
    let trackIDs: Set<UUID>
    @State private var title: String
    @State private var artist: String
    @State private var album: String

    init(trackIDs: Set<UUID>, library: MusicLibrary) {
        self.trackIDs = trackIDs
        self.library = library
        let first = library.tracks.first { trackIDs.contains($0.id) }
        _title = State(initialValue: trackIDs.count == 1 ? first?.title ?? "" : "")
        _artist = State(initialValue: trackIDs.count == 1 ? first?.artist ?? "" : "")
        _album = State(initialValue: trackIDs.count == 1 ? first?.album ?? "" : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if trackIDs.count > 1 {
                    Text("正在批量修改 \(trackIDs.count) 个媒体；留空的字段不会被更改。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                TextField("标题", text: $title)
                    .disabled(trackIDs.count > 1)
                TextField("歌手", text: $artist)
                TextField("专辑", text: $album)
            }
            .navigationTitle(trackIDs.count > 1 ? "批量修改信息" : "编辑歌曲信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        library.updateMetadata(
                            trackIDs: trackIDs,
                            title: trackIDs.count == 1 ? title : nil,
                            artist: artist.isEmpty ? nil : artist,
                            album: album.isEmpty && trackIDs.count > 1 ? nil : album
                        )
                        dismiss()
                    }
                }
            }
        }
    }
}

struct BatchPlaylistPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let trackIDs: Set<UUID>
    @ObservedObject var library: MusicLibrary
    let completion: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if library.playlists.isEmpty {
                    ContentUnavailableView(
                        "还没有歌单",
                        systemImage: "music.note.house",
                        description: Text("请先在歌单页面创建歌单。")
                    )
                } else {
                    ForEach(library.playlists) { playlist in
                        Button {
                            library.add(trackIDs: trackIDs, to: playlist.id)
                            completion()
                            dismiss()
                        } label: {
                            Label(playlist.name, systemImage: "music.note.list")
                        }
                    }
                }
            }
            .navigationTitle("加入歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

struct QueueView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player: PlayerController

    var body: some View {
        NavigationStack {
            List {
                Section("播放输出") {
                    HStack(spacing: 12) {
                        Image(systemName: "speaker.wave.2")
                        Slider(
                            value: Binding(
                                get: { Double(player.volume) },
                                set: { player.setVolume(Float($0)) }
                            ),
                            in: 0...1
                        )
                        AirPlayRouteButton()
                            .frame(width: 34, height: 34)
                    }
                }

                Section("睡眠定时") {
                    Menu {
                        ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                            Button("\(minutes) 分钟") { player.startSleepTimer(minutes: minutes) }
                        }
                        if player.sleepTimerEndDate != nil {
                            Button("取消定时", role: .destructive) { player.cancelSleepTimer() }
                        }
                    } label: {
                        LabeledContent("停止播放时间") {
                            Text(player.sleepTimerEndDate?.formatted(date: .omitted, time: .shortened) ?? "未设置")
                        }
                    }
                }

                Section("播放队列") {
                    if player.queue.isEmpty {
                        Text("播放歌曲或使用“下一首播放”后，队列会显示在这里。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(player.queue) { track in
                            HStack(spacing: 12) {
                                ArtworkView(track: track, cornerRadius: 8)
                                    .frame(width: 42, height: 42)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title).lineLimit(1)
                                    Text(track.artist).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if track.id == player.currentTrack?.id {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .foregroundStyle(MusicTheme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { player.play(track, in: player.queue) }
                        }
                        .onDelete(perform: player.removeFromQueue)
                        .onMove(perform: player.moveQueue)
                    }
                }
            }
            .navigationTitle("播放队列")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    EditButton()
                    if !player.queue.isEmpty {
                        Button("清空", role: .destructive) { player.clearQueue() }
                    }
                }
            }
        }
    }
}

struct AirPlayRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .label
        view.activeTintColor = UIColor(MusicTheme.accent)
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct LyricsEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var library: MusicLibrary
    @ObservedObject var player: PlayerController
    let trackID: UUID
    @State private var text = ""
    @State private var offset: Double = 0
    @State private var errorMessage: String?

    private var track: Track? { library.track(withID: trackID) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack {
                    Text("歌词时间偏移")
                    Spacer()
                    Stepper("\(offset, specifier: "%+.1f") 秒", value: $offset, in: -10...10, step: 0.1)
                        .labelsHidden()
                    Text("\(offset, specifier: "%+.1f") 秒")
                        .font(.body.monospacedDigit())
                        .frame(width: 72)
                }
                .padding(.horizontal)

                TextEditor(text: $text)
                    .font(.body.monospaced())
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)

                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(.vertical)
            .navigationTitle("编辑 LRC 歌词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        offset = track?.lyricsOffset ?? 0
        if let track, let url = Storage.lyricsURL(for: track) {
            text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
    }

    private func save() {
        do {
            try library.saveLyricsText(text, for: trackID)
            library.setLyricsOffset(offset, for: trackID)
            player.refreshCurrentTrack()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct MediaInfoView: View {
    let track: Track
    @State private var info: MediaTechnicalInfo?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if let info {
                Section("文件") {
                    LabeledContent("文件名", value: track.mediaFilename)
                    LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: info.fileSize, countStyle: .file))
                    LabeledContent("时长", value: info.duration.playbackTime)
                }
                if track.kind == .video {
                    Section("视频") {
                        if let value = info.resolution { LabeledContent("分辨率", value: value) }
                        if let value = info.frameRate { LabeledContent("帧率", value: String(format: "%.2f fps", value)) }
                        if let value = info.videoCodec { LabeledContent("编码", value: value) }
                    }
                }
                Section("音频") {
                    if let value = info.audioCodec { LabeledContent("编码", value: value) }
                    if let value = info.audioBitrate { LabeledContent("码率", value: "\(value) kbps") }
                    if let value = info.sampleRate { LabeledContent("采样率", value: "\(Int(value)) Hz") }
                    if let value = info.channelCount { LabeledContent("声道", value: "\(value)") }
                }
            } else if let errorMessage {
                ContentUnavailableView("无法读取媒体信息", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
            } else {
                ProgressView("正在读取媒体信息…")
            }
        }
        .navigationTitle("媒体信息")
        .task {
            do { info = try await MediaInspector.inspect(track: track) }
            catch { errorMessage = error.localizedDescription }
        }
    }
}

private struct DuplicateManagerView: View {
    @EnvironmentObject private var library: MusicLibrary

    var body: some View {
        List {
            if library.duplicateGroups.isEmpty {
                ContentUnavailableView("没有发现重复项", systemImage: "checkmark.circle", description: Text("同标题且时长接近的不同版本会显示在这里。"))
            } else {
                ForEach(library.duplicateGroups) { group in
                    Section(group.tracks.first?.title ?? "重复媒体") {
                        ForEach(group.tracks) { track in
                            HStack(spacing: 12) {
                                ArtworkView(track: track, cornerRadius: 8).frame(width: 46, height: 46)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(track.mediaFilename).font(.caption.monospaced()).lineLimit(1)
                                    Text("\(track.duration.playbackTime) · \(fileSize(track))")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("保留此版本") { library.keepOnly(trackID: track.id, in: group) }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("重复歌曲")
    }

    private func fileSize(_ track: Track) -> String {
        let size = Int64((try? Storage.mediaURL(for: track).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

private struct MissingMediaView: View {
    @EnvironmentObject private var library: MusicLibrary
    @State private var selectedTrack: Track?
    @State private var isImporterPresented = false

    var body: some View {
        List {
            if library.missingTracks.isEmpty {
                ContentUnavailableView("文件完整", systemImage: "checkmark.circle", description: Text("曲库中的媒体文件均可访问。"))
            } else {
                ForEach(library.missingTracks) { track in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(track.title)
                            Text(track.mediaFilename).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("重新关联") {
                            selectedTrack = track
                            isImporterPresented = true
                        }
                    }
                }
            }
        }
        .navigationTitle("文件修复")
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.audio, .movie],
            allowsMultipleSelection: false
        ) { result in
            guard
                case let .success(urls) = result,
                let url = urls.first,
                let selectedTrack
            else { return }
            Task {
                try? await library.relink(trackID: selectedTrack.id, to: url)
                self.selectedTrack = nil
            }
        }
    }
}
