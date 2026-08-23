import SwiftUI

struct MiniPlayer: View {
    @EnvironmentObject private var player: PlayerController
    let open: () -> Void

    var body: some View {
        if let track = player.currentTrack {
            HStack(spacing: 12) {
                ArtworkView(track: track, cornerRadius: 9)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button(action: player.togglePlayback) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 36, height: 36)
                }
                Button(action: player.playNext) {
                    Image(systemName: "forward.fill")
                        .font(.body)
                        .frame(width: 34, height: 36)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(alignment: .bottom) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(.primary.opacity(0.7))
                        .frame(
                            width: proxy.size.width
                                * min(player.currentTime / max(player.duration, 1), 1),
                            height: 2
                        )
                }
                .frame(height: 2)
                .padding(.horizontal, 10)
            }
            .onTapGesture(perform: open)
            .accessibilityElement(children: .contain)
        }
    }
}
