import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct TrackActionsView: View {
    @Environment(\.dismiss) private var dismiss
    let trackID: UUID
    @ObservedObject var library: MusicLibrary
    @ObservedObject var player: PlayerController
    @State private var importer: TrackImporter = .artwork
    @State private var isImporterPresented = false
    @State private var selectedArtworkItem: PhotosPickerItem?
    @State private var isUpdatingArtwork = false
    @State private var importFeedback: ImportFeedback?
    @State private var showsCreatePlaylist = false
    @State private var showsDeleteConfirmation = false
    @State private var showsMetadataEditor = false
    @State private var showsLyricsEditor = false
    @State private var playlistName = ""
    @State private var linkedVideo: Track?
    @StateObject private var lyricsModelDownload = LyricsModelDownloadProgress.shared
    @StateObject private var lyricsGeneration = LyricsGenerationProgress.shared
    @StateObject private var lyricsCoordinator = LyricsGenerationCoordinator.shared

    private var track: Track? {
        library.track(withID: trackID)
    }

    var body: some View {
        NavigationStack {
            List {
                if let track {
                    Section {
                        HStack(spacing: 14) {
                            ArtworkView(track: track, cornerRadius: 14)
                                .frame(width: 74, height: 74)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(track.title)
                                    .font(.headline)
                                Text(track.artist)
                                    .foregroundStyle(.secondary)
                                Text("已播放 \(track.playCount) 次")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 5)
                    }

                    Section("播放与整理") {
                        if track.kind == .audio {
                            Button {
                                player.enqueueNext(track)
                                library.importMessage = "《\(track.title)》将在下一首播放"
                            } label: {
                                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
                            }
                            if let video = library.linkedVideo(for: track) {
                                Button { linkedVideo = video } label: {
                                    Label("播放关联 MV", systemImage: "play.rectangle.fill")
                                }
                            }
                        }
                        Button {
                            library.toggleFavorite(trackID: track.id)
                        } label: {
                            Label(
                                track.isFavorite ? "取消喜欢" : "加入我喜欢的音乐",
                                systemImage: track.isFavorite ? "heart.slash" : "heart"
                            )
                        }
                        Button { showsMetadataEditor = true } label: {
                            Label("编辑标题、歌手和专辑", systemImage: "pencil")
                        }
                        NavigationLink {
                            MediaInfoView(track: track)
                        } label: {
                            Label("查看媒体信息", systemImage: "info.circle")
                        }
                    }

                    Section("歌单") {
                        ForEach(library.playlists) { playlist in
                            Button {
                                library.add(trackID: track.id, to: playlist.id)
                            } label: {
                                Label(playlist.name, systemImage: "text.badge.plus")
                            }
                        }
                        Button {
                            showsCreatePlaylist = true
                        } label: {
                            Label("新建歌单", systemImage: "plus")
                        }
                    }

                    Section("封面与歌词") {
                        PhotosPicker(selection: $selectedArtworkItem, matching: .images) {
                            Label("从照片选择封面", systemImage: "photo.on.rectangle")
                        }
                        .disabled(isUpdatingArtwork)

                        Button {
                            importer = .artwork
                            importFeedback = nil
                            isImporterPresented = true
                        } label: {
                            Label("从文件选择封面", systemImage: "folder.badge.plus")
                        }
                        .disabled(isUpdatingArtwork)

                        Button {
                            importer = .lyrics
                            importFeedback = nil
                            isImporterPresented = true
                        } label: {
                            Label("上传或更换 LRC 歌词", systemImage: "quote.bubble")
                        }

                        if track.kind == .audio {
                            Button {
                                lyricsCoordinator.start(track: track, library: library, player: player)
                            } label: {
                                Label(
                                    lyricsButtonTitle(for: track),
                                    systemImage: "waveform.badge.mic"
                                )
                            }
                            .disabled(lyricsCoordinator.isRunning || lyricsModelDownload.isDownloading)

                            Button { showsLyricsEditor = true } label: {
                                Label("编辑歌词与时间偏移", systemImage: "text.badge.checkmark")
                            }
                        } else {
                            Button {
                                importer = .subtitle
                                importFeedback = nil
                                isImporterPresented = true
                            } label: {
                                Label("导入 MV 字幕（SRT / VTT）", systemImage: "captions.bubble")
                            }
                        }

                        if isUpdatingArtwork {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在更新封面…")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else if lyricsCoordinator.activeTrackID == track.id && lyricsModelDownload.isDownloading {
                            LyricsModelDownloadStatusView(progress: lyricsModelDownload)
                        } else if lyricsCoordinator.activeTrackID == track.id && lyricsCoordinator.isRunning {
                            LyricsGenerationStatusView(progress: lyricsGeneration)
                        } else if lyricsCoordinator.activeTrackID == track.id, let message = lyricsCoordinator.message {
                            Label(message, systemImage: message.hasPrefix("AI 歌词失败") ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(message.hasPrefix("AI 歌词失败") ? .red : .green)
                        } else if let importFeedback {
                            Label(importFeedback.message, systemImage: importFeedback.icon)
                                .font(.caption)
                                .foregroundStyle(importFeedback.color)
                        }
                    }

                    Section("文件") {
                        NavigationLink {
                            MediaFileLocationView(track: track)
                        } label: {
                            Label("查看 App 内媒体副本", systemImage: "tray.full")
                        }
                    }

                    Section {
                        Button(role: .destructive) {
                            showsDeleteConfirmation = true
                        } label: {
                            Label("删除本地媒体", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle("歌曲操作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: importer.allowedTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                guard let url = urls.first else { return }
                do {
                    switch importer {
                    case .artwork:
                        isUpdatingArtwork = true
                        defer { isUpdatingArtwork = false }
                        try library.replaceArtwork(for: trackID, from: url)
                        importFeedback = .success("封面已更新")
                    case .lyrics:
                        try library.replaceLyrics(for: trackID, from: url)
                        importFeedback = .success("歌词已更新")
                    case .subtitle:
                        try library.replaceSubtitle(for: trackID, from: url)
                        importFeedback = .success("MV 字幕已更新")
                    }
                    player.refreshCurrentTrack()
                } catch {
                    importFeedback = .failure(error.localizedDescription)
                }
            case let .failure(error):
                let nsError = error as NSError
                guard nsError.code != NSUserCancelledError else { return }
                importFeedback = .failure("文件选择失败，请改用“从照片选择封面”")
            }
        }
        .fullScreenCover(item: $linkedVideo) { video in
            MVPlayerView(track: video, library: library, musicPlayer: player)
        }
        .onChange(of: selectedArtworkItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                isUpdatingArtwork = true
                importFeedback = nil
                defer {
                    isUpdatingArtwork = false
                    selectedArtworkItem = nil
                }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw ArtworkSelectionError.unreadableImage
                    }
                    try library.replaceArtwork(for: trackID, with: data)
                    player.refreshCurrentTrack()
                    importFeedback = .success("封面已更新")
                } catch is CancellationError {
                    return
                } catch {
                    importFeedback = .failure(error.localizedDescription)
                }
            }
        }
        .sheet(isPresented: $showsMetadataEditor) {
            MetadataEditorView(trackIDs: Set([trackID]), library: library)
        }
        .sheet(isPresented: $showsLyricsEditor) {
            LyricsEditorView(library: library, player: player, trackID: trackID)
        }
        .alert("新建歌单", isPresented: $showsCreatePlaylist) {
            TextField("歌单名称", text: $playlistName)
            Button("取消", role: .cancel) {
                playlistName = ""
            }
            Button("创建") {
                if let playlist = library.createPlaylist(named: playlistName) {
                    library.add(trackID: trackID, to: playlist.id)
                }
                playlistName = ""
            }
        } message: {
            Text("创建后会自动把这首歌加入歌单。")
        }
        .alert("删除这个媒体？", isPresented: $showsDeleteConfirmation) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                guard let track else { return }
                player.prepareForDeletion(trackID: track.id)
                library.delete(track)
                dismiss()
            }
        } message: {
            if let track {
                Text("《\(track.title)》及其本地文件将被删除，此操作无法撤销。")
            }
        }
    }

    private func lyricsButtonTitle(for track: Track) -> String {
        if lyricsCoordinator.isRunning {
            if lyricsCoordinator.activeTrackID == track.id {
                return lyricsCoordinator.isInstallingModel ? "正在下载模型并生成歌词…" : "正在后台生成 AI 歌词…"
            }
            return "另一首歌曲正在生成歌词…"
        }
        if lyricsModelDownload.isDownloading {
            return "正在下载 AI 歌词模型…"
        }
        return LocalLyricsGenerator.isOnDeviceModelInstalled
            ? "AI 生成歌词"
            : "安装并生成 AI 歌词（约 1.2 GB）"
    }
}

private struct LyricsGenerationStatusView: View {
    @ObservedObject var progress: LyricsGenerationProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.badge.mic")
                    .foregroundStyle(.tint)
                Text(progress.title)
                    .font(.caption.weight(.medium))
                Spacer(minLength: 0)
                if let fraction = progress.fractionCompleted {
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            if let fraction = progress.fractionCompleted {
                ProgressView(value: fraction)
                    .tint(.accentColor)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Text(progress.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private struct LyricsModelDownloadStatusView: View {
    @ObservedObject var progress: LyricsModelDownloadProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.tint)
                Text(progress.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let fraction = progress.fractionCompleted {
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            if let fraction = progress.fractionCompleted {
                ProgressView(value: fraction)
                    .tint(.accentColor)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Text(progress.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private enum ImportFeedback {
    case success(String)
    case failure(String)

    var message: String {
        switch self {
        case let .success(message), let .failure(message): message
        }
    }

    var icon: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .failure: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .success: .green
        case .failure: .red
        }
    }
}

private enum ArtworkSelectionError: LocalizedError {
    case unreadableImage

    var errorDescription: String? {
        "无法读取这张图片，请换一张 JPG、PNG 或 HEIC 图片"
    }
}

private enum TrackImporter {
    case artwork
    case lyrics
    case subtitle

    var allowedTypes: [UTType] {
        switch self {
        case .artwork:
            [.image]
        case .lyrics:
            [.lrcLyrics, .plainText]
        case .subtitle:
            [.srtSubtitle, .vttSubtitle, .plainText]
        }
    }
}

extension UTType {
    static var lrcLyrics: UTType {
        UTType(filenameExtension: "lrc", conformingTo: .plainText) ?? .plainText
    }

    static var srtSubtitle: UTType {
        UTType(filenameExtension: "srt", conformingTo: .plainText) ?? .plainText
    }

    static var vttSubtitle: UTType {
        UTType(filenameExtension: "vtt", conformingTo: .plainText) ?? .plainText
    }
}
