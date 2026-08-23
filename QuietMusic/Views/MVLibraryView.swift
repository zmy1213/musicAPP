@preconcurrency import AVFoundation
import AVKit
import CoreImage
import CoreMedia
import CoreVideo
import Metal
#if !targetEnvironment(simulator)
import MetalFX
#endif
import SwiftUI
import UIKit
import VideoToolbox

private enum MVPlaybackOrientation {
    static func enter() {
        QuietMusicAppDelegate.current?.setMVPlaybackOrientation(landscape: true)
    }

    static func leave() {
        QuietMusicAppDelegate.current?.setMVPlaybackOrientation(landscape: false)
    }
}

private enum MVEnhancementMode: Equatable {
    case off
    case aiRealtime
    case gpuEnhanced

    var systemImage: String {
        switch self {
        case .off:
            return "wand.and.stars"
        case .aiRealtime:
            return "sparkles.tv"
        case .gpuEnhanced:
            return "wand.and.stars.inverse"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .off:
            return "开启 AI 实时画质增强"
        case .aiRealtime, .gpuEnhanced:
            return "关闭画质增强"
        }
    }
}

private struct SuperResolutionPlayerItem {
    let item: AVPlayerItem
    let scaleFactor: Float
    let processingDescription: String
}

private enum SuperResolutionPreparation {
    case aiReady(SuperResolutionPlayerItem)
    case gpuReady(SuperResolutionPlayerItem)
    case coreImageReady(SuperResolutionPlayerItem)
    case unavailable(String)
}

private struct FrameInterpolationPlayerItem {
    let item: AVPlayerItem
    let targetFrameRate: Float
}

private enum FrameInterpolationPreparation {
    case ready(FrameInterpolationPlayerItem)
    case unavailable(String)
}

private enum PlaybackPerformanceTier {
    case high
    case balanced
    case constrained

    static var current: Self {
        let process = ProcessInfo.processInfo
        if process.isLowPowerModeEnabled { return .constrained }
        switch process.thermalState {
        case .serious, .critical:
            return .constrained
        case .fair:
            return .balanced
        default:
            return .high
        }
    }
}

private struct FrameInterpolationPolicy {
    let isEligible: Bool
    let targetFrameRate: Float?
    let reason: String

    static func evaluate(width: Int, height: Int, frameRate: Float) -> Self {
        guard #available(iOS 26.0, macCatalyst 26.0, *) else {
            return Self(isEligible: false, targetFrameRate: nil, reason: "需要 iPadOS 26 或更高版本")
        }
        // VideoToolbox currently exposes no public frame-interpolation API for this target.
        // Keep the policy conservative until a real interpolation pipeline is connected.
        return Self(isEligible: false, targetFrameRate: nil, reason: "当前版本暂未接入真实补帧")
        guard frameRate > 0, frameRate < 59 else {
            return Self(isEligible: false, targetFrameRate: nil, reason: "视频已是 60fps，无需补帧")
        }
        guard width * height <= 2_073_600 else {
            return Self(isEligible: false, targetFrameRate: nil, reason: "4K 补帧负载较高，建议保持原帧率")
        }
        guard PlaybackPerformanceTier.current != .constrained else {
            return Self(isEligible: false, targetFrameRate: nil, reason: "设备处于低电量或高温状态")
        }
        let target = min(frameRate * 2, 60)
        return Self(isEligible: true, targetFrameRate: target, reason: "原生补帧候选 · \(Int(target.rounded()))fps")
    }
}

struct MVLibraryView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @State private var selectedTrack: Track?
    @State private var actionTrack: Track?
    @State private var extractingTrackID: UUID?
    @State private var trackPendingDeletion: Track?
    @State private var searchText = ""
    @State private var selectionMode = false
    @State private var selectedIDs = Set<UUID>()
    @State private var isBatchExtracting = false

    private var videos: [Track] {
        library.tracks.filter { track in
            guard track.kind == .video else { return false }
            return searchText.isEmpty
                || track.title.localizedCaseInsensitiveContains(searchText)
                || track.artist.localizedCaseInsensitiveContains(searchText)
                || track.album.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            if horizontalSizeClass != .compact && !videos.isEmpty {
                MVTableHeader()
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            ForEach(Array(videos.enumerated()), id: \.element.id) { index, track in
                MVListRow(
                    index: index + 1,
                    track: track,
                    showsColumns: horizontalSizeClass != .compact,
                    selectionMode: selectionMode,
                    isSelected: selectedIDs.contains(track.id),
                    toggleSelection: { toggleSelection(for: track) },
                    play: {
                        if selectionMode {
                            toggleSelection(for: track)
                        } else {
                            withAnimation(QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion)) {
                            selectedTrack = track
                            }
                        }
                    },
                    showActions: { actionTrack = track },
                    isExtracting: extractingTrackID == track.id,
                    extractAudio: { extractAudio(from: track) },
                    requestDelete: { trackPendingDeletion = track }
                )
                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(
            .horizontal,
            horizontalSizeClass != .compact ? 28 : 12,
            for: .scrollContent
        )
        .overlay {
            if videos.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "还没有 MV" : "没有搜索结果",
                    systemImage: searchText.isEmpty ? "play.rectangle" : "magnifyingglass",
                    description: Text(
                        searchText.isEmpty
                            ? "导入本地视频，或使用右上角的视频抓取功能。"
                            : "换一个标题、歌手或专辑关键词试试。"
                    )
                )
                .transition(.opacity)
            }
        }
        .navigationTitle("MV")
        .searchable(text: $searchText, prompt: "搜索 MV、歌手或专辑")
        .animation(
            QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion),
            value: videos.isEmpty
        )
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(selectionMode ? "完成" : "选择") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectionMode.toggle()
                        if !selectionMode { selectedIDs.removeAll() }
                    }
                }
                .disabled(isBatchExtracting)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { extractAllAudio() } label: {
                    Label(isBatchExtracting ? "正在提取…" : "提取所有 MV", systemImage: "waveform.badge.plus")
                }
                .disabled(videos.isEmpty || isBatchExtracting)
            }
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    VideoGrabberView()
                } label: {
                    Label("视频抓取", systemImage: "arrow.down.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selectionMode, !selectedIDs.isEmpty {
                HStack(spacing: 12) {
                    Text("已选 \(selectedIDs.count) 个 MV").font(.subheadline.weight(.semibold))
                    Spacer()
                    Button { extractSelectedAudio() } label: {
                        Label(isBatchExtracting ? "正在提取…" : "提取音频", systemImage: "waveform")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBatchExtracting)
                }
                .padding(.horizontal, horizontalSizeClass != .compact ? 28 : 12)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
        .sheet(item: $actionTrack) { track in
            TrackActionsView(trackID: track.id, library: library, player: player)
        }
        .fullScreenCover(item: $selectedTrack) { track in
            MVPlayerView(track: track, library: library, musicPlayer: player)
        }
        .alert(
            "删除这个 MV？",
            isPresented: deleteAlertIsPresented,
            presenting: trackPendingDeletion
        ) { track in
            Button("取消", role: .cancel) {
                trackPendingDeletion = nil
            }
            Button("删除", role: .destructive) {
                library.delete(track)
                trackPendingDeletion = nil
            }
        } message: { track in
            Text("《\(track.title)》及其本地视频文件将被删除，此操作无法撤销。")
        }
    }

    private var deleteAlertIsPresented: Binding<Bool> {
        Binding(
            get: { trackPendingDeletion != nil },
            set: { if !$0 { trackPendingDeletion = nil } }
        )
    }

    private func extractAudio(from track: Track) {
        guard extractingTrackID == nil else { return }
        extractingTrackID = track.id
        Task { @MainActor in
            defer { extractingTrackID = nil }
            do {
                let result = try await AudioExtractor.extract(
                    from: Storage.mediaURL(for: track)
                )
                defer { try? FileManager.default.removeItem(at: result.url) }
                let extractedTrack = try await library.addExtractedAudio(
                    url: result.url,
                    from: track
                )
                let quality = result.preservedOriginalTrack
                    ? "原音轨无损封装"
                    : "高质量 M4A"
                library.importMessage = "《\(extractedTrack.title)》已提取（\(quality)）"
            } catch is CancellationError {
                return
            } catch {
                library.importMessage = "音频提取失败：\(error.localizedDescription)"
            }
        }
    }

    private func toggleSelection(for track: Track) {
        if !selectedIDs.insert(track.id).inserted { selectedIDs.remove(track.id) }
    }

    private func extractSelectedAudio() {
        extractAudio(from: videos.filter { selectedIDs.contains($0.id) }, clearsSelection: true)
    }

    private func extractAllAudio() {
        extractAudio(from: videos, clearsSelection: false)
    }

    private func extractAudio(from selectedVideos: [Track], clearsSelection: Bool) {
        guard !selectedVideos.isEmpty, !isBatchExtracting else { return }
        isBatchExtracting = true
        Task { @MainActor in
            var succeeded = 0
            var failed = 0
            for track in selectedVideos {
                extractingTrackID = track.id
                do {
                    let result = try await AudioExtractor.extract(from: Storage.mediaURL(for: track))
                    defer { try? FileManager.default.removeItem(at: result.url) }
                    _ = try await library.addExtractedAudio(url: result.url, from: track)
                    succeeded += 1
                } catch is CancellationError {
                    break
                } catch {
                    failed += 1
                }
            }
            extractingTrackID = nil
            isBatchExtracting = false
            if clearsSelection { selectedIDs.removeAll(); selectionMode = false }
            library.importMessage = failed == 0
                ? "已提取 \(succeeded) 个 MV 的音频"
                : "已提取 \(succeeded) 个音频，\(failed) 个失败或重复"
        }
    }
}

