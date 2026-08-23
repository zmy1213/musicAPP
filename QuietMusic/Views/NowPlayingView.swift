import SwiftUI
import UIKit

struct NowPlayingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var player: PlayerController
    @State private var page: PlayerPage = .cover
    @State private var draggedTime: Double?
    @State private var showsQueue = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                background
                VStack(spacing: 0) {
                    topBar(isWide: usesWidePlayerLayout(for: proxy.size))
                    if let track = player.currentTrack {
                        if usesWidePlayerLayout(for: proxy.size) {
                            widePlayerContent(track, size: proxy.size)
                                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                        } else {
                            compactPlayerContent(track)
                                .transition(.opacity)
                        }
                    }
                }
            }
            .animation(
                QuietMotion.whenAllowed(QuietMotion.navigation, reduceMotion: reduceMotion),
                value: usesWidePlayerLayout(for: proxy.size)
            )
        }
        .preferredColorScheme(.dark)
        .simultaneousGesture(
            DragGesture(minimumDistance: 18)
                .onEnded { value in
                    guard settings.swipeDownToDismissPlayer else { return }
                    guard value.translation.height > 90,
                          value.translation.height > abs(value.translation.width) * 1.4 else { return }
                    dismiss()
                }
        )
        .sheet(isPresented: $showsQueue) {
            QueueView(player: player)
        }
    }

    private var background: some View {
        ZStack {
            Color.black
            if let track = player.currentTrack {
                ArtworkBackdropView(track: track)
                    .blur(radius: 72)
                    .scaleEffect(1.3)
                    .opacity(0.55)
            } else {
                LinearGradient(
                    colors: [.indigo.opacity(0.8), .black, .purple.opacity(0.5)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            LinearGradient(
                colors: [.black.opacity(0.06), .black.opacity(0.66)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.7), value: player.currentTrack?.id)
    }

    private func usesWidePlayerLayout(for size: CGSize) -> Bool {
        horizontalSizeClass != .compact && size.width >= 860 && size.height >= 620
    }

    private func topBar(isWide: Bool) -> some View {
        HStack {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            Spacer()
            VStack(spacing: 2) {
                Text(isWide ? "正在播放" : (page == .cover ? "正在播放" : "歌词"))
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                Text(isWide ? "封面与歌词同屏显示" : "向左滑动查看歌词")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                if isWide {
                    showsQueue = true
                } else {
                    withAnimation(
                        QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion)
                    ) {
                        page = page == .cover ? .lyrics : .cover
                    }
                }
            } label: {
                Image(
                    systemName: isWide
                        ? "list.bullet"
                        : (page == .cover ? "quote.bubble" : "square.stack")
                )
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(QuietPressButtonStyle())
        }
        .padding(.horizontal, 10)
    }

    private func compactPlayerContent(_ track: Track) -> some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                coverPage(track)
                    .tag(PlayerPage.cover)
                LyricsView(track: track, player: player)
                    .tag(PlayerPage.lyrics)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            controls(track)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
        }
    }

    private func widePlayerContent(_ track: Track, size: CGSize) -> some View {
        HStack(spacing: min(max(size.width * 0.045, 34), 68)) {
            VStack(spacing: 22) {
                Spacer(minLength: 8)
                ArtworkView(track: track, cornerRadius: 30)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: min(size.width * 0.42, 500))
                    .shadow(color: .black.opacity(0.3), radius: 28, y: 16)
                    .scaleEffect(player.isPlaying && !reduceMotion ? 1 : 0.975)
                trackIdentity(track, titleFont: .title.bold())
                Spacer(minLength: 8)
            }
            .frame(maxWidth: 520)

            VStack(spacing: 18) {
                LyricsView(track: track, player: player)
                    .frame(maxHeight: .infinity)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.12),
                                .init(color: .black, location: 0.88),
                                .init(color: .clear, location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                controls(track)
            }
            .padding(24)
            .frame(maxWidth: 560, maxHeight: min(size.height - 110, 760))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(.white.opacity(0.08), lineWidth: 0.5)
            }
        }
        .padding(.horizontal, max(34, size.width * 0.055))
        .padding(.bottom, 30)
        .frame(maxWidth: 1_260, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
    }

    private func coverPage(_ track: Track) -> some View {
        VStack(spacing: 28) {
            Spacer(minLength: 18)
            ArtworkView(track: track, cornerRadius: 28)
                .frame(maxWidth: 390)
                .aspectRatio(1, contentMode: .fit)
                .padding(.horizontal, 28)
                .scaleEffect(player.isPlaying ? 1 : 0.94)
                .animation(.spring(response: 0.55, dampingFraction: 0.82), value: player.isPlaying)
            trackIdentity(track, titleFont: .title2.bold())
                .padding(.horizontal, 30)
            Spacer(minLength: 8)
        }
    }

    private func trackIdentity(_ track: Track, titleFont: Font) -> some View {
        VStack(spacing: 7) {
            Text(track.title)
                .font(titleFont)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(track.artist)
                .font(.body)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .id(track.id)
        .transition(.opacity.combined(with: .offset(y: 8)))
        .animation(
            QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion),
            value: track.id
        )
    }

    private func controls(_ track: Track) -> some View {
        VStack(spacing: 21) {
            VStack(spacing: 7) {
                Slider(
                    value: Binding(
                        get: { draggedTime ?? player.currentTime },
                        set: { draggedTime = $0 }
                    ),
                    in: 0...max(player.duration, 1),
                    onEditingChanged: { editing in
                        if !editing, let draggedTime {
                            player.seek(to: draggedTime)
                            self.draggedTime = nil
                        }
                    }
                )
                .tint(.white)
                HStack {
                    Text((draggedTime ?? player.currentTime).playbackTime)
                    Spacer()
                    Text("-\(max(player.duration - (draggedTime ?? player.currentTime), 0).playbackTime)")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            HStack {
                Button(action: player.playPrevious) {
                    Image(systemName: "backward.fill")
                }
                Spacer()
                Button(action: { player.skipBackward() }) {
                    Image(systemName: "gobackward.15")
                }
                Spacer()
                Button(action: player.togglePlayback) {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 70))
                        .contentTransition(.symbolEffect(.replace))
                }
                Spacer()
                Button(action: { player.skipForward() }) {
                    Image(systemName: "goforward.15")
                }
                Spacer()
                Button(action: player.playNext) {
                    Image(systemName: "forward.fill")
                }
            }
            .font(.title2)
            .buttonStyle(.plain)

            HStack {
                Menu {
                    ForEach(PlaybackMode.allCases, id: \.self) { mode in
                        Button {
                            player.setPlaybackMode(mode)
                        } label: {
                            Label(
                                mode.title,
                                systemImage: mode == player.playbackMode ? "checkmark" : mode.systemImage
                            )
                        }
                    }
                } label: {
                    Label(player.playbackMode.title, systemImage: player.playbackMode.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放模式：\(player.playbackMode.title)")
                Spacer()
                Button {
                    library.toggleFavorite(trackID: track.id)
                    player.refreshCurrentTrack()
                } label: {
                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(track.isFavorite ? MusicTheme.accent : .secondary)
                }
                .buttonStyle(.plain)
                Button { showsQueue = true } label: {
                    Label("队列 \(player.queue.count)", systemImage: "list.bullet")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
            }
            .animation(.easeInOut(duration: 0.18), value: player.playbackMode)
        }
    }
}

private enum PlayerPage: Hashable {
    case cover
    case lyrics
}
