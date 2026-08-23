import AVFoundation
import Foundation
import UIKit

@MainActor
final class MusicLibrary: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var playlists: [Playlist] = []
    @Published var isImporting = false
    @Published var importMessage: String?
    @Published private(set) var watchedFolderName: String?

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let watchedFolderBookmarkKey = "QuietMusic.watchedFolderBookmark"
    private let watchedFolderSignaturesKey = "QuietMusic.watchedFolderSignatures"

    func load() async {
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? Data(contentsOf: Storage.catalogURL) {
            tracks = (try? decoder.decode([Track].self, from: data)) ?? []
        }
        if let data = try? Data(contentsOf: Storage.playlistsURL) {
            playlists = (try? decoder.decode([Playlist].self, from: data)) ?? []
            let validIDs = Set(tracks.map(\.id))
            for index in playlists.indices {
                var seen = Set<UUID>()
                playlists[index].trackIDs = playlists[index].trackIDs.compactMap { id in
                    guard validIDs.contains(id), seen.insert(id).inserted else { return nil }
                    return id
                }
            }
        }
        if linkExistingAudioAndVideos() { try? save() }
        watchedFolderName = resolvedWatchedFolder()?.lastPathComponent
        cleanupUnreferencedAssets()
    }

    func importFiles(_ urls: [URL]) async {
        isImporting = true
        defer { isImporting = false }

        var imported = 0
        var duplicates = 0
        for url in urls {
            do {
                let ext = url.pathExtension.lowercased()
                if ext == "lrc" {
                    try attachLyrics(from: url)
                } else if ["jpg", "jpeg", "png", "heic"].contains(ext) {
                    try attachArtwork(from: url)
                } else {
                    let track = try await importMedia(from: url)
                    guard !containsDuplicate(of: track) else {
                        removeImportedFiles(for: track)
                        duplicates += 1
                        continue
                    }
                    tracks.insert(track, at: 0)
                    imported += 1
                }
            } catch {
                importMessage = "“\(url.lastPathComponent)”导入失败：\(error.localizedDescription)"
            }
        }
        try? save()
        if imported > 0 || duplicates > 0 {
            let importedText = imported > 0 ? "已导入 \(imported) 个媒体文件" : ""
            let duplicateText = duplicates > 0 ? "跳过 \(duplicates) 个重复文件" : ""
            importMessage = [importedText, duplicateText]
                .filter { !$0.isEmpty }
                .joined(separator: "，")
        }
    }

    func addExtractedAudio(url: URL, from source: Track) async throws -> Track {
        let destinationFolder = try Storage.folder(Storage.mediaFolder)
        let filename = Storage.uniqueFilename(for: url, preferredExtension: "m4a")
        let destination = destinationFolder.appendingPathComponent(filename)
        try FileManager.default.moveItem(at: url, to: destination)

        let asset = AVURLAsset(url: destination)
        let duration = try await asset.load(.duration).seconds
        var track = Track(
            title: "\(source.title) · 音频",
            artist: source.artist,
            album: source.album,
            mediaFilename: filename,
            artworkFilename: source.artworkFilename,
            lyricsFilename: source.lyricsFilename,
            duration: duration,
            kind: .audio
        )
        track.dateAdded = .now
        guard !containsDuplicate(of: track) else {
            try? FileManager.default.removeItem(at: destination)
            throw LibraryError.duplicateMedia
        }
        tracks.insert(track, at: 0)
        linkAudio(track.id, toVideo: source.id)
        try save()
        return tracks.first(where: { $0.id == track.id }) ?? track
    }

    func addDownloadedVideo(from source: URL, suggestedTitle: String) async throws -> Track {
        let track = try await importMedia(
            from: source,
            titleOverride: suggestedTitle,
            requireVideo: true
        )
        guard !containsDuplicate(of: track) else {
            removeImportedFiles(for: track)
            throw LibraryError.duplicateMedia
        }
        tracks.insert(track, at: 0)
        linkDownloadedVideo(track.id)
        try save()
        importMessage = "视频已加入本地 MV"
        return tracks.first(where: { $0.id == track.id }) ?? track
    }

    func update(_ track: Track) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        tracks[index] = track
        try? save()
    }

    func tracksForNearbySync(includeAudio: Bool, includeVideo: Bool) -> [Track] {
        var seen = Set<String>()
        return tracks.filter { track in
            let included = track.kind == .audio ? includeAudio : includeVideo
            guard included else { return false }
            let key = nearbySyncKey(for: track)
            return seen.insert(key).inserted
        }
    }

    @discardableResult
    func applyNearbySync(
        _ incoming: [Track],
        includeAudio: Bool,
        includeVideo: Bool
    ) -> (updated: Int, duplicates: Int, unmatched: Int) {
        var updated = 0
        var duplicates = 0
        var unmatched = 0
        var seen = Set<String>()

        for incomingTrack in incoming {
            let included = incomingTrack.kind == .audio ? includeAudio : includeVideo
            guard included else { continue }
            let key = nearbySyncKey(for: incomingTrack)
            guard seen.insert(key).inserted else {
                duplicates += 1
                continue
            }

            guard let index = tracks.firstIndex(where: { local in
                local.id == incomingTrack.id
                    || (
                        local.kind == incomingTrack.kind
                            && local.title.localizedCaseInsensitiveCompare(incomingTrack.title) == .orderedSame
                            && local.artist.localizedCaseInsensitiveCompare(incomingTrack.artist) == .orderedSame
                            && abs(local.duration - incomingTrack.duration) < 1.5
                    )
            }) else {
                unmatched += 1
                continue
            }

            var local = tracks[index]
            local.title = incomingTrack.title
            local.artist = incomingTrack.artist
            local.album = incomingTrack.album
            local.isFavorite = incomingTrack.isFavorite
            local.lyricsOffset = incomingTrack.lyricsOffset
            local.lastPlaybackPosition = min(incomingTrack.lastPlaybackPosition, max(local.duration, 0))
            local.playCount = max(local.playCount, incomingTrack.playCount)
            local.lastPlayedAt = max(local.lastPlayedAt ?? .distantPast, incomingTrack.lastPlayedAt ?? .distantPast)
            tracks[index] = local
            updated += 1
        }

        if updated > 0 { try? save() }
        if updated > 0 || duplicates > 0 || unmatched > 0 {
            importMessage = "附近同步完成：更新 (updated) 项，跳过重复 (duplicates) 项，未匹配 (unmatched) 项"
        }
        return (updated, duplicates, unmatched)
    }

    func updateMetadata(
        trackIDs: Set<UUID>,
        title: String?,
        artist: String?,
        album: String?
    ) {
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines)
        for index in tracks.indices where trackIDs.contains(tracks[index].id) {
            if let cleanTitle, !cleanTitle.isEmpty { tracks[index].title = cleanTitle }
            if let cleanArtist, !cleanArtist.isEmpty { tracks[index].artist = cleanArtist }
            if let cleanAlbum { tracks[index].album = cleanAlbum }
        }
        try? save()
        importMessage = trackIDs.count > 1 ? "已批量更新 \(trackIDs.count) 个媒体的信息" : "歌曲信息已更新"
    }

    func toggleFavorite(trackID: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[index].isFavorite.toggle()
        try? save()
    }

    func setLyricsOffset(_ offset: Double, for trackID: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[index].lyricsOffset = min(max(offset, -10), 10)
        try? save()
    }

    func setPlaybackPosition(_ position: Double, for trackID: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        tracks[index].lastPlaybackPosition = max(position, 0)
        try? save()
    }

    func saveLyricsText(_ text: String, for trackID: UUID) throws {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else {
            throw LibraryError.trackNotFound
        }
        guard !LyricsParser.parse(text).isEmpty else { throw LibraryError.invalidLyrics }
        let folder = try Storage.folder(Storage.lyricsFolder)
        let filename = tracks[index].lyricsFilename ?? "\(UUID().uuidString).lrc"
        try text.write(
            to: folder.appendingPathComponent(filename),
            atomically: true,
            encoding: .utf8
        )
        tracks[index].lyricsFilename = filename
        try save()
        importMessage = "歌词已保存"
    }

    func replaceSubtitle(for trackID: UUID, from source: URL) throws {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else {
            throw LibraryError.trackNotFound
        }
        let ext = source.pathExtension.lowercased()
        guard ["srt", "vtt"].contains(ext) else { throw LibraryError.invalidSubtitle }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let filename = Storage.uniqueFilename(for: source, preferredExtension: ext)
        let destination = try Storage.folder(Storage.subtitlesFolder)
            .appendingPathComponent(filename)
        try FileManager.default.copyItem(at: source, to: destination)
        let oldFilename = tracks[index].subtitleFilename
        tracks[index].subtitleFilename = filename
        try save()
        removeAssetIfUnreferenced(oldFilename, folder: Storage.subtitlesFolder, keyPath: \.subtitleFilename)
        importMessage = "MV 字幕已更新"
    }

    func sortedTracks(
        _ source: [Track]? = nil,
        by sort: LibrarySort,
        ascending: Bool
    ) -> [Track] {
        let values = source ?? tracks
        return values.sorted { left, right in
            let comparison: ComparisonResult
            switch sort {
            case .title:
                comparison = left.title.localizedStandardCompare(right.title)
            case .artist:
                comparison = left.artist.localizedStandardCompare(right.artist)
            case .album:
                comparison = left.album.localizedStandardCompare(right.album)
            case .dateAdded:
                comparison = left.dateAdded == right.dateAdded
                    ? left.title.localizedStandardCompare(right.title)
                    : (left.dateAdded < right.dateAdded ? .orderedAscending : .orderedDescending)
            case .playCount:
                comparison = left.playCount == right.playCount
                    ? left.title.localizedStandardCompare(right.title)
                    : (left.playCount < right.playCount ? .orderedAscending : .orderedDescending)
            }
            return ascending
                ? comparison == .orderedAscending
                : comparison == .orderedDescending
        }
    }

    var favoriteTracks: [Track] {
        tracks.filter { $0.kind == .audio && $0.isFavorite }
    }

    var recentlyPlayedTracks: [Track] {
        tracks
            .filter { $0.kind == .audio && $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
    }

    var recentlyWatchedVideos: [Track] {
        tracks
            .filter { $0.kind == .video && $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
    }

    var missingTracks: [Track] {
        tracks.filter { !FileManager.default.fileExists(atPath: Storage.mediaURL(for: $0).path) }
    }

    var duplicateGroups: [DuplicateGroup] {
        Dictionary(grouping: tracks) { self.duplicateKey(for: $0) }
            .compactMap { key, values in
                values.count > 1 ? DuplicateGroup(key: key, tracks: values) : nil
            }
            .sorted { $0.tracks.first?.title ?? "" < $1.tracks.first?.title ?? "" }
    }

    func relink(trackID: UUID, to source: URL) async throws {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else {
            throw LibraryError.trackNotFound
        }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let destination = Storage.mediaURL(for: tracks[index])
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        let asset = AVURLAsset(url: destination)
        tracks[index].duration = try await asset.load(.duration).seconds
        try save()
        importMessage = "媒体文件已重新关联"
    }

    @discardableResult
    func recordPlay(trackID: UUID) -> Track? {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return nil }
        tracks[index].playCount += 1
        tracks[index].lastPlayedAt = .now
        try? save()
        return tracks[index]
    }

    @discardableResult
    func createPlaylist(named rawName: String) -> Playlist? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let playlist = Playlist(name: name)
        playlists.insert(playlist, at: 0)
        try? savePlaylists()
        return playlist
    }

    func deletePlaylist(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id }
        removePlaylistArtworkIfUnreferenced(playlist.artworkFilename)
        try? savePlaylists()
    }

    func renamePlaylist(_ playlistID: UUID, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !name.isEmpty,
            let index = playlists.firstIndex(where: { $0.id == playlistID })
        else { return }
        playlists[index].name = name
        try? savePlaylists()
    }

    func movePlaylists(from source: IndexSet, to destination: Int) {
        let moving = source.sorted().map { playlists[$0] }
        for index in source.sorted(by: >) {
            playlists.remove(at: index)
        }
        let removedBeforeDestination = source.filter { $0 < destination }.count
        let insertionIndex = min(
            max(destination - removedBeforeDestination, 0),
            playlists.count
        )
        playlists.insert(contentsOf: moving, at: insertionIndex)
        try? savePlaylists()
    }

    func replacePlaylistArtwork(for playlistID: UUID, with data: Data) throws {
        guard
            let index = playlists.firstIndex(where: { $0.id == playlistID }),
            let image = UIImage(data: data),
            let jpeg = image.jpegData(compressionQuality: 0.92)
        else { throw LibraryError.invalidArtwork }
        let oldFilename = playlists[index].artworkFilename
        let filename = "playlist-\(UUID().uuidString).jpg"
        try jpeg.write(
            to: Storage.folder(Storage.artworkFolder).appendingPathComponent(filename),
            options: .atomic
        )
        playlists[index].artworkFilename = filename
        try savePlaylists()
        removePlaylistArtworkIfUnreferenced(oldFilename)
    }

    func add(trackID: UUID, to playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        guard !playlists[index].trackIDs.contains(trackID) else {
            importMessage = "这首歌已经在歌单中"
            return
        }
        playlists[index].trackIDs.append(trackID)
        try? savePlaylists()
        importMessage = "已加入“\(playlists[index].name)”"
    }

    func remove(trackID: UUID, from playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].trackIDs.removeAll { $0 == trackID }
        try? savePlaylists()
    }

    func add(trackIDs: Set<UUID>, to playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let existing = Set(playlists[index].trackIDs)
        playlists[index].trackIDs.append(contentsOf: trackIDs.subtracting(existing))
        try? savePlaylists()
        importMessage = "已把 \(trackIDs.count) 首歌曲加入“\(playlists[index].name)”"
    }

    func delete(trackIDs: Set<UUID>) {
        let values = tracks.filter { trackIDs.contains($0.id) }
        for track in values { delete(track) }
        importMessage = "已删除 \(values.count) 个媒体文件"
    }

    func keepOnly(trackID: UUID, in group: DuplicateGroup) {
        guard let kept = tracks.first(where: { $0.id == trackID }) else { return }
        let removed = group.tracks.filter { $0.id != trackID }
        let removedIDs = Set(removed.map(\.id))
        if let index = tracks.firstIndex(where: { $0.id == trackID }) {
            tracks[index].playCount += removed.reduce(0) { $0 + $1.playCount }
            tracks[index].lastPlayedAt = ([kept] + removed)
                .compactMap(\.lastPlayedAt)
                .max()
        }
        for index in playlists.indices {
            let shouldContainKept = playlists[index].trackIDs.contains { removedIDs.contains($0) }
            playlists[index].trackIDs.removeAll { removedIDs.contains($0) }
            if shouldContainKept, !playlists[index].trackIDs.contains(trackID) {
                playlists[index].trackIDs.append(trackID)
            }
        }
        for track in removed { removeTrackAndFiles(track) }
        try? save()
        try? savePlaylists()
        cleanupUnreferencedAssets()
        importMessage = "已保留所选版本并清理 \(removed.count) 个重复项"
    }

    func tracks(in playlist: Playlist) -> [Track] {
        playlist.trackIDs.compactMap { id in
            tracks.first { $0.id == id }
        }
    }

    func track(withID id: UUID) -> Track? {
        tracks.first { $0.id == id }
    }

    func linkedVideo(for audio: Track) -> Track? {
        guard audio.kind == .audio else { return nil }
        if let linkedID = audio.linkedVideoID,
           let linked = track(withID: linkedID), linked.kind == .video {
            return linked
        }
        return tracks.first { $0.kind == .video && mediaIdentity($0) == mediaIdentity(audio) }
    }

    func linkAudio(_ audioID: UUID, toVideo videoID: UUID) {
        guard let audioIndex = tracks.firstIndex(where: { $0.id == audioID }),
              let videoIndex = tracks.firstIndex(where: { $0.id == videoID }),
              tracks[audioIndex].kind == .audio,
              tracks[videoIndex].kind == .video else { return }
        tracks[audioIndex].linkedVideoID = videoID
    }

    private func linkDownloadedVideo(_ videoID: UUID) {
        guard let video = track(withID: videoID), video.kind == .video else { return }
        for index in tracks.indices where tracks[index].kind == .audio {
            guard tracks[index].linkedVideoID == nil,
                  mediaIdentity(tracks[index]) == mediaIdentity(video) else { continue }
            tracks[index].linkedVideoID = videoID
        }
    }

    private func linkExistingAudioAndVideos() -> Bool {
        var changed = false
        let videos = tracks.filter { $0.kind == .video }
        for index in tracks.indices where tracks[index].kind == .audio && tracks[index].linkedVideoID == nil {
            guard let video = videos.first(where: { mediaIdentity($0) == mediaIdentity(tracks[index]) }) else { continue }
            tracks[index].linkedVideoID = video.id
            changed = true
        }
        return changed
    }

    private func mediaIdentity(_ track: Track) -> String {
        let title = track.title
            .replacingOccurrences(of: " · 音频", with: "")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let artist = track.artist.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let allowed = CharacterSet.alphanumerics.union(.letters)
        return (title + artist).unicodeScalars
            .filter { allowed.contains($0) }
            .map(String.init)
            .joined()
    }

    func replaceArtwork(for trackID: UUID, from source: URL) throws {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: source)
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
            throw LibraryError.invalidArtwork
        }
        let supportedExtensions = ["jpg", "jpeg", "png", "heic"]
        let sourceExtension = source.pathExtension.lowercased()
        let isSupportedFile = supportedExtensions.contains(sourceExtension)
        let fileExtension = isSupportedFile ? sourceExtension : "jpg"
        let storedData: Data
        if isSupportedFile {
            storedData = data
        } else if let jpegData = image.jpegData(compressionQuality: 0.92) {
            storedData = jpegData
        } else {
            throw LibraryError.invalidArtwork
        }
        try storeArtwork(
            for: trackID,
            data: storedData,
            fileExtension: fileExtension,
            source: source
        )
    }

    func replaceArtwork(for trackID: UUID, with data: Data) throws {
        guard
            let image = UIImage(data: data),
            image.size.width > 0,
            image.size.height > 0,
            let jpegData = image.jpegData(compressionQuality: 0.92)
        else {
            throw LibraryError.invalidArtwork
        }
        let source = URL(fileURLWithPath: "selected-cover.jpg")
        try storeArtwork(for: trackID, data: jpegData, fileExtension: "jpg", source: source)
    }

    func replaceLyrics(for trackID: UUID, from source: URL) throws {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else {
            throw LibraryError.trackNotFound
        }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        guard
            let text = try? String(contentsOf: source, encoding: .utf8),
            !LyricsParser.parse(text).isEmpty
        else {
            throw LibraryError.invalidLyrics
        }
        let filename = Storage.uniqueFilename(for: source, preferredExtension: "lrc")
        let destination = try Storage.folder(Storage.lyricsFolder).appendingPathComponent(filename)
        try FileManager.default.copyItem(at: source, to: destination)
        tracks[index].lyricsFilename = filename
        try save()
        importMessage = "歌词已更新"
    }

    func delete(_ track: Track) {
        removeTrackAndFiles(track)
        for index in playlists.indices {
            playlists[index].trackIDs.removeAll { $0 == track.id }
        }
        try? save()
        try? savePlaylists()
        cleanupUnreferencedAssets()
    }

    func createBackup() throws -> URL {
        let backup = LibraryBackup(
            version: 1,
            createdAt: .now,
            tracks: tracks,
            playlists: playlists
        )
        let data = try encoder.encode(backup)
        try data.write(to: Storage.backupURL, options: .atomic)
        return Storage.backupURL
    }

    func restoreBackup(from source: URL) throws {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let backup = try decoder.decode(LibraryBackup.self, from: Data(contentsOf: source))
        tracks = backup.tracks
        playlists = backup.playlists
        try save()
        try savePlaylists()
        cleanupUnreferencedAssets()
        importMessage = "曲库备份已恢复；缺失的媒体可在“文件修复”中重新关联"
    }

    func setWatchedFolder(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(bookmark, forKey: watchedFolderBookmarkKey)
        UserDefaults.standard.removeObject(forKey: watchedFolderSignaturesKey)
        watchedFolderName = url.lastPathComponent
    }

    func clearWatchedFolder() {
        UserDefaults.standard.removeObject(forKey: watchedFolderBookmarkKey)
        UserDefaults.standard.removeObject(forKey: watchedFolderSignaturesKey)
        watchedFolderName = nil
    }

    func moveTracks(in playlistID: UUID, from source: IndexSet, to destination: Int) {
        guard let playlistIndex = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var ids = playlists[playlistIndex].trackIDs
        let moving = source.sorted().compactMap { ids.indices.contains($0) ? ids[$0] : nil }
        for index in source.sorted(by: >) where ids.indices.contains(index) {
            ids.remove(at: index)
        }
        let removedBeforeDestination = source.filter { $0 < destination }.count
        let insertionIndex = min(max(destination - removedBeforeDestination, 0), ids.count)
        ids.insert(contentsOf: moving, at: insertionIndex)
        playlists[playlistIndex].trackIDs = ids
        try? savePlaylists()
    }

    func scanWatchedFolder(showNoChangesMessage: Bool = false) async {
        guard let folder = resolvedWatchedFolder() else {
            watchedFolderName = nil
            return
        }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else {
            importMessage = "无法读取监控文件夹，请重新授权"
            return
        }
        var signatures = Set(
            UserDefaults.standard.stringArray(forKey: watchedFolderSignaturesKey) ?? []
        )
        var newURLs: [URL] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            let ext = url.pathExtension.lowercased()
            guard ["mp3", "m4a", "aac", "wav", "flac", "alac", "mp4", "mov", "m4v"].contains(ext) else { continue }
            let signature = "\(url.lastPathComponent)|\(values.fileSize ?? 0)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
            if signatures.insert(signature).inserted { newURLs.append(url) }
        }
        if !newURLs.isEmpty { await importFiles(newURLs) }
        UserDefaults.standard.set(Array(signatures), forKey: watchedFolderSignaturesKey)
        watchedFolderName = folder.lastPathComponent
        if newURLs.isEmpty, showNoChangesMessage {
            importMessage = "监控文件夹没有发现新媒体"
        }
    }

    func cleanupUnreferencedAssets() {
        cleanupFolder(Storage.artworkFolder, keeping: Set(
            tracks.compactMap(\.artworkFilename) + playlists.compactMap(\.artworkFilename)
        ))
        cleanupFolder(Storage.lyricsFolder, keeping: Set(tracks.compactMap(\.lyricsFilename)))
        cleanupFolder(Storage.subtitlesFolder, keeping: Set(tracks.compactMap(\.subtitleFilename)))
    }

    private func importMedia(
        from source: URL,
        titleOverride: String? = nil,
        requireVideo: Bool = false
    ) async throws -> Track {
        let accessing = source.startAccessingSecurityScopedResource()
        defer {
            if accessing { source.stopAccessingSecurityScopedResource() }
        }

        let destinationFolder = try Storage.folder(Storage.mediaFolder)
        let filename = Storage.uniqueFilename(for: source)
        let destination = destinationFolder.appendingPathComponent(filename)
        try FileManager.default.copyItem(at: source, to: destination)

        let asset = AVURLAsset(url: destination)
        let duration = try await asset.load(.duration).seconds
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        if requireVideo, videoTracks.isEmpty {
            try? FileManager.default.removeItem(at: destination)
            throw LibraryError.notVideo
        }
        let metadata = try await asset.load(.commonMetadata)
        let requestedTitle = titleOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title: String
        if let requestedTitle, !requestedTitle.isEmpty {
            title = requestedTitle
        } else {
            title = await metadata.stringValue(for: .commonIdentifierTitle)
                ?? source.deletingPathExtension().lastPathComponent
        }
        let artist = await metadata.stringValue(for: .commonIdentifierArtist)
            ?? "未知艺术家"
        let album = await metadata.stringValue(for: .commonIdentifierAlbumName)
            ?? ""
        let artworkFilename = try await saveEmbeddedArtwork(from: metadata)

        return Track(
            title: title,
            artist: artist,
            album: album,
            mediaFilename: filename,
            artworkFilename: artworkFilename,
            duration: duration,
            kind: videoTracks.isEmpty ? .audio : .video
        )
    }

    private func saveEmbeddedArtwork(from metadata: [AVMetadataItem]) async throws -> String? {
        guard let item = metadata.first(where: { $0.commonKey == .commonKeyArtwork }) else {
            return nil
        }
        guard let data = try? await item.load(.dataValue) else { return nil }
        let filename = "\(UUID().uuidString).jpg"
        let folder = try Storage.folder(Storage.artworkFolder)
        try data.write(to: folder.appendingPathComponent(filename), options: .atomic)
        return filename
    }

    private func attachLyrics(from source: URL) throws {
        let key = source.deletingPathExtension().lastPathComponent.lowercased()
        guard let index = tracks.firstIndex(where: {
            $0.title.lowercased() == key
                || URL(fileURLWithPath: $0.mediaFilename)
                    .deletingPathExtension().lastPathComponent.lowercased() == key
        }) else {
            throw LibraryError.noMatchingTrack
        }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let filename = Storage.uniqueFilename(for: source, preferredExtension: "lrc")
        let destination = try Storage.folder(Storage.lyricsFolder).appendingPathComponent(filename)
        try FileManager.default.copyItem(at: source, to: destination)
        tracks[index].lyricsFilename = filename
    }

    private func attachArtwork(from source: URL) throws {
        let key = source.deletingPathExtension().lastPathComponent.lowercased()
        guard let index = tracks.firstIndex(where: { $0.title.lowercased() == key }) else {
            throw LibraryError.noMatchingTrack
        }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let filename = Storage.uniqueFilename(for: source)
        let destination = try Storage.folder(Storage.artworkFolder).appendingPathComponent(filename)
        try FileManager.default.copyItem(at: source, to: destination)
        tracks[index].artworkFilename = filename
    }

    private func storeArtwork(
        for trackID: UUID,
        data: Data,
        fileExtension: String,
        source: URL
    ) throws {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else {
            throw LibraryError.trackNotFound
        }
        let filename = Storage.uniqueFilename(for: source, preferredExtension: fileExtension)
        let destination = try Storage.folder(Storage.artworkFolder).appendingPathComponent(filename)
        try data.write(to: destination, options: .atomic)
        tracks[index].artworkFilename = filename
        try save()
        importMessage = "封面已更新"
    }

    private func containsDuplicate(of candidate: Track) -> Bool {
        let key = duplicateKey(for: candidate)
        let candidateSize = fileSize(for: candidate)
        return tracks.contains {
            duplicateKey(for: $0) == key && fileSize(for: $0) == candidateSize
        }
    }

    private func duplicateKey(for track: Track) -> String {
        let title = track.title
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let durationTenths = Int((track.duration * 10).rounded())
        return "\(track.kind.rawValue)|\(title)|\(durationTenths)"
    }

    private func removeImportedFiles(for track: Track) {
        try? FileManager.default.removeItem(at: Storage.mediaURL(for: track))
        if let artworkURL = Storage.artworkURL(for: track) {
            try? FileManager.default.removeItem(at: artworkURL)
        }
    }

    private func removeTrackAndFiles(_ track: Track) {
        tracks.removeAll { $0.id == track.id }
        try? FileManager.default.removeItem(at: Storage.mediaURL(for: track))
    }

    private func removeAssetIfUnreferenced(
        _ filename: String?,
        folder: String,
        keyPath: KeyPath<Track, String?>
    ) {
        guard
            let filename,
            !tracks.contains(where: { $0[keyPath: keyPath] == filename })
        else { return }
        try? FileManager.default.removeItem(
            at: Storage.documents
                .appendingPathComponent(folder, isDirectory: true)
                .appendingPathComponent(filename)
        )
    }

    private func removePlaylistArtworkIfUnreferenced(_ filename: String?) {
        guard
            let filename,
            !playlists.contains(where: { $0.artworkFilename == filename }),
            !tracks.contains(where: { $0.artworkFilename == filename })
        else { return }
        try? FileManager.default.removeItem(
            at: Storage.documents
                .appendingPathComponent(Storage.artworkFolder, isDirectory: true)
                .appendingPathComponent(filename)
        )
    }

    private func cleanupFolder(_ folderName: String, keeping names: Set<String>) {
        guard let folder = try? Storage.folder(folderName) else { return }
        let values = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        for url in values where !names.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func resolvedWatchedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: watchedFolderBookmarkKey) else { return nil }
        var stale = false
        return try? URL(
            resolvingBookmarkData: data,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
    }

    private func fileSize(for track: Track) -> Int64 {
        let values = try? Storage.mediaURL(for: track).resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private func nearbySyncKey(for track: Track) -> String {
        let title = track.title
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = track.artist
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "(track.kind.rawValue)|(title)|(artist)|(Int((track.duration * 10).rounded()))"
    }

    private func save() throws {
        let data = try encoder.encode(tracks)
        try data.write(to: Storage.catalogURL, options: .atomic)
    }

    private func savePlaylists() throws {
        let data = try encoder.encode(playlists)
        try data.write(to: Storage.playlistsURL, options: .atomic)
    }
}

private enum LibraryError: LocalizedError {
    case noMatchingTrack
    case trackNotFound
    case invalidArtwork
    case invalidLyrics
    case invalidSubtitle
    case notVideo
    case duplicateMedia

    var errorDescription: String? {
        switch self {
        case .noMatchingTrack:
            "未找到同名歌曲。请把歌词或封面文件名改成歌曲标题后再导入。"
        case .trackNotFound:
            "曲库中找不到这首歌"
        case .invalidArtwork:
            "请选择有效的 JPG、PNG 或 HEIC 图片"
        case .invalidLyrics:
            "歌词中没有识别到标准 LRC 时间标签"
        case .invalidSubtitle:
            "请选择有效的 SRT 或 VTT 字幕文件"
        case .notVideo:
            "下载的文件中没有识别到视频轨道"
        case .duplicateMedia:
            "曲库中已经有相同内容，不会重复添加"
        }
    }
}

private extension Array where Element == AVMetadataItem {
    func stringValue(for identifier: AVMetadataIdentifier) async -> String? {
        guard let item = first(where: { $0.identifier == identifier }) else { return nil }
        return try? await item.load(.stringValue)
    }
}