private struct MVTableHeader: View {
    var body: some View {
        HStack(spacing: 12) {
            Text("#").frame(width: 30)
            Text("标题").frame(maxWidth: .infinity, alignment: .leading)
            Text("时长").frame(width: 90, alignment: .leading)
            Text("播放次数").frame(width: 90, alignment: .leading)
            Text("添加时间").frame(width: 100, alignment: .leading)
            Color.clear.frame(width: 34)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(MusicTheme.surface.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private struct MVListRow: View {
    let index: Int
    let track: Track
    let showsColumns: Bool
    let selectionMode: Bool
    let isSelected: Bool
    let toggleSelection: () -> Void
    let play: () -> Void
    let showActions: () -> Void
    let isExtracting: Bool
    let extractAudio: () -> Void
    let requestDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: selectionMode ? toggleSelection : play) {
                HStack(spacing: 12) {
                    if selectionMode {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? MusicTheme.accent : .secondary)
                            .frame(width: 38, height: 40)
                    }
                    Text(String(format: "%02d", index))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 30)

                    HStack(spacing: 12) {
                        VideoFirstFrameView(track: track)
                            .frame(width: 88, height: 50)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(track.artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }

                    if showsColumns {
                        Text(track.duration.playbackTime)
                            .frame(width: 90, alignment: .leading)
                        Text("\(track.playCount) 次")
                            .frame(width: 90, alignment: .leading)
                        Text(track.dateAdded.formatted(date: .numeric, time: .omitted))
                            .frame(width: 100, alignment: .leading)
                    }
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .accessibilityHint(selectionMode ? "切换选择" : "播放 MV")

            Menu {
                Button(action: play) {
                    Label("播放 MV", systemImage: "play.fill")
                }
                Button(action: extractAudio) {
                    Label(isExtracting ? "正在提取音频…" : "提取音频", systemImage: "waveform")
                }
                .disabled(isExtracting)
                Divider()
                Button(action: showActions) {
                    Label("更多操作", systemImage: "slider.horizontal.3")
                }
                Divider()
                Button(role: .destructive, action: requestDelete) {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 44, height: 44)
                    .background(MusicTheme.surface.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    }
            }
            .accessibilityLabel("MV 操作")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 66)
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .background(
            Color.clear,
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .hoverEffect(.highlight)
        .contextMenu {
            Button(action: play) { Label("播放 MV", systemImage: "play.fill") }
            Button(action: extractAudio) { Label(isExtracting ? "正在提取音频…" : "提取音频", systemImage: "waveform") }
                .disabled(isExtracting)
            Button(action: showActions) { Label("更多操作", systemImage: "ellipsis.circle") }
            Divider()
            Button(role: .destructive, action: requestDelete) { Label("删除", systemImage: "trash") }
        }
    }
}

struct VideoFirstFrameView: View {
    let track: Track
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(MusicTheme.accentSoft)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .transition(.opacity)
                } else {
                    Image(systemName: "film.fill")
                        .foregroundStyle(MusicTheme.accent)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .overlay(alignment: .bottomTrailing) {
                if image != nil {
                    Image(systemName: "play.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 17, height: 17)
                        .background(.black.opacity(0.58), in: Circle())
                        .padding(4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipped()
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: track.id) {
            image = nil
            let url = Storage.mediaURL(for: track)
            let data = await VideoThumbnailCache.shared.data(
                for: track.id,
                videoURL: url
            )
            guard !Task.isCancelled, let data else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                image = UIImage(data: data)
            }
        }
    }
}

private actor VideoThumbnailCache {
    static let shared = VideoThumbnailCache()
    private var values: [UUID: Data] = [:]
    private var order: [UUID] = []
    private let capacity = 120

    func data(for id: UUID, videoURL: URL) -> Data? {
        if let cached = values[id] { return cached }
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 180)
        guard
            let frame = try? generator.copyCGImage(at: .zero, actualTime: nil),
            let data = UIImage(cgImage: frame).jpegData(compressionQuality: 0.82)
        else { return nil }
        values[id] = data
        order.append(id)
        if order.count > capacity {
            values.removeValue(forKey: order.removeFirst())
        }
        return data
    }
}

struct MVPlayerView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    let track: Track
    let library: MusicLibrary
    @ObservedObject var musicPlayer: PlayerController
    @State private var videoPlayer: AVPlayer
    @State private var fillsScreen = true
    @State private var subtitles: [SubtitleCue] = []
    @State private var videoTime: TimeInterval = 0
    @State private var timeTask: Task<Void, Never>?
    @State private var fastForwardTask: Task<Void, Never>?
    @State private var isFastForwarding = false
    @State private var fastForwardWasPlaying = false
    @State private var enhancementMode: MVEnhancementMode = .off
    @State private var enhancementStatus: String?
    @State private var enhancementTask: Task<Void, Never>?
    @State private var enhancementRequestID = UUID()
    @State private var statusDismissTask: Task<Void, Never>?
    @State private var chromeDismissTask: Task<Void, Never>?
    @State private var showsPlayerChrome = true
    @State private var interpolationEnabled = false
    @State private var interpolationTask: Task<Void, Never>?
    @State private var interpolationRequestID = UUID()

    init(track: Track, library: MusicLibrary, musicPlayer: PlayerController) {
        self.track = track
        self.library = library
        _musicPlayer = ObservedObject(wrappedValue: musicPlayer)
        _videoPlayer = State(initialValue: AVPlayer(url: Storage.mediaURL(for: track)))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ImmersiveVideoPlayer(
                player: videoPlayer,
                videoGravity: fillsScreen ? .resizeAspectFill : .resizeAspect
            )
            .ignoresSafeArea()
            .transition(.opacity)

            // Keep transport controls available while reserving the right edge for hold-to-speed.
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            revealPlayerChrome()
                        }
                    Color.clear
                        .frame(width: max(proxy.size.width * 0.28, 118))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            revealPlayerChrome()
                        }
                        .onLongPressGesture(
                            minimumDuration: 0.45,
                            pressing: { isPressing in
                                if isPressing { revealPlayerChrome() }
                                if !isPressing { endFastForwardPress() }
                            },
                            perform: beginFastForwardPress
                        )
                }
                .padding(.top, 88)
                .padding(.bottom, 116)
            }
            .ignoresSafeArea()

            if isFastForwarding {
                Label("2x", systemImage: "forward.fill")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.58), in: Capsule())
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("正在以 2 倍速播放")
            }

            if let cue = subtitles.last(where: { $0.start <= videoTime && videoTime <= $0.end }) {
                Text(cue.text)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.64), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 40)
                    .padding(.bottom, 82)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            VStack {
                ZStack {
                    Text(track.title)
                        .font(.headline)
                        .lineLimit(1)
                        .padding(.horizontal, 116)
                        .shadow(color: .black.opacity(0.65), radius: 5, y: 2)

                    HStack(spacing: 10) {
                        playerOverlayButton(
                            systemName: "chevron.down",
                            accessibilityLabel: "关闭 MV"
                        ) {
                            withAnimation(
                                QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion)
                            ) { dismiss() }
                        }

                        Spacer()

                        playerOverlayButton(
                            systemName: fillsScreen
                                ? "arrow.down.right.and.arrow.up.left"
                                : "arrow.up.left.and.arrow.down.right",
                            accessibilityLabel: fillsScreen ? "显示完整画面" : "铺满全屏"
                        ) {
                            withAnimation(
                                QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion)
                            ) {
                                fillsScreen.toggle()
                            }
                        }

                        playerOverlayButton(
                            systemName: enhancementMode.systemImage,
                            accessibilityLabel: enhancementMode.accessibilityLabel
                        ) {
                            cycleEnhancementMode()
                        }

                        playerOverlayButton(
                            systemName: interpolationEnabled ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack",
                            accessibilityLabel: interpolationEnabled ? "关闭 AI 补帧" : "开启 AI 补帧"
                        ) {
                            cycleFrameInterpolation()
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)

                Spacer()
            }
            .foregroundStyle(.white)
            .opacity(showsPlayerChrome ? 1 : 0)
            .allowsHitTesting(showsPlayerChrome)
            .background(alignment: .top) {
                LinearGradient(
                    colors: [.black.opacity(0.72), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 130)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            if let enhancementStatus {
                Text(enhancementStatus)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.58), in: Capsule())
                    .padding(.bottom, 22)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(
            QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion),
            value: enhancementStatus
        )
        .preferredColorScheme(.dark)
        .onAppear {
            showsPlayerChrome = true
            scheduleChromeDismissal()
            DispatchQueue.main.async {
                MVPlaybackOrientation.enter()
            }
            musicPlayer.beginVideoPlayback()
            library.recordPlay(trackID: track.id)
            subtitles = SubtitleParser.load(for: track)
            if track.lastPlaybackPosition > 1, track.lastPlaybackPosition < track.duration - 2 {
                videoPlayer.seek(to: CMTime(seconds: track.lastPlaybackPosition, preferredTimescale: 600))
            }
            videoPlayer.play()
            timeTask = Task { @MainActor in
                while !Task.isCancelled {
                    videoTime = max(videoPlayer.currentTime().seconds, 0)
                    // Subtitle timing remains responsive at 4 Hz and avoids
                    // waking the main actor five times per second.
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
        .onDisappear {
            MVPlaybackOrientation.leave()
            fastForwardTask?.cancel()
            fastForwardTask = nil
            isFastForwarding = false
            cancelEnhancementRequest()
            cancelInterpolationRequest()
            statusDismissTask?.cancel()
            statusDismissTask = nil
            chromeDismissTask?.cancel()
            chromeDismissTask = nil
            timeTask?.cancel()
            library.setPlaybackPosition(videoPlayer.currentTime().seconds, for: track.id)
            videoPlayer.pause()
            musicPlayer.endVideoPlayback()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: AVPlayerItem.failedToPlayToEndTimeNotification
            )
        ) { notification in
            guard enhancementMode != .off || interpolationEnabled,
                  let failedItem = notification.object as? AVPlayerItem,
                  failedItem === videoPlayer.currentItem
            else { return }
            fallbackToRegularPlayback(message: "AI 视频处理失败，已回退普通播放")
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            disableEnhancementForPowerPressureIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            disableEnhancementForPowerPressureIfNeeded()
        }
    }

    private func beginFastForwardPress() {
        guard fastForwardTask == nil else { return }
        guard videoPlayer.rate > 0 else { return }
        fastForwardWasPlaying = videoPlayer.rate > 0
        guard fastForwardWasPlaying else { return }
        videoPlayer.rate = 2.0
        withAnimation(QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion)) {
            isFastForwarding = true
        }
    }

    private func endFastForwardPress() {
        fastForwardTask?.cancel()
        fastForwardTask = nil
        guard isFastForwarding else { return }
        videoPlayer.rate = fastForwardWasPlaying ? 1.0 : 0.0
        fastForwardWasPlaying = false
        withAnimation(QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion)) {
            isFastForwarding = false
        }
    }

    private func revealPlayerChrome() {
        withAnimation(QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion)) {
            showsPlayerChrome = true
        }
        scheduleChromeDismissal()
    }

    private func scheduleChromeDismissal() {
        chromeDismissTask?.cancel()
        chromeDismissTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(3))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            withAnimation(QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion)) {
                showsPlayerChrome = false
            }
        }
    }

    private func cycleEnhancementMode() {
        let nextMode: MVEnhancementMode = enhancementMode == .off ? .aiRealtime : .off
        if nextMode == .off {
            cancelEnhancementRequest()
            enhancementMode = .off
            showEnhancementStatus("已关闭画质增强")
            replaceVideoItem(with: AVPlayerItem(url: Storage.mediaURL(for: track)))
            return
        }

        cancelInterpolationRequest()
        interpolationEnabled = false
        cancelEnhancementRequest()
        let requestID = UUID()
        enhancementRequestID = requestID
        showEnhancementStatus("正在检查设备和视频分辨率…", dismissAfter: nil)
        enhancementTask = Task { @MainActor in
            defer {
                if enhancementRequestID == requestID {
                    enhancementTask = nil
                }
            }
            #if targetEnvironment(simulator)
            guard enhancementRequestID == requestID, !Task.isCancelled else { return }
            enhancementMode = .off
            showEnhancementStatus("模拟器不提供实时画质增强，请在 iPad 或 Mac 上测试")
            #else
            guard #available(iOS 16.0, macCatalyst 16.0, *) else {
                guard enhancementRequestID == requestID, !Task.isCancelled else { return }
                enhancementMode = .off
                showEnhancementStatus("当前系统版本不支持实时画质增强")
                return
            }
            switch await makeSuperResolutionItem() {
            case let .unavailable(message):
                guard enhancementRequestID == requestID, !Task.isCancelled else { return }
                enhancementMode = .off
                showEnhancementStatus(message)
                return
            case let .aiReady(preparation):
                guard enhancementRequestID == requestID, !Task.isCancelled else { return }
                enhancementMode = .aiRealtime
                showEnhancementStatus("AI 实时超分已开启 · \(scaleDescription(preparation.scaleFactor))")
                replaceVideoItem(with: preparation.item)
            case let .gpuReady(preparation):
                guard enhancementRequestID == requestID, !Task.isCancelled else { return }
                enhancementMode = .gpuEnhanced
                showEnhancementStatus("GPU 画质增强已开启 · MetalFX \(scaleDescription(preparation.scaleFactor))")
                replaceVideoItem(with: preparation.item)
            case let .coreImageReady(preparation):
                guard enhancementRequestID == requestID, !Task.isCancelled else { return }
                enhancementMode = .gpuEnhanced
                showEnhancementStatus("GPU 清晰化已开启 · Lanczos + 锐化 \(scaleDescription(preparation.scaleFactor))")
                replaceVideoItem(with: preparation.item)
            }
            #endif
        }
    }

    private func cycleFrameInterpolation() {
        if interpolationEnabled {
            cancelInterpolationRequest()
            interpolationEnabled = false
            showEnhancementStatus("已关闭 AI 补帧")
            replaceVideoItem(with: AVPlayerItem(url: Storage.mediaURL(for: track)))
            return
        }

        cancelEnhancementRequest()
        enhancementMode = .off
        cancelInterpolationRequest()
        let requestID = UUID()
        interpolationRequestID = requestID
        showEnhancementStatus("正在检查视频帧率与设备性能…", dismissAfter: nil)
        interpolationTask = Task { @MainActor in
            defer {
                if interpolationRequestID == requestID {
                    interpolationTask = nil
                }
            }
            #if targetEnvironment(simulator)
            guard interpolationRequestID == requestID, !Task.isCancelled else { return }
            showEnhancementStatus("模拟器不提供 AI 实时补帧，请在 iPad 或 Mac 上测试")
            #else
            guard #available(iOS 26.0, macCatalyst 26.0, *) else {
                guard interpolationRequestID == requestID, !Task.isCancelled else { return }
                showEnhancementStatus("AI 实时补帧需要 iPadOS 26 或更高版本")
                return
            }
            switch await makeFrameInterpolationItem() {
            case let .unavailable(message):
                guard interpolationRequestID == requestID, !Task.isCancelled else { return }
                showEnhancementStatus(message)
            case let .ready(preparation):
                guard interpolationRequestID == requestID, !Task.isCancelled else { return }
                interpolationEnabled = true
                showEnhancementStatus("AI 补帧已开启 · 原生光流 \(frameRateDescription(preparation.targetFrameRate))")
                replaceVideoItem(with: preparation.item)
            }
            #endif
        }
    }

    private func cancelEnhancementRequest() {
        enhancementTask?.cancel()
        enhancementTask = nil
        enhancementRequestID = UUID()
    }

    private func cancelInterpolationRequest() {
        interpolationTask?.cancel()
        interpolationTask = nil
        interpolationRequestID = UUID()
    }

    private func fallbackToRegularPlayback(message: String) {
        cancelEnhancementRequest()
        cancelInterpolationRequest()
        enhancementMode = .off
        interpolationEnabled = false
        showEnhancementStatus(message)
        replaceVideoItem(with: AVPlayerItem(url: Storage.mediaURL(for: track)))
    }

    private func disableEnhancementForPowerPressureIfNeeded() {
        guard PlaybackPerformanceTier.current == .constrained,
              enhancementMode != .off || interpolationEnabled
        else { return }
        fallbackToRegularPlayback(message: "设备处于低电量或高温状态，已关闭 AI 视频处理")
    }

    private func showEnhancementStatus(_ message: String, dismissAfter: Duration? = .seconds(3)) {
        statusDismissTask?.cancel()
        enhancementStatus = message
        guard let dismissAfter else { return }
        statusDismissTask = Task { @MainActor in
            do {
                try await Task.sleep(for: dismissAfter)
            } catch {
                return
            }
            guard !Task.isCancelled, enhancementStatus == message else { return }
            withAnimation(QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion)) {
                enhancementStatus = nil
            }
        }
    }

    private func replaceVideoItem(with item: AVPlayerItem) {
        let currentTime = videoPlayer.currentTime()
        let shouldResume = videoPlayer.rate > 0
        videoPlayer.replaceCurrentItem(with: item)
        if currentTime.isNumeric {
            videoPlayer.seek(to: currentTime)
        }
        if shouldResume {
            videoPlayer.play()
        }
    }

    private func scaleDescription(_ scaleFactor: Float) -> String {
        if abs(scaleFactor - 2.0) < 0.001 { return "2x" }
        return String(format: "%.1fx", scaleFactor)
    }

    private func frameRateDescription(_ frameRate: Float) -> String {
        let rounded = frameRate.rounded()
        return abs(frameRate - rounded) < 0.05
            ? "\(Int(rounded))fps"
            : String(format: "%.2ffps", frameRate)
    }

    #if !targetEnvironment(simulator)
    @available(iOS 26.0, macCatalyst 26.0, *)
    private func makeFrameInterpolationItem() async -> FrameInterpolationPreparation {
        let asset = AVURLAsset(url: Storage.mediaURL(for: track))
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
              let naturalSize = try? await videoTrack.load(.naturalSize),
              let duration = try? await asset.load(.duration)
        else {
            return .unavailable("无法读取当前视频的帧率")
        }

        let width = Int(abs(naturalSize.width.rounded()))
        let height = Int(abs(naturalSize.height.rounded()))
        let sourceFrameRate = (try? await videoTrack.load(.nominalFrameRate)) ?? 0
        let policy = FrameInterpolationPolicy.evaluate(
            width: width,
            height: height,
            frameRate: sourceFrameRate
        )
        guard policy.isEligible, let targetFrameRate = policy.targetFrameRate else {
            return .unavailable(policy.reason)
        }

        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = LowLatencyFrameInterpolationCompositor.self
        composition.renderSize = CGSize(width: width, height: height)
        composition.frameDuration = CMTime(
            value: 1,
            timescale: max(Int32(targetFrameRate.rounded()), 1)
        )
        composition.sourceTrackIDForFrameTiming = videoTrack.trackID

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)]
        composition.instructions = [instruction]

        let item = AVPlayerItem(asset: asset)
        item.videoComposition = composition
        return .ready(FrameInterpolationPlayerItem(item: item, targetFrameRate: targetFrameRate))
    }

    @available(iOS 16.0, macCatalyst 16.0, *)
    private func makeSuperResolutionItem() async -> SuperResolutionPreparation {
        let asset = AVURLAsset(url: Storage.mediaURL(for: track))
        guard let videoTracks = try? await asset.loadTracks(withMediaType: .video),
              let videoTrack = videoTracks.first,
              let naturalSize = try? await videoTrack.load(.naturalSize),
              let duration = try? await asset.load(.duration)
        else {
            return .unavailable("无法读取当前视频的分辨率")
        }

        let sourceWidth = Int(abs(naturalSize.width.rounded()))
        let sourceHeight = Int(abs(naturalSize.height.rounded()))
        guard sourceWidth > 0, sourceHeight > 0 else {
            return .unavailable("当前视频没有有效的分辨率")
        }
        let nominalFrameRate = (try? await videoTrack.load(.nominalFrameRate)) ?? 30
        if PlaybackPerformanceTier.current == .high,
           #available(iOS 26.0, macCatalyst 26.0, *),
           let scaleFactor = LowLatencySuperResolutionCompositor.preferredScaleFactor(
               width: sourceWidth,
               height: sourceHeight
           ) {
            return .aiReady(
                makeEnhancedPlayerItem(
                    asset: asset,
                    videoTrack: videoTrack,
                    duration: duration,
                    compositor: LowLatencySuperResolutionCompositor.self,
                    sourceWidth: sourceWidth,
                    sourceHeight: sourceHeight,
                    scaleFactor: scaleFactor,
                    frameRate: nominalFrameRate
                )
            )
        }

        guard PlaybackPerformanceTier.current != .constrained,
              let scaleFactor = CoreImageEnhancementCompositor.preferredScaleFactor(
            width: sourceWidth,
            height: sourceHeight
        ) else {
            return .unavailable("设备处于低电量或高温状态，已保持原始画面")
        }
        return .coreImageReady(
            makeEnhancedPlayerItem(
                asset: asset,
                videoTrack: videoTrack,
                duration: duration,
                compositor: CoreImageEnhancementCompositor.self,
                sourceWidth: sourceWidth,
                sourceHeight: sourceHeight,
                scaleFactor: scaleFactor,
                frameRate: nominalFrameRate
            )
        )
    }

    @available(iOS 16.0, macCatalyst 16.0, *)
    private func makeEnhancedPlayerItem(
        asset: AVAsset,
        videoTrack: AVAssetTrack,
        duration: CMTime,
        compositor: AVVideoCompositing.Type,
        sourceWidth: Int,
        sourceHeight: Int,
        scaleFactor: Float,
        frameRate: Float
    ) -> SuperResolutionPlayerItem {
        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = compositor
        composition.renderSize = CGSize(
            width: Int((Float(sourceWidth) * scaleFactor).rounded()),
            height: Int((Float(sourceHeight) * scaleFactor).rounded())
        )
        let timescale = max(Int32(frameRate.rounded()), 1)
        composition.frameDuration = CMTime(value: 1, timescale: timescale)
        composition.sourceTrackIDForFrameTiming = videoTrack.trackID

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [
            AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        ]
        composition.instructions = [instruction]

        let item = AVPlayerItem(asset: asset)
        item.videoComposition = composition
        return SuperResolutionPlayerItem(
            item: item,
            scaleFactor: scaleFactor,
            processingDescription: "GPU 画面修复 · 去噪、边缘恢复、\(scaleDescription(scaleFactor)) 放大"
        )
    }
    #endif

    private func playerOverlayButton(
        systemName: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            revealPlayerChrome()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(QuietPressButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct ImmersiveVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let videoGravity: AVLayerVideoGravity

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.videoGravity = videoGravity
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false
        controller.view.backgroundColor = .black
        return controller
    }

    func updateUIViewController(
        _ controller: AVPlayerViewController,
        context: Context
    ) {
        controller.player = player
        guard controller.videoGravity != videoGravity else { return }
        if UIAccessibility.isReduceMotionEnabled {
            controller.videoGravity = videoGravity
            controller.view.layoutIfNeeded()
            return
        }
        UIView.animate(withDuration: 0.26) {
            controller.videoGravity = videoGravity
            controller.view.layoutIfNeeded()
        }
    }
}

