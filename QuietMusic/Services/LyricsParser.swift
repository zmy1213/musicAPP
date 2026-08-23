import Foundation

enum LyricsParser {
    static func parse(_ text: String) -> [LyricLine] {
        let pattern = #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\](.*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }

        return text
            .components(separatedBy: .newlines)
            .flatMap { row -> [LyricLine] in
                let range = NSRange(row.startIndex..., in: row)
                return regex.matches(in: row, range: range).compactMap { match in
                    guard
                        let minuteRange = Range(match.range(at: 1), in: row),
                        let secondRange = Range(match.range(at: 2), in: row),
                        let textRange = Range(match.range(at: 4), in: row),
                        let minutes = Double(row[minuteRange]),
                        let seconds = Double(row[secondRange])
                    else { return nil }

                    var fraction = 0.0
                    if let fractionRange = Range(match.range(at: 3), in: row) {
                        let raw = String(row[fractionRange])
                        fraction = (Double(raw) ?? 0) / pow(10, Double(raw.count))
                    }
                    let content = sanitizedContent(String(row[textRange]))
                    guard !content.isEmpty else { return nil }
                    return LyricLine(time: minutes * 60 + seconds + fraction, text: content)
                }
            }
            .sorted { $0.time < $1.time }
    }

    static func load(for track: Track) -> [LyricLine] {
        guard
            let url = Storage.lyricsURL(for: track),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        return parse(text)
    }

    private static func sanitizedContent(_ value: String) -> String {
        value
            .replacingOccurrences(of: "<sil>", with: "", options: [.caseInsensitive])
            .replacingOccurrences(of: "<blank>", with: "", options: [.caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
