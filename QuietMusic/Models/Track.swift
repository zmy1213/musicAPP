import Foundation

struct Track: Identifiable, Codable, Hashable {
    enum Kind: String, Codable, Hashable {
        case audio
        case video
    }

    let id: UUID
    var title: String
    var artist: String
    var album: String
    var mediaFilename: String
    var artworkFilename: String?
    var lyricsFilename: String?
    var duration: Double
    var kind: Kind
    var dateAdded: Date
    var playCount: Int
    var lastPlayedAt: Date?
    var isFavorite: Bool
    var lyricsOffset: Double
    var subtitleFilename: String?
    var lastPlaybackPosition: Double
    var linkedVideoID: UUID?

    init(
        id: UUID = UUID(),
        title: String,
        artist: String = "未知艺术家",
        album: String = "",
        mediaFilename: String,
        artworkFilename: String? = nil,
        lyricsFilename: String? = nil,
        duration: Double = 0,
        kind: Kind,
        dateAdded: Date = .now,
        playCount: Int = 0,
        lastPlayedAt: Date? = nil,
        isFavorite: Bool = false,
        lyricsOffset: Double = 0,
        subtitleFilename: String? = nil,
        lastPlaybackPosition: Double = 0,
        linkedVideoID: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.mediaFilename = mediaFilename
        self.artworkFilename = artworkFilename
        self.lyricsFilename = lyricsFilename
        self.duration = duration
        self.kind = kind
        self.dateAdded = dateAdded
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
        self.isFavorite = isFavorite
        self.lyricsOffset = lyricsOffset
        self.subtitleFilename = subtitleFilename
        self.lastPlaybackPosition = lastPlaybackPosition
        self.linkedVideoID = linkedVideoID
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case artist
        case album
        case mediaFilename
        case artworkFilename
        case lyricsFilename
        case duration
        case kind
        case dateAdded
        case playCount
        case lastPlayedAt
        case isFavorite
        case lyricsOffset
        case subtitleFilename
        case lastPlaybackPosition
        case linkedVideoID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        artist = try container.decode(String.self, forKey: .artist)
        album = try container.decode(String.self, forKey: .album)
        mediaFilename = try container.decode(String.self, forKey: .mediaFilename)
        artworkFilename = try container.decodeIfPresent(String.self, forKey: .artworkFilename)
        lyricsFilename = try container.decodeIfPresent(String.self, forKey: .lyricsFilename)
        duration = try container.decode(Double.self, forKey: .duration)
        kind = try container.decode(Kind.self, forKey: .kind)
        dateAdded = try container.decode(Date.self, forKey: .dateAdded)
        playCount = try container.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        lastPlayedAt = try container.decodeIfPresent(Date.self, forKey: .lastPlayedAt)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        lyricsOffset = try container.decodeIfPresent(Double.self, forKey: .lyricsOffset) ?? 0
        subtitleFilename = try container.decodeIfPresent(String.self, forKey: .subtitleFilename)
        lastPlaybackPosition = try container.decodeIfPresent(Double.self, forKey: .lastPlaybackPosition) ?? 0
        linkedVideoID = try container.decodeIfPresent(UUID.self, forKey: .linkedVideoID)
    }
}

struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    let time: TimeInterval
    let text: String
}

extension TimeInterval {
    var playbackTime: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let total = Int(self.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
