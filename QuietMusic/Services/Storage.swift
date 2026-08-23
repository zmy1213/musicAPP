import Foundation

enum Storage {
    static let mediaFolder = "Media"
    static let artworkFolder = "Artwork"
    static let lyricsFolder = "Lyrics"
    static let subtitlesFolder = "Subtitles"
    static let downloadsFolder = "Downloads"

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var catalogURL: URL {
        documents.appendingPathComponent("library.json")
    }

    static var playlistsURL: URL {
        documents.appendingPathComponent("playlists.json")
    }

    static var backupURL: URL {
        documents.appendingPathComponent("QuietMusic-Library-Backup.json")
    }

    static var downloadJobsURL: URL {
        documents.appendingPathComponent("download-jobs.json")
    }

    static var mediaDirectoryURL: URL {
        documents.appendingPathComponent(mediaFolder, isDirectory: true)
    }

    static func folder(_ name: String) throws -> URL {
        let url = documents.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true
        )
        return url
    }

    static func mediaURL(for track: Track) -> URL {
        documents
            .appendingPathComponent(mediaFolder, isDirectory: true)
            .appendingPathComponent(track.mediaFilename)
    }

    static func artworkURL(for track: Track) -> URL? {
        guard let filename = track.artworkFilename else { return nil }
        return documents
            .appendingPathComponent(artworkFolder, isDirectory: true)
            .appendingPathComponent(filename)
    }

    static func lyricsURL(for track: Track) -> URL? {
        guard let filename = track.lyricsFilename else { return nil }
        return documents
            .appendingPathComponent(lyricsFolder, isDirectory: true)
            .appendingPathComponent(filename)
    }

    static func subtitleURL(for track: Track) -> URL? {
        guard let filename = track.subtitleFilename else { return nil }
        return documents
            .appendingPathComponent(subtitlesFolder, isDirectory: true)
            .appendingPathComponent(filename)
    }

    static func uniqueFilename(for source: URL, preferredExtension: String? = nil) -> String {
        let ext = preferredExtension ?? source.pathExtension
        return "\(UUID().uuidString).\(ext)"
    }
}
