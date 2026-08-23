import SwiftUI

struct TrackRow: View {
    let track: Track
    let isActive: Bool

    var body: some View {
        HStack(spacing: 13) {
            ArtworkView(track: track, cornerRadius: 10)
                .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                        .lineLimit(1)
                    if track.lyricsFilename != nil {
                        Image(systemName: "quote.bubble.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(track.playCount == 0
                    ? track.artist
                    : "\(track.artist) · 播放 \(track.playCount) 次")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isActive {
                EqualizerView(isAnimating: true)
                    .frame(width: 19, height: 18)
            } else {
                Text(track.duration.playbackTime)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}