#if !targetEnvironment(simulator)
@available(iOS 16.0, macCatalyst 16.0, *)
private final class CoreImageEnhancementCompositor: NSObject, AVVideoCompositing {
    private let processingQueue = DispatchQueue(
        label: "quietmusic.core-image-enhancement",
        qos: .userInitiated
    )
    private var context: CIContext?
    private var isCancelled = false
    private var pendingRequests: [ObjectIdentifier: AVAsynchronousVideoCompositionRequest] = [:]

    private static let pixelBufferAttributes: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: any Sendable](),
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        Self.pixelBufferAttributes
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        Self.pixelBufferAttributes
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        processingQueue.sync {
            finishPendingRequestsAsCancelled()
            isCancelled = false
        }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        processingQueue.async { [weak self] in
            guard let self else {
                request.finish(with: Self.processingError(code: 4, message: "GPU 清晰化合成器已释放"))
                return
            }
            self.pendingRequests[ObjectIdentifier(request)] = request
            self.process(request)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        processingQueue.sync {
            isCancelled = true
            finishPendingRequestsAsCancelled()
        }
    }

    private func process(_ request: AVAsynchronousVideoCompositionRequest) {
        guard !isCancelled else {
            finishCancelled(request)
            return
        }
        guard let sourceTrackID = request.sourceTrackIDs.first?.int32Value,
              let sourceBuffer = request.sourceFrame(byTrackID: sourceTrackID),
              let destinationBuffer = request.renderContext.newPixelBuffer(),
              let device = MTLCreateSystemDefaultDevice()
        else {
            finish(request, with: Self.processingError(code: 1, message: "无法创建 GPU 清晰化视频帧"))
            return
        }

        let sourceWidth = CVPixelBufferGetWidth(sourceBuffer)
        let sourceHeight = CVPixelBufferGetHeight(sourceBuffer)
        let destinationWidth = CVPixelBufferGetWidth(destinationBuffer)
        let destinationHeight = CVPixelBufferGetHeight(destinationBuffer)
        guard sourceWidth > 0,
              sourceHeight > 0,
              destinationWidth > sourceWidth,
              destinationHeight > sourceHeight
        else {
            finish(request, with: Self.processingError(code: 2, message: "GPU 清晰化输出尺寸无效"))
            return
        }

        let scale = CGFloat(destinationWidth) / CGFloat(sourceWidth)
        let image = CIImage(cvPixelBuffer: sourceBuffer)
            .applyingFilter(
                "CILanczosScaleTransform",
                parameters: [
                    kCIInputScaleKey: scale,
                    kCIInputAspectRatioKey: 1.0
                ]
            )
            .applyingFilter(
                "CISharpenLuminance",
                parameters: [kCIInputSharpnessKey: 0.35]
            )
            .cropped(
                to: CGRect(
                    x: 0,
                    y: 0,
                    width: destinationWidth,
                    height: destinationHeight
                )
            )

        context(for: device).render(
            image,
            to: destinationBuffer,
            bounds: CGRect(x: 0, y: 0, width: destinationWidth, height: destinationHeight),
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        if isCancelled {
            finishCancelled(request)
        } else {
            finish(request, withComposedVideoFrame: destinationBuffer)
        }
    }

    private func context(for device: MTLDevice) -> CIContext {
        if let context { return context }
        let context = CIContext(mtlDevice: device)
        self.context = context
        return context
    }

    private func finish(_ request: AVAsynchronousVideoCompositionRequest, with error: Error) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.finish(with: error)
    }

    private func finish(
        _ request: AVAsynchronousVideoCompositionRequest,
        withComposedVideoFrame buffer: CVPixelBuffer
    ) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.finish(withComposedVideoFrame: buffer)
    }

    private func finishCancelled(_ request: AVAsynchronousVideoCompositionRequest) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.finishCancelledRequest()
    }

    private func finishPendingRequestsAsCancelled() {
        let requests = Array(pendingRequests.values)
        pendingRequests.removeAll()
        requests.forEach { $0.finishCancelledRequest() }
    }

    static func preferredScaleFactor(width: Int, height: Int) -> Float? {
        guard width > 0,
              height > 0,
              MTLCreateSystemDefaultDevice() != nil
        else { return nil }
        // Preserve the source ratio while preventing a real-time output above 4K.
        let factor = min(2, 3_840 / Float(width), 2_160 / Float(height))
        return factor > 1.01 ? factor : nil
    }

    private static func processingError(code: Int, message: String) -> NSError {
        NSError(
            domain: "QuietMusic.CoreImageEnhancement",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

@available(iOS 16.0, macCatalyst 16.0, *)
private final class MetalFXSpatialCompositor: NSObject, AVVideoCompositing {
    private let processingQueue = DispatchQueue(
        label: "quietmusic.metalfx-enhancement",
        qos: .userInitiated
    )
    private var textureCache: CVMetalTextureCache?
    private var commandQueue: MTLCommandQueue?
    private var scaler: MTLFXSpatialScaler?
    private var sessionDimensions: (sourceWidth: Int, sourceHeight: Int, outputWidth: Int, outputHeight: Int)?
    private var isCancelled = false
    private var pendingRequests: [ObjectIdentifier: AVAsynchronousVideoCompositionRequest] = [:]

    private static let pixelBufferAttributes: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: any Sendable](),
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        Self.pixelBufferAttributes
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        Self.pixelBufferAttributes
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        processingQueue.sync {
            finishPendingRequestsAsCancelled()
            scaler = nil
            sessionDimensions = nil
            isCancelled = false
        }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        processingQueue.async { [weak self] in
            guard let self else {
                request.finish(with: Self.processingError(
                    code: 5,
                    message: "MetalFX 合成器已释放"
                ))
                return
            }
            self.pendingRequests[ObjectIdentifier(request)] = request
            self.process(request)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        processingQueue.sync {
            isCancelled = true
            finishPendingRequestsAsCancelled()
            scaler = nil
            sessionDimensions = nil
        }
    }

    private func process(_ request: AVAsynchronousVideoCompositionRequest) {
        guard !isCancelled else {
            finishCancelled(request)
            return
        }
        guard let sourceTrackID = request.sourceTrackIDs.first?.int32Value,
              let sourceBuffer = request.sourceFrame(byTrackID: sourceTrackID),
              let destinationBuffer = request.renderContext.newPixelBuffer(),
              let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = commandQueue(for: device)
        else {
            finish(request, with: Self.processingError(code: 1, message: "无法创建 MetalFX 视频帧"))
            return
        }

        do {
            let sourceTexture = try metalTexture(for: sourceBuffer, device: device)
            let destinationTexture = try metalTexture(for: destinationBuffer, device: device)
            guard let scaler = scaler(
                device: device,
                sourceWidth: sourceTexture.texture.width,
                sourceHeight: sourceTexture.texture.height,
                outputWidth: destinationTexture.texture.width,
                outputHeight: destinationTexture.texture.height
            ) else {
                finish(request, with: Self.processingError(code: 2, message: "此 GPU 不支持 MetalFX 画质增强"))
                return
            }

            let outputDescriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: destinationTexture.texture.width,
                height: destinationTexture.texture.height,
                mipmapped: false
            )
            outputDescriptor.usage = scaler.outputTextureUsage
            outputDescriptor.storageMode = .private
            guard let privateOutput = device.makeTexture(descriptor: outputDescriptor),
                  let commandBuffer = commandQueue.makeCommandBuffer()
            else {
                finish(request, with: Self.processingError(code: 3, message: "无法创建 MetalFX 输出纹理"))
                return
            }

            scaler.colorTexture = sourceTexture.texture
            scaler.inputContentWidth = sourceTexture.texture.width
            scaler.inputContentHeight = sourceTexture.texture.height
            scaler.outputTexture = privateOutput
            scaler.encode(commandBuffer: commandBuffer)

            guard let blit = commandBuffer.makeBlitCommandEncoder() else {
                finish(request, with: Self.processingError(code: 4, message: "无法写入 MetalFX 输出帧"))
                return
            }
            blit.copy(
                from: privateOutput,
                sourceSlice: 0,
                sourceLevel: 0,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(
                    width: privateOutput.width,
                    height: privateOutput.height,
                    depth: 1
                ),
                to: destinationTexture.texture,
                destinationSlice: 0,
                destinationLevel: 0,
                destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
            )
            blit.endEncoding()

            let resources = MetalFXFrameResources(
                source: sourceTexture,
                destination: destinationTexture,
                output: privateOutput,
                destinationBuffer: destinationBuffer
            )
            commandBuffer.addCompletedHandler { [weak self, resources] completedBuffer in
                _ = resources
                self?.processingQueue.async {
                    guard let self else { return }
                    if self.isCancelled {
                        self.finishCancelled(request)
                    } else if let error = completedBuffer.error {
                        self.finish(request, with: error)
                    } else {
                        self.finish(request, withComposedVideoFrame: resources.destinationBuffer)
                    }
                }
            }
            commandBuffer.commit()
        } catch {
            finish(request, with: error)
        }
    }

    private func commandQueue(for device: MTLDevice) -> MTLCommandQueue? {
        if let commandQueue { return commandQueue }
        commandQueue = device.makeCommandQueue()
        return commandQueue
    }

    private func metalTexture(
        for pixelBuffer: CVPixelBuffer,
        device: MTLDevice
    ) throws -> MetalFXTexture {
        if textureCache == nil {
            guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache) == kCVReturnSuccess else {
                throw Self.processingError(code: 6, message: "无法创建 Metal 纹理缓存")
            }
        }
        guard let textureCache else {
            throw Self.processingError(code: 7, message: "Metal 纹理缓存不可用")
        }

        var cvTexture: CVMetalTexture?
        let result = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            CVPixelBufferGetWidth(pixelBuffer),
            CVPixelBufferGetHeight(pixelBuffer),
            0,
            &cvTexture
        )
        guard result == kCVReturnSuccess,
              let cvTexture,
              let texture = CVMetalTextureGetTexture(cvTexture)
        else {
            throw Self.processingError(code: 8, message: "无法将视频帧转换为 Metal 纹理")
        }
        return MetalFXTexture(cvTexture: cvTexture, texture: texture)
    }

    private func scaler(
        device: MTLDevice,
        sourceWidth: Int,
        sourceHeight: Int,
        outputWidth: Int,
        outputHeight: Int
    ) -> MTLFXSpatialScaler? {
        if let sessionDimensions,
           sessionDimensions.sourceWidth == sourceWidth,
           sessionDimensions.sourceHeight == sourceHeight,
           sessionDimensions.outputWidth == outputWidth,
           sessionDimensions.outputHeight == outputHeight {
            return scaler
        }

        guard MTLFXSpatialScalerDescriptor.supportsDevice(device) else { return nil }
        let descriptor = MTLFXSpatialScalerDescriptor()
        descriptor.colorTextureFormat = .bgra8Unorm
        descriptor.outputTextureFormat = .bgra8Unorm
        descriptor.inputWidth = sourceWidth
        descriptor.inputHeight = sourceHeight
        descriptor.outputWidth = outputWidth
        descriptor.outputHeight = outputHeight
        descriptor.colorProcessingMode = .perceptual

        scaler = descriptor.makeSpatialScaler(device: device)
        guard scaler != nil else { return nil }
        sessionDimensions = (sourceWidth, sourceHeight, outputWidth, outputHeight)
        return scaler
    }

    private func finish(_ request: AVAsynchronousVideoCompositionRequest, with error: Error) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.finish(with: error)
    }

    private func finish(
        _ request: AVAsynchronousVideoCompositionRequest,
        withComposedVideoFrame buffer: CVPixelBuffer
    ) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.finish(withComposedVideoFrame: buffer)
    }

    private func finishCancelled(_ request: AVAsynchronousVideoCompositionRequest) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.finishCancelledRequest()
    }

    private func finishPendingRequestsAsCancelled() {
        let requests = Array(pendingRequests.values)
        pendingRequests.removeAll()
        requests.forEach { $0.finishCancelledRequest() }
    }

    static func preferredScaleFactor(width: Int, height: Int) -> Float? {
        guard width > 0,
              height > 0,
              let device = MTLCreateSystemDefaultDevice(),
              MTLFXSpatialScalerDescriptor.supportsDevice(device)
        else { return nil }
        // Cap the composited output at 4K to keep real-time playback within M1 iPad memory limits.
        let factor = min(2, 3_840 / Float(width), 2_160 / Float(height))
        return factor > 1.01 ? factor : nil
    }

    private static func processingError(code: Int, message: String) -> NSError {
        NSError(
            domain: "QuietMusic.MetalFX",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

@available(iOS 16.0, macCatalyst 16.0, *)
private final class MetalFXTexture: @unchecked Sendable {
    let cvTexture: CVMetalTexture
    let texture: MTLTexture

    init(cvTexture: CVMetalTexture, texture: MTLTexture) {
        self.cvTexture = cvTexture
        self.texture = texture
    }
}

@available(iOS 16.0, macCatalyst 16.0, *)
private final class MetalFXFrameResources: @unchecked Sendable {
    let source: MetalFXTexture
    let destination: MetalFXTexture
    let output: MTLTexture
    let destinationBuffer: CVPixelBuffer

    init(
        source: MetalFXTexture,
        destination: MetalFXTexture,
        output: MTLTexture,
        destinationBuffer: CVPixelBuffer
    ) {
        self.source = source
        self.destination = destination
        self.output = output
        self.destinationBuffer = destinationBuffer
    }
}

@available(iOS 26.0, macCatalyst 26.0, *)
private final class LowLatencyFrameInterpolationCompositor: NSObject, AVVideoCompositing {
    private let processingQueue = DispatchQueue(
        label: "quietmusic.frame-interpolation",
        qos: .userInitiated
    )
    private var processor: VTFrameProcessor?
    private var sessionDimensions: (width: Int, height: Int)?
    private var previousFrame: VTFrameProcessorFrame?
    private var isCancelled = false
    private var pendingRequests: [ObjectIdentifier: AVAsynchronousVideoCompositionRequest] = [:]

    private static let pixelBufferAttributes: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: [
            Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            Int(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
            Int(kCVPixelFormatType_32BGRA)
        ],
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: any Sendable]()
    ]

    var sourcePixelBufferAttributes: [String: any Sendable]? { Self.pixelBufferAttributes }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { Self.pixelBufferAttributes }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        processingQueue.sync {
            finishPendingRequestsAsCancelled()
            resetSession()
            isCancelled = false
        }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        processingQueue.async { [weak self] in
            guard let self else {
                request.finish(with: Self.processingError(code: 6, message: "AI 补帧合成器已释放"))
                return
            }
            self.pendingRequests[ObjectIdentifier(request)] = request
            self.process(request)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        processingQueue.sync {
            isCancelled = true
            finishPendingRequestsAsCancelled()
            resetSession()
        }
    }

    private func process(_ request: AVAsynchronousVideoCompositionRequest) {
        guard !isCancelled else {
            finishCancelled(request)
            return
        }
        guard let sourceTrackID = request.sourceTrackIDs.first?.int32Value,
              let sourceBuffer = request.sourceFrame(byTrackID: sourceTrackID),
              let destinationBuffer = request.renderContext.newPixelBuffer(),
              let sourceFrame = VTFrameProcessorFrame(
                  buffer: sourceBuffer,
                  presentationTimeStamp: request.compositionTime
              ),
              let destinationFrame = VTFrameProcessorFrame(
                  buffer: destinationBuffer,
                  presentationTimeStamp: request.compositionTime
              )
        else {
            finish(request, with: Self.processingError(code: 1, message: "无法创建 AI 补帧视频帧"))
            return
        }

        let width = CVPixelBufferGetWidth(sourceBuffer)
        let height = CVPixelBufferGetHeight(sourceBuffer)
        guard let processor = processor(forWidth: width, height: height) else {
            finish(request, with: Self.processingError(code: 2, message: "当前视频尺寸不支持 AI 实时补帧"))
            return
        }

        guard let previousFrame else {
            previousFrame = sourceFrame
            copy(sourceBuffer, to: destinationBuffer)
            finish(request, withComposedVideoFrame: destinationBuffer)
            return
        }

        guard request.compositionTime > previousFrame.presentationTimeStamp else {
            self.previousFrame = sourceFrame
            copy(sourceBuffer, to: destinationBuffer)
            finish(request, withComposedVideoFrame: destinationBuffer)
            return
        }

        guard let parameters = VTLowLatencyFrameInterpolationParameters(
            sourceFrame: sourceFrame,
            previousFrame: previousFrame,
            interpolationPhase: [0.5],
            destinationFrames: [destinationFrame]
        ) else {
            finish(request, with: Self.processingError(code: 3, message: "无法配置 AI 补帧参数"))
            return
        }

        self.previousFrame = sourceFrame
        let destinationBufferBox = PixelBufferBox(destinationBuffer)
        processor.process(parameters: parameters) { [weak self] _, error in
            guard let self else {
                request.finish(with: Self.processingError(code: 7, message: "AI 补帧处理器已释放"))
                return
            }
            self.processingQueue.async {
                if self.isCancelled {
                    self.finishCancelled(request)
                } else if let error {
                    self.finish(request, with: error)
                } else {
                    self.finish(request, withComposedVideoFrame: destinationBufferBox.value)
                }
            }
        }
    }

    private func processor(forWidth width: Int, height: Int) -> VTFrameProcessor? {
        if let sessionDimensions, sessionDimensions.width == width, sessionDimensions.height == height {
            return processor
        }
        resetSession()
        guard VTLowLatencyFrameInterpolationConfiguration.isSupported,
              let configuration = VTLowLatencyFrameInterpolationConfiguration(
                  frameWidth: width,
                  frameHeight: height,
                  numberOfInterpolatedFrames: 1
              )
        else { return nil }

        let newProcessor = VTFrameProcessor()
        do {
            try newProcessor.startSession(configuration: configuration)
        } catch {
            return nil
        }
        processor = newProcessor
        sessionDimensions = (width, height)
        return newProcessor
    }

    private func resetSession() {
        processor?.endSession()
        processor = nil
        sessionDimensions = nil
        previousFrame = nil
    }

    private func copy(_ source: CVPixelBuffer, to destination: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let sourceBaseAddress = CVPixelBufferGetBaseAddress(source),
              let destinationBaseAddress = CVPixelBufferGetBaseAddress(destination)
        else { return }
        let rows = min(CVPixelBufferGetHeight(source), CVPixelBufferGetHeight(destination))
        let bytesPerRow = min(CVPixelBufferGetBytesPerRow(source), CVPixelBufferGetBytesPerRow(destination))
        for row in 0..<rows {
            destinationBaseAddress
                .advanced(by: row * CVPixelBufferGetBytesPerRow(destination))
                .copyMemory(from: sourceBaseAddress.advanced(by: row * CVPixelBufferGetBytesPerRow(source)), byteCount: bytesPerRow)
        }
    }

    private func finish(_ request: AVAsynchronousVideoCompositionRequest, with error: Error) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.finish(with: error)
    }

    private func finish(_ request: AVAsynchronousVideoCompositionRequest, withComposedVideoFrame buffer: CVPixelBuffer) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.finish(withComposedVideoFrame: buffer)
    }

    private func finishCancelled(_ request: AVAsynchronousVideoCompositionRequest) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else { return }
        request.finishCancelledRequest()
    }

    private func finishPendingRequestsAsCancelled() {
        let requests = Array(pendingRequests.values)
        pendingRequests.removeAll()
        requests.forEach { $0.finishCancelledRequest() }
    }

    private static func processingError(code: Int, message: String) -> NSError {
        NSError(
            domain: "QuietMusic.FrameInterpolation",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

// Keep decoded frames in IOSurface-backed pixel buffers while Video Toolbox processes them.
@available(iOS 26.0, macCatalyst 26.0, *)
private final class LowLatencySuperResolutionCompositor: NSObject, AVVideoCompositing {
    private let processingQueue = DispatchQueue(
        label: "quietmusic.super-resolution",
        qos: .userInitiated
    )
    private var processor: VTFrameProcessor?
    private var sessionDimensions: (width: Int, height: Int, scaleFactor: Float)?
    private var isCancelled = false
    private var pendingRequests: [ObjectIdentifier: AVAsynchronousVideoCompositionRequest] = [:]

    private static let pixelBufferAttributes: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: [
            Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            Int(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
            Int(kCVPixelFormatType_32BGRA)
        ],
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: any Sendable]()
    ]

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        Self.pixelBufferAttributes
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        Self.pixelBufferAttributes
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        processingQueue.sync {
            finishPendingRequestsAsCancelled()
            processor?.endSession()
            processor = nil
            sessionDimensions = nil
            isCancelled = false
        }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        processingQueue.async { [weak self] in
            guard let self else {
                request.finish(with: NSError(
                    domain: "QuietMusic.SuperResolution",
                    code: 5,
                    userInfo: [NSLocalizedDescriptionKey: "超分辨率合成器已释放"]
                ))
                return
            }
            self.pendingRequests[ObjectIdentifier(request)] = request
            self.process(request)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        processingQueue.sync {
            isCancelled = true
            finishPendingRequestsAsCancelled()
            processor?.endSession()
            processor = nil
            sessionDimensions = nil
        }
    }

    private func process(_ request: AVAsynchronousVideoCompositionRequest) {
        guard !isCancelled else {
            finishCancelled(request)
            return
        }

        guard let sourceTrackID = request.sourceTrackIDs.first?.int32Value,
              let sourceBuffer = request.sourceFrame(byTrackID: sourceTrackID),
              let destinationBuffer = request.renderContext.newPixelBuffer()
        else {
            finish(request, with: processingError(code: 1, message: "无法创建超分辨率帧"))
            return
        }

        let sourceWidth = CVPixelBufferGetWidth(sourceBuffer)
        let sourceHeight = CVPixelBufferGetHeight(sourceBuffer)
        let scaleFactor = Float(CVPixelBufferGetWidth(destinationBuffer)) / Float(sourceWidth)
        let heightScaleFactor = Float(CVPixelBufferGetHeight(destinationBuffer)) / Float(sourceHeight)
        guard abs(scaleFactor - heightScaleFactor) < 0.001,
              let processor = processor(
                  forWidth: sourceWidth,
                  height: sourceHeight,
                  scaleFactor: scaleFactor
              )
        else {
            finish(request, with: processingError(code: 2, message: "当前视频尺寸不支持实时超分"))
            return
        }

        guard let sourceFrame = VTFrameProcessorFrame(
            buffer: sourceBuffer,
            presentationTimeStamp: request.compositionTime
        ), let destinationFrame = VTFrameProcessorFrame(
            buffer: destinationBuffer,
            presentationTimeStamp: request.compositionTime
        ) else {
            finish(request, with: processingError(code: 3, message: "视频帧不是可处理的 IOSurface 缓冲"))
            return
        }

        let parameters = VTLowLatencySuperResolutionScalerParameters(
            sourceFrame: sourceFrame,
            destinationFrame: destinationFrame
        )
        let destinationBufferBox = PixelBufferBox(destinationBuffer)
        processor.process(parameters: parameters) { [weak self] _, error in
            guard let self else {
                request.finish(with: NSError(
                    domain: "QuietMusic.SuperResolution",
                    code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "超分辨率处理器已释放"]
                ))
                return
            }
            self.processingQueue.async {
                if self.isCancelled {
                    self.finishCancelled(request)
                } else if let error {
                    self.finish(request, with: error)
                } else {
                    self.finish(request, withComposedVideoFrame: destinationBufferBox.value)
                }
            }
        }
    }

    private func finish(_ request: AVAsynchronousVideoCompositionRequest, with error: Error) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else {
            return
        }
        request.finish(with: error)
    }

    private func finish(
        _ request: AVAsynchronousVideoCompositionRequest,
        withComposedVideoFrame buffer: CVPixelBuffer
    ) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else {
            return
        }
        request.finish(withComposedVideoFrame: buffer)
    }

    private func finishCancelled(_ request: AVAsynchronousVideoCompositionRequest) {
        guard pendingRequests.removeValue(forKey: ObjectIdentifier(request)) != nil else {
            return
        }
        request.finishCancelledRequest()
    }

    private func finishPendingRequestsAsCancelled() {
        let requests = Array(pendingRequests.values)
        pendingRequests.removeAll()
        requests.forEach { $0.finishCancelledRequest() }
    }

    static func preferredScaleFactor(width: Int, height: Int) -> Float? {
        guard VTLowLatencySuperResolutionScalerConfiguration.isSupported else {
            return nil
        }
        let factors = VTLowLatencySuperResolutionScalerConfiguration
            .supportedScaleFactors(frameWidth: width, frameHeight: height)
            .filter { $0 > 1.0 }
        return factors
            .filter { $0 <= 2.0 + 0.001 }
            .max()
            ?? factors.min()
    }

    static func unavailableMessage(width: Int, height: Int) -> String {
        guard VTLowLatencySuperResolutionScalerConfiguration.isSupported else {
            return "当前设备不支持 Video Toolbox AI 实时超分"
        }
        let factors = VTLowLatencySuperResolutionScalerConfiguration
            .supportedScaleFactors(frameWidth: width, frameHeight: height)
        guard !factors.isEmpty else {
            return "\(width)x\(height) 视频没有可用 AI 超分倍率"
        }
        let factorText = factors
            .map { String(format: "%.1fx", $0) }
            .joined(separator: "、")
        return "\(width)x\(height) 视频只支持 \(factorText)，无法实时增强"
    }

    private static func supports(width: Int, height: Int, scaleFactor: Float) -> Bool {
        VTLowLatencySuperResolutionScalerConfiguration
            .supportedScaleFactors(frameWidth: width, frameHeight: height)
            .contains(where: { abs($0 - scaleFactor) < 0.001 })
    }

    private func processor(
        forWidth width: Int,
        height: Int,
        scaleFactor: Float
    ) -> VTFrameProcessor? {
        if let sessionDimensions,
           sessionDimensions.width == width,
           sessionDimensions.height == height,
           abs(sessionDimensions.scaleFactor - scaleFactor) < 0.001 {
            return processor
        }

        processor?.endSession()
        processor = nil
        sessionDimensions = nil

        guard Self.supports(width: width, height: height, scaleFactor: scaleFactor) else {
            return nil
        }

        let configuration = VTLowLatencySuperResolutionScalerConfiguration(
            frameWidth: width,
            frameHeight: height,
            scaleFactor: scaleFactor
        )
        let newProcessor = VTFrameProcessor()
        do {
            try newProcessor.startSession(configuration: configuration)
        } catch {
            return nil
        }

        processor = newProcessor
        sessionDimensions = (width, height, scaleFactor)
        return newProcessor
    }

    private func processingError(code: Int, message: String) -> NSError {
        NSError(
            domain: "QuietMusic.SuperResolution",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

private final class PixelBufferBox: @unchecked Sendable {
    let value: CVPixelBuffer

    init(_ value: CVPixelBuffer) {
        self.value = value
    }
}
#endif
