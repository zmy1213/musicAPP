import Foundation

enum LibrarySort: String, CaseIterable, Codable, Identifiable {
    case title
    case artist
    case album
    case dateAdded
    case playCount

    var id: String { rawValue }

    var title: String {
        switch self {
        case .title: "标题"
        case .artist: "歌手"
        case .album: "专辑"
        case .dateAdded: "添加时间"
        case .playCount: "播放次数"
        }
    }

    var systemImage: String {
        switch self {
        case .title: "textformat"
        case .artist: "person"
        case .album: "square.stack"
        case .dateAdded: "calendar"
        case .playCount: "chart.bar"
        }
    }
}

enum AppThemePreference: String, CaseIterable, Codable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
}

struct DuplicateGroup: Identifiable {
    let key: String
    let tracks: [Track]
    var id: String { key }
}

struct LibraryBackup: Codable {
    let version: Int
    let createdAt: Date
    let tracks: [Track]
    let playlists: [Playlist]
}

struct MediaTechnicalInfo: Sendable {
    var fileSize: Int64 = 0
    var duration: Double = 0
    var resolution: String?
    var frameRate: Float?
    var videoCodec: String?
    var audioCodec: String?
    var audioBitrate: Int?
    var sampleRate: Double?
    var channelCount: Int?
}
