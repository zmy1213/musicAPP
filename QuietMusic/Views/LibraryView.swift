import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var settings: AppSettings
    @State private var searchText = ""
    @State private var actionTrack: Track?
    @State private var selectedIDs = Set<UUID>()
    @State private var selectionMode = false
    @State private var batchSheet: LibraryBatchSheet?
    @State private var confirmsBatchDelete = false
    let openImporter: () -> Void
    let openPlayer: () -> Void

    private var filteredTracks: [Track] {
        let audio = library.tracks.filter { $0.kind == .audio }
        let filtered = searchText.isEmpty ? audio : audio.filter {
            $0.title.localizedCaseInsensitiveContains(searchText)
                || $0.artist.localizedCaseInsensitiveContains(searchText)
                || $0.album.localizedCaseInsensitiveContains(searchText)
        }
        return library.sortedTracks(filtered, by: settings.sort, ascending: settings.sortAscending)
    }

    var body: some View {
        Group {
            if filteredTracks.isEmpty && searchText.isEmpty {
                EmptyLibraryView(openImporter: openImporter)
            } else {
                List {
                    Section {
                        ForEach(filteredTracks) { track in
                            HStack(spacing: 4) {
                                if selectionMode {
                                    Image(systemName: selectedIDs.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(selectedIDs.contains(track.id) ? MusicTheme.accent : .secondary)
                                        .frame(width: 34, height: 44)
                                        .accessibilityHidden(true)
                                }
                                TrackRow(
                                    track: track,
                                    isActive: track.id == player.currentTrack?.id
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    guard !selectionMode else { return }
                                    player.play(track, in: filteredTracks)
                                    openPlayer()
                                }
                                .accessibilityHint("点击播放")

                                if !selectionMode {
                                    Button {
                                        actionTrack = track
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(track.title)的更多操作")
                                }
                            }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    guard selectionMode else { return }
                                    toggleSelection(for: track)
                                }
                                .contextMenu {
                                    Button { player.play(track, in: filteredTracks) } label: {
                                        Label("播放", systemImage: "play.fill")
                                    }
                                    Button { player.enqueueNext(track) } label: {
                                        Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
                                    }
                                    Button { library.toggleFavorite(trackID: track.id) } label: {
                                        Label(track.isFavorite ? "取消喜欢" : "喜欢", systemImage: track.isFavorite ? "heart.slash" : "heart")
                                    }
                                    Button { actionTrack = track } label: {
                                        Label("更多操作", systemImage: "ellipsis.circle")
                                    }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: !selectionMode) {
                                    Button(role: .destructive) {
                                        player.prepareForDeletion(trackID: track.id)
                                        library.delete(track)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                                .listRowSeparator(.hidden)
                        }
                    } header: {
                        Text("\(filteredTracks.count) 首歌曲")
                            .textCase(nil)
                    }
                }
                .listStyle(.plain)
                .contentMargins(.bottom, player.currentTrack == nil ? 8 : 76)
            }
        }
        .navigationTitle("我的音乐")
        .searchable(text: $searchText, prompt: "搜索歌曲、歌手或专辑")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    ListeningStatsView()
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                }
                .accessibilityLabel("听歌统计")
            }
            ToolbarItem(placement: .topBarTrailing) {
                HStack {
                    sortMenu
                    Button(selectionMode ? "完成" : "编辑") {
                        withAnimation(QuietMotion.quick) {
                            selectionMode.toggle()
                            if !selectionMode { selectedIDs.removeAll() }
                        }
                    }
                    Button(action: openImporter) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("导入音乐")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selectionMode {
                BatchActionBar(
                    count: selectedIDs.count,
                    addToPlaylist: { batchSheet = .playlist },
                    editMetadata: { batchSheet = .metadata },
                    delete: { confirmsBatchDelete = true }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(item: $actionTrack) { track in
            TrackActionsView(trackID: track.id, library: library, player: player)
        }
        .sheet(item: $batchSheet) { sheet in
            switch sheet {
            case .playlist:
                BatchPlaylistPickerView(trackIDs: selectedIDs, library: library) {
                    selectedIDs.removeAll()
                    selectionMode = false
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
                selectedIDs.removeAll()
                selectionMode = false
            }
        } message: {
            Text("将删除 \(selectedIDs.count) 个媒体及其本地文件，并清理不再使用的封面、歌词和字幕。")
        }
        .overlay {
            if library.isImporting {
                ProgressView("正在整理媒体…")
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private var sortMenu: some View {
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
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("曲库排序")
    }

    private func toggleSelection(for track: Track) {
        if !selectedIDs.insert(track.id).inserted {
            selectedIDs.remove(track.id)
        }
    }
}

private enum LibraryBatchSheet: String, Identifiable {
    case playlist
    case metadata
    var id: String { rawValue }
}

private struct BatchActionBar: View {
    let count: Int
    let addToPlaylist: () -> Void
    let editMetadata: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack {
            Text("已选 \(count) 项")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Button(action: addToPlaylist) { Image(systemName: "text.badge.plus") }
                .accessibilityLabel("加入歌单")
                .disabled(count == 0)
            Button(action: editMetadata) { Image(systemName: "pencil") }
                .accessibilityLabel("批量修改")
                .disabled(count == 0)
            Button(role: .destructive, action: delete) { Image(systemName: "trash") }
                .accessibilityLabel("删除所选")
                .disabled(count == 0)
        }
        .font(.body.weight(.semibold))
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(.regularMaterial)
    }
}

private struct EmptyLibraryView: View {
    let openImporter: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("曲库还是空的", systemImage: "music.note")
        } description: {
            Text("从“文件”App 导入音频、MV、同名 LRC 歌词或封面。所有内容只保存在本机。")
        } actions: {
            Button("选择媒体文件", action: openImporter)
                .buttonStyle(.borderedProminent)
                .tint(.primary)
        }
    }
}
