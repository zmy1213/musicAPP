import SwiftUI
import UIKit

struct MediaFolderView: View {
    @EnvironmentObject private var library: MusicLibrary

    var body: some View {
        List {
            Section {
                Label("在我的 iPhone > 净听 > Media", systemImage: "folder.fill")
                Button {
                    openFilesApp()
                } label: {
                    Label("打开“文件”App", systemImage: "arrow.up.forward.app")
                }
            } footer: {
                Text("iOS 可能先打开“文件”App首页；进入“在我的 iPhone”后选择“净听/Media”即可。")
            }

            Section("媒体文件") {
                ForEach(library.tracks) { track in
                    NavigationLink {
                        MediaFileLocationView(track: track)
                    } label: {
                        HStack(spacing: 12) {
                            ArtworkView(track: track, cornerRadius: 9)
                                .frame(width: 48, height: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title)
                                    .lineLimit(1)
                                Text(track.mediaFilename)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("音乐文件")
    }

    private func openFilesApp() {
        guard let url = URL(string: "shareddocuments://") else { return }
        UIApplication.shared.open(url)
    }
}

struct MediaFileLocationView: View {
    let track: Track

    private var fileURL: URL {
        Storage.mediaURL(for: track)
    }

    var body: some View {
        List {
            Section {
                ArtworkView(track: track, cornerRadius: 18)
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .listRowInsets(EdgeInsets())
            }

            Section("文件位置") {
                LabeledContent("目录", value: "净听/Media")
                LabeledContent("文件名") {
                    Text(track.mediaFilename)
                        .font(.caption.monospaced())
                        .multilineTextAlignment(.trailing)
                }
            }

            Section {
                ShareLink(item: fileURL) {
                    Label("导出或保存到“文件”App", systemImage: "square.and.arrow.up")
                }
                Button {
                    guard let url = URL(string: "shareddocuments://") else { return }
                    UIApplication.shared.open(url)
                } label: {
                    Label("打开“文件”App", systemImage: "folder")
                }
            }
        }
        .navigationTitle(track.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
