import MultipeerConnectivity
import SwiftUI

struct NearbySyncView: View {
    @EnvironmentObject private var library: MusicLibrary
    @StateObject private var syncService = NearbySyncService()
    @State private var includesSongs = true
    @State private var includesMVs = true

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $includesSongs) {
                    Label("歌曲资料", systemImage: "music.note")
                }
                Toggle(isOn: $includesMVs) {
                    Label("MV 资料", systemImage: "play.rectangle")
                }
                Text("只同步曲名、歌手、专辑、收藏、播放进度和关联信息，不传输音频或视频文件。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("同步内容")
            }

            Section {
                if syncService.nearbyPeers.isEmpty {
                    Label("请在另一台设备打开此页面", systemImage: "dot.radiowaves.left.and.right")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(syncService.nearbyPeers, id: \.displayName) { peer in
                        HStack(spacing: 12) {
                            Image(systemName: "iphone.and.arrow.forward")
                                .foregroundStyle(MusicTheme.accent)
                            Text(peer.displayName)
                            Spacer()
                            if syncService.connectedPeers.contains(where: { $0.displayName == peer.displayName }) {
                                Button("发送") { send(to: peer) }
                                    .buttonStyle(.borderedProminent)
                                    .tint(MusicTheme.accent)
                                    .disabled(!canSend || syncService.isSending)
                            } else {
                                Button("连接") { syncService.connect(to: peer) }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }

                Label(syncService.status, systemImage: syncService.isSending ? "arrow.up.circle" : "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("附近设备")
            } footer: {
                Text("两台设备需同时打开本页面并允许附近设备访问。同步完成后，重复资料会跳过，未找到本地对应媒体的项目不会强行新增。")
            }
        }
        .navigationTitle("附近设备同步")
        .task {
            syncService.start { incoming in
                Task { @MainActor in
                    _ = library.applyNearbySync(
                        incoming,
                        includeAudio: includesSongs,
                        includeVideo: includesMVs
                    )
                }
            }
        }
        .onDisappear {
            syncService.stop()
        }
    }

    private var canSend: Bool {
        includesSongs || includesMVs
    }

    private func send(to peer: MCPeerID) {
        let tracks = library.tracksForNearbySync(
            includeAudio: includesSongs,
            includeVideo: includesMVs
        )
        syncService.send(tracks: tracks, to: peer)
    }
}
