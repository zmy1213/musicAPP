import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var settings: AppSettings
    let openImporter: () -> Void
    @State private var importsWatchedFolder = false
    @State private var importsExternalFiles = false
    @State private var importsBackup = false
    @State private var backupURL: URL?

    var body: some View {
        Form {
            Section {
                Button {
                    importsExternalFiles = true
                } label: {
                    Label("浏览“文件”App 并导入", systemImage: "folder.badge.plus")
                }
                NavigationLink {
                    MediaFolderView()
                } label: {
                    Label("查看 App 内已导入媒体", systemImage: "tray.full")
                }
            } header: {
                Text("本地媒体")
            } footer: {
                Text("LRC 歌词或图片需与歌曲标题同名，例如“晴天.mp3”搭配“晴天.lrc”。")
            }

            Section {
                HStack {
                    Image(systemName: "speaker.wave.2")
                    Slider(
                        value: Binding(
                            get: { Double(player.volume) },
                            set: { player.setVolume(Float($0)) }
                        ),
                        in: 0...1
                    )
                    AirPlayRouteButton().frame(width: 34, height: 34)
                }
                NavigationLink {
                    QueueView(player: player)
                } label: {
                    Label("播放队列、睡眠定时与输出设备", systemImage: "list.bullet")
                }
            } header: {
                Text("播放")
            }

            Section {
                Toggle("在灵动岛与锁屏显示播放", isOn: $settings.showsSystemNowPlaying)
                    .onChange(of: settings.showsSystemNowPlaying) { _, enabled in
                        player.setSystemNowPlayingEnabled(enabled)
                    }
                Toggle("播放页下滑退出", isOn: $settings.swipeDownToDismissPlayer)
            } header: {
                Text("系统播放体验")
            } footer: {
                Text("开启后，正在播放的音乐会交由 iOS 显示在锁屏和支持灵动岛的设备上，并提供系统播放控制。")
            }

            Section {
                Picker("主题", selection: $settings.theme) {
                    ForEach(AppThemePreference.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
            } header: {
                Text("外观")
            }

            Section {
                LabeledContent("当前文件夹", value: library.watchedFolderName ?? "未设置")
                Button {
                    importsWatchedFolder = true
                } label: {
                    Label("选择要监控的文件夹", systemImage: "folder.badge.plus")
                }
                if library.watchedFolderName != nil {
                    Button {
                        Task { await library.scanWatchedFolder(showNoChangesMessage: true) }
                    } label: {
                        Label("立即扫描", systemImage: "arrow.clockwise")
                    }
                    Button("停止监控", role: .destructive) { library.clearWatchedFolder() }
                }
            } header: {
                Text("自动扫描文件夹")
            } footer: {
                Text("App 启动、回到前台及手动触发时会扫描新增媒体。受 iOS 限制，App 被完全退出后不能在后台持续监控任意文件夹。")
            }

            Section {
                Button {
                    do { backupURL = try library.createBackup() }
                    catch { library.importMessage = "备份失败：\(error.localizedDescription)" }
                } label: {
                    Label("生成曲库索引备份", systemImage: "externaldrive.badge.plus")
                }
                if let backupURL {
                    ShareLink(item: backupURL) {
                        Label("分享最新备份", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    importsBackup = true
                } label: {
                    Label("从备份恢复", systemImage: "arrow.counterclockwise")
                }
            } header: {
                Text("曲库备份与恢复")
            } footer: {
                Text("备份包含歌曲信息、歌单、收藏和统计；媒体文件仍需通过文件目录另行备份。")
            }

            Section {
                NavigationLink {
                    NearbySyncView()
                } label: {
                    Label("附近设备同步", systemImage: "dot.radiowaves.left.and.right")
                }
                Text("通过蓝牙或附近直连同步歌曲资料和 MV 资料，歌曲与 MV 可以分别选择。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("设备同步")
            }

            Section {
                Label("媒体仅保存在本机", systemImage: "checkmark.shield")
                Text("除非你主动使用视频抓取或 Bilibili 登录，否则 App 不访问网络。账号登录在 Bilibili 官方网页完成，会话只保存在本机；下载的视频保存在本机，不上传你的音乐。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("隐私")
            }

            Section {
                NavigationLink {
                    VideoGrabberView()
                } label: {
                    Label("搜索 B 站视频", systemImage: "magnifyingglass")
                }
                NavigationLink {
                    DownloadTasksView()
                } label: {
                    Label("下载任务", systemImage: "arrow.down.circle")
                }
                Text("支持 Bilibili 官方网页登录会话，并按账号实际权限列出可下载画质；不会绕过未开放下载、付费、加密 HLS 或 DRM 限制。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("B 站搜索与下载")
            }

            Section {
                Text("导入高码率 AAC、ALAC 或 FLAC 等原始文件可获得更好的音质；App 会保留源文件，不做虚假的升频处理。")
                Text("播放器支持顺序播放、列表循环、单曲循环和随机播放，播放模式会自动记忆。")
            } header: {
                Text("使用提示")
            }
        }
        .navigationTitle("设置")
        .fileImporter(
            isPresented: $importsExternalFiles,
            allowedContentTypes: [.audio, .movie, .image, .lrcLyrics, .plainText],
            allowsMultipleSelection: true
        ) { result in
            guard case let .success(urls) = result, !urls.isEmpty else { return }
            Task { await library.importFiles(urls) }
        }
        .fileImporter(
            isPresented: $importsWatchedFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            do {
                try library.setWatchedFolder(url)
                Task { await library.scanWatchedFolder() }
            } catch {
                library.importMessage = "文件夹授权失败：\(error.localizedDescription)"
            }
        }
        .fileImporter(
            isPresented: $importsBackup,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            do { try library.restoreBackup(from: url) }
            catch { library.importMessage = "恢复失败：\(error.localizedDescription)" }
        }
    }
}
