import Foundation

struct SubtitleCue: Identifiable, Hashable {
    let id: Int
    let start: TimeInterval
    let end: TimeInterval
    let text: String
}

enum SubtitleParser {
    static func load(for track: Track) -> [SubtitleCue] {
        guard
            let url = Storage.subtitleURL(for: track),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        return parse(text)
    }

    static func parse(_ text: String) -> [SubtitleCue] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        return blocks.enumerated().compactMap { index, block in
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let parts = lines[timingIndex].components(separatedBy: "-->")
            guard
                parts.count == 2,
                let start = timestamp(parts[0]),
                let end = timestamp(parts[1])
            else { return nil }
            let text = lines.dropFirst(timingIndex + 1)
                .joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return SubtitleCue(id: index, start: start, end: end, text: text)
        }
    }

    private static func timestamp(_ rawValue: String) -> TimeInterval? {
        let value = rawValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespaces)
            .first ?? ""
        let components = value.replacingOccurrences(of: ",", with: ".")
            .split(separator: ":")
            .compactMap(Double.init)
        guard components.count >= 2 else { return nil }
        if components.count == 3 {
            return components[0] * 3600 + components[1] * 60 + components[2]
        }
        return components[0] * 60 + components[1]
    }
}
