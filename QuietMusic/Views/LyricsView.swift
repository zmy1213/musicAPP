import SwiftUI

struct LyricsView: View {
    let track: Track
    @ObservedObject var player: PlayerController

    private var activeLine: LyricLine? {
        player.lyrics.last { $0.time <= player.currentTime + track.lyricsOffset + 0.08 }
    }

    var body: some View {
        Group {
            if player.lyrics.isEmpty {
                ContentUnavailableView {
                    Label("暂无歌词", systemImage: "quote.bubble")
                } description: {
                    Text("导入与歌曲标题同名的 .lrc 文件即可显示逐行歌词。")
                }
                .foregroundStyle(.white)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            Color.clear.frame(height: 80)
                            ForEach(player.lyrics) { line in
                                Text(line.text)
                                    .font(.title2.weight(line.id == activeLine?.id ? .bold : .medium))
                                    .foregroundStyle(
                                        line.id == activeLine?.id
                                            ? .white
                                            : .white.opacity(0.34)
                                    )
                                    .scaleEffect(
                                        line.id == activeLine?.id ? 1 : 0.96,
                                        anchor: .leading
                                    )
                                    .id(line.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        player.seek(to: max(line.time - track.lyricsOffset, 0))
                                    }
                            }
                            Color.clear.frame(height: 180)
                        }
                        .padding(.horizontal, 30)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: activeLine?.id) { _, id in
                        guard let id else { return }
                        withAnimation(.easeInOut(duration: 0.45)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
        }
    }
}
