import SwiftUI

struct ListeningStatsView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController

    private var audioTracks: [Track] {
        library.tracks.filter { $0.kind == .audio }
    }

    private var mostPlayed: [Track] {
        audioTracks
            .filter { $0.playCount > 0 }
            .sorted {
                if $0.playCount == $1.playCount {
                    return ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast)
                }
                return $0.playCount > $1.playCount
            }
    }

    private var totalPlays: Int {
        audioTracks.reduce(0) { $0 + $1.playCount }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    StatCard(value: "\(totalPlays)", label: "总播放")
                    StatCard(value: "\(mostPlayed.count)", label: "听过的歌")
                    StatCard(
                        value: mostPlayed.first.map { "\($0.playCount)" } ?? "0",
                        label: "单曲最高"
                    )
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section("最常听") {
                if mostPlayed.isEmpty {
                    Text("播放歌曲后，这里会自动生成统计。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(mostPlayed.prefix(50).enumerated()), id: \.element.id) { index, track in
                        Button {
                            player.play(track, in: mostPlayed)
                        } label: {
                            HStack(spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24)
                                ArtworkView(track: track, cornerRadius: 9)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(track.title)
                                        .font(.body.weight(.semibold))
                                        .lineLimit(1)
                                    Text("\(track.artist) · \(track.playCount) 次")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("听歌统计")
    }
}

private struct StatCard: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 5) {
            Text(value)
                .font(.title2.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
