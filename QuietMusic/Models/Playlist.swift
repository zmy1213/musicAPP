import Foundation

struct Playlist: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var trackIDs: [UUID]
    var dateCreated: Date
    var artworkFilename: String?

    init(
        id: UUID = UUID(),
        name: String,
        trackIDs: [UUID] = [],
        dateCreated: Date = .now,
        artworkFilename: String? = nil
    ) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
        self.dateCreated = dateCreated
        self.artworkFilename = artworkFilename
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case trackIDs
        case dateCreated
        case artworkFilename
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        trackIDs = try container.decodeIfPresent([UUID].self, forKey: .trackIDs) ?? []
        dateCreated = try container.decodeIfPresent(Date.self, forKey: .dateCreated) ?? .now
        artworkFilename = try container.decodeIfPresent(String.self, forKey: .artworkFilename)
    }
}
