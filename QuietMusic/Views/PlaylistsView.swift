import PhotosUI
import SwiftUI
import UIKit

struct PlaylistsView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @State private var sheet: PlaylistSheet?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    ListeningStatsView()
                } label: {
                    Label("听歌统计", systemImage: "chart.bar.xaxis")
                }
            }

            Section("我的歌单") {
                if library.playlists.isEmpty {
                    ContentUnavailableView(
                        "还没有歌单",
                        systemImage: "music.note.house",
                        description: Text("点右上角“＋”创建第一个歌单。")
                    )
                } else {
                    ForEach(library.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlistID: playlist.id)
                        } label: {
                            PlaylistRow(playlist: playlist, library: library)
                        }
                        .contextMenu {
                            Button { sheet = .edit(playlist.id) } label: {
                                Label("重命名与更换封面", systemImage: "pencil")
                            }
                            Button(role: .destructive) { library.deletePlaylist(playlist) } label: {
                                Label("删除歌单", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            library.deletePlaylist(library.playlists[index])
                        }
                    }
                    .onMove(perform: library.movePlaylists)
                }
            }
        }
        .navigationTitle("歌单")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack {
                    EditButton()
                    Button {
                        sheet = .create
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建歌单")
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .create:
                NewPlaylistView(library: library)
            case let .edit(id):
                PlaylistEditorView(playlistID: id, library: library)
            }
        }
    }
}

private enum PlaylistSheet: Identifiable {
    case create
    case edit(UUID)
    var id: String {
        switch self {
        case .create: "create"
        case let .edit(id): "edit-\(id.uuidString)"
        }
    }
}

private struct PlaylistRow: View {
    let playlist: Playlist
    @ObservedObject var library: MusicLibrary

    private var firstTrack: Track? {
        library.tracks(in: playlist).first
    }

    var body: some View {
        HStack(spacing: 13) {
            if let filename = playlist.artworkFilename,
               let image = UIImage(contentsOfFile: Storage.documents
                    .appendingPathComponent(Storage.artworkFolder, isDirectory: true)
                    .appendingPathComponent(filename).path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if let firstTrack {
                ArtworkView(track: firstTrack, cornerRadius: 12)
                    .frame(width: 58, height: 58)
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "music.note")
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 58, height: 58)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name)
                    .font(.headline)
                Text("\(library.tracks(in: playlist).count) 首歌曲")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct PlaylistEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let playlistID: UUID
    @ObservedObject var library: MusicLibrary
    @State private var name = ""
    @State private var artworkItem: PhotosPickerItem?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("歌单名称", text: $name)
                PhotosPicker(selection: $artworkItem, matching: .images) {
                    Label("选择歌单封面", systemImage: "photo")
                }
                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("编辑歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        library.renamePlaylist(playlistID, to: name)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                name = library.playlists.first { $0.id == playlistID }?.name ?? ""
            }
            .onChange(of: artworkItem) { _, item in
                guard let item else { return }
                Task { @MainActor in
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else {
                            throw PlaylistArtworkError.unreadable
                        }
                        try library.replacePlaylistArtwork(for: playlistID, with: data)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    artworkItem = nil
                }
            }
        }
    }
}

private enum PlaylistArtworkError: LocalizedError {
    case unreadable
    var errorDescription: String? { "无法读取这张封面图片" }
}

private struct NewPlaylistView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var library: MusicLibrary
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("例如：通勤、学习、睡前", text: $name)
            }
            .navigationTitle("新建歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        if library.createPlaylist(named: name) != nil {
                            dismiss()
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct PlaylistDetailView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    let playlistID: UUID
    @State private var showsAddSongs = false
    @State private var showsEditor = false

    private var playlist: Playlist? {
        library.playlists.first { $0.id == playlistID }
    }

    private var tracks: [Track] {
        playlist.map { library.tracks(in: $0) } ?? []
    }

    var body: some View {
        Group {
            if tracks.isEmpty {
                ContentUnavailableView(
                    "歌单是空的",
                    systemImage: "music.note",
                    description: Text("点右上角按钮添加歌曲。")
                )
            } else {
                List {
                    ForEach(tracks) { track in
                        Button {
                            player.play(track, in: tracks)
                        } label: {
                            TrackRow(
                                track: track,
                                isActive: player.currentTrack?.id == track.id
                            )
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button(role: .destructive) {
                                library.remove(trackID: track.id, from: playlistID)
                            } label: {
                                Label("移出歌单", systemImage: "minus.circle")
                            }
                        }
                    }
                    .onMove { source, destination in
                        library.moveTracks(in: playlistID, from: source, to: destination)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(playlist?.name ?? "歌单")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack {
                    EditButton()
                    Menu {
                        Button { showsAddSongs = true } label: {
                            Label("添加歌曲", systemImage: "music.note.list")
                        }
                        Button { showsEditor = true } label: {
                            Label("重命名与更换封面", systemImage: "pencil")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(isPresented: $showsAddSongs) {
            AddSongsView(playlistID: playlistID, library: library)
        }
        .sheet(isPresented: $showsEditor) {
            PlaylistEditorView(playlistID: playlistID, library: library)
        }
    }
}

private struct AddSongsView: View {
    @Environment(\.dismiss) private var dismiss
    let playlistID: UUID
    @ObservedObject var library: MusicLibrary
    @State private var searchText = ""

    private var selectedIDs: Set<UUID> {
        Set(library.playlists.first { $0.id == playlistID }?.trackIDs ?? [])
    }

    private var filteredTracks: [Track] {
        let audioTracks = library.tracks.filter { $0.kind == .audio }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return audioTracks }
        return audioTracks.filter { track in
            track.title.localizedCaseInsensitiveContains(query)
                || track.artist.localizedCaseInsensitiveContains(query)
                || track.album.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if filteredTracks.isEmpty {
                    ContentUnavailableView(
                        searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "没有可添加的歌曲"
                            : "没有搜索结果",
                        systemImage: "magnifyingglass",
                        description: Text(
                            searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "先向曲库导入音乐，再添加到歌单。"
                                : "换一个歌曲名、歌手或专辑关键词试试。"
                        )
                    )
                } else {
                    List(filteredTracks) { track in
                        Button {
                            if selectedIDs.contains(track.id) {
                                library.remove(trackID: track.id, from: playlistID)
                            } else {
                                library.add(trackID: track.id, to: playlistID)
                            }
                        } label: {
                            HStack {
                                TrackRow(track: track, isActive: false)
                                Image(systemName: selectedIDs.contains(track.id)
                                    ? "checkmark.circle.fill"
                                    : "circle")
                                    .foregroundStyle(
                                        selectedIDs.contains(track.id)
                                            ? Color.accentColor
                                            : Color.secondary
                                    )
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("添加歌曲")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索歌曲、歌手或专辑"
            )
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
