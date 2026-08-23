import SwiftUI
import UIKit
import WebKit

struct VideoGrabberView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var bilibiliSession: BilibiliSession
    @EnvironmentObject private var downloads: DownloadManager
    @State private var inputMode: GrabberInputMode = .bilibiliSearch
    @State private var urlText = ""
    @State private var searchResults: [BilibiliSearchVideo] = []
    @State private var candidates: [VideoCandidate] = []
    @State private var favoriteList: BilibiliFavoriteList?
    @State private var selectedFavoriteMediaID: String?
    @State private var selectedSearchVideoID: String?
    @State private var favoriteDownloadQuality: FavoriteDownloadQuality = .highestAvailable
    @State private var isDownloadingFavoriteList = false
    @State private var favoriteDownloadCurrent = 0
    @State private var favoriteDownloadTotal = 0
    @State private var favoriteDownloadTask: Task<Void, Never>?
    @State private var isInspecting = false
    @State private var feedback: GrabberFeedback?
    @State private var presentedSheet: VideoGrabberSheet?
    @State private var previewVideo: BilibiliSearchVideo?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                accountCard
                inputCard
                results
            }
            .frame(
                maxWidth: horizontalSizeClass != .compact ? 940 : 760,
                alignment: .leading
            )
            .padding(horizontalSizeClass != .compact ? 32 : 20)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(MusicTheme.canvas)
        .navigationTitle("B 站搜索下载")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink {
                    DownloadTasksView()
                } label: {
                    Label("下载任务", systemImage: "arrow.down.circle")
                }
            }
        }
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .bilibiliLogin:
                BilibiliLoginView()
                    .presentationDetents([.large])
            }
        }
        .sheet(item: $previewVideo) { video in
            BilibiliPreviewView(video: video)
                .presentationDetents([.large])
        }
        .task {
            await bilibiliSession.refreshLoginState()
        }
        .onChange(of: inputMode) { _, _ in
            guard !isInspecting else { return }
            candidates = []
            searchResults = []
            favoriteList = nil
            selectedFavoriteMediaID = nil
            selectedSearchVideoID = nil
            feedback = nil
        }
    }

    private var accountCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(bilibiliSession.isLoggedIn ? Color.green.opacity(0.12) : MusicTheme.accentSoft)
                Image(systemName: bilibiliSession.isLoggedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                    .foregroundStyle(bilibiliSession.isLoggedIn ? Color.green : MusicTheme.accent)
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 4) {
                Text(bilibiliSession.isLoggedIn ? "Bilibili 账号已授权" : "登录自己的 Bilibili 账号")
                    .font(.subheadline.weight(.semibold))
                Text(
                    bilibiliSession.isLoggedIn
                        ? "解析时会使用本机会话，并显示账号实际有权下载的画质。"
                        : "登录在哔哩哔哩官方网页完成，App 不会读取或保存你的密码。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
            if bilibiliSession.isLoggedIn {
                Button("退出") {
                    Task { @MainActor in
                        favoriteDownloadTask?.cancel()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            candidates = []
                            searchResults = []
                            favoriteList = nil
                            selectedFavoriteMediaID = nil
                            selectedSearchVideoID = nil
                            isDownloadingFavoriteList = false
                        }
                        await bilibiliSession.logout()
                        feedback = .success("Bilibili 本地登录会话已清除")
                    }
                }
                .buttonStyle(.bordered)
            } else {
                Button("登录授权") {
                    presentedSheet = .bilibiliLogin
                }
                .buttonStyle(.borderedProminent)
                .tint(MusicTheme.accent)
            }
        }
        .padding(15)
        .quietCard()
        .animation(
            QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion),
            value: bilibiliSession.isLoggedIn
        )
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "music.note.list")
                .font(.system(size: 38))
                .foregroundStyle(MusicTheme.accent)
            Text("搜索 Bilibili 音乐视频")
                .font(.title2.bold())
            Text("搜索歌名、歌手或专辑，自行选择视频后再读取可用画质并加入下载任务。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("输入方式", selection: $inputMode) {
                ForEach(GrabberInputMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(isInspecting || isDownloadingFavoriteList)

            HStack(spacing: 10) {
                Image(systemName: inputMode.icon)
                    .foregroundStyle(.secondary)
                TextField(inputMode.placeholder, text: $urlText)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(inputMode == .videoLink ? .never : .sentences)
                    .autocorrectionDisabled(inputMode == .videoLink)
                    .submitLabel(.search)
                    .onSubmit(performPrimaryAction)
                if inputMode == .videoLink {
                    Button {
                        if let value = UIPasteboard.general.string {
                            urlText = value
                        }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("粘贴网址")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(MusicTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 12) {
                Button(action: performPrimaryAction) {
                    HStack(spacing: 8) {
                        if isInspecting {
                            ProgressView().tint(.white).controlSize(.small)
                        } else {
                            Image(systemName: "sparkle.magnifyingglass")
                        }
                        Text(isInspecting ? inputMode.loadingTitle : inputMode.actionTitle)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .background(MusicTheme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(
                    isInspecting
                        || isDownloadingFavoriteList
                        || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )

                Text(inputMode == .bilibiliSearch ? "点选视频后才读取下载画质" : "仅下载你拥有或获授权保存的内容")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let feedback {
                Label(feedback.message, systemImage: feedback.icon)
                    .font(.footnote)
                    .foregroundStyle(feedback.color)
            }
        }
        .padding(18)
        .quietCard()
    }

    @ViewBuilder
    private var results: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !candidates.isEmpty {
                candidateResults
            } else if let favoriteList {
                favoriteListResults(favoriteList)
            }
            else if !searchResults.isEmpty {
                searchResultsView
            }
            else if favoriteList == nil && !isInspecting {
                ContentUnavailableView(
                    inputMode == .bilibiliSearch ? "搜索 Bilibili 视频" : "等待解析",
                    systemImage: "video.badge.magnifyingglass",
                    description: Text(inputMode == .bilibiliSearch
                        ? "输入歌名、歌手或专辑，选择一个视频后再读取可下载画质。"
                        : "可使用本人 Bilibili 账号实际拥有的画质权限；未开放下载、付费限制、加密流或 DRM 不会被绕过。"
                    )
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            }
        }
        .animation(
            QuietMotion.whenAllowed(QuietMotion.standard, reduceMotion: reduceMotion),
            value: favoriteList != nil
        )
        .animation(
            QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion),
            value: candidates.map(\.id)
        )
    }

    private var searchResultsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("选择要下载的视频")
                        .font(.headline)
                    Text("找到 \(searchResults.count) 个 Bilibili 结果，点整行后选择画质")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
            }

            ForEach(searchResults) { video in
                searchResultRow(video)
            }
        }
    }

    private var candidateResults: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("发现 \(candidates.count) 个可用画质")
                    .font(.headline)
                Spacer(minLength: 8)
                if favoriteList != nil || !searchResults.isEmpty {
                    Button {
                        candidates = []
                        selectedFavoriteMediaID = nil
                        selectedSearchVideoID = nil
                        feedback = .success(favoriteList == nil ? "已返回搜索结果，请选择其他视频" : "已返回收藏夹，请选择其他视频")
                    } label: {
                        Label(favoriteList == nil ? "返回结果" : "返回收藏夹", systemImage: "arrow.left")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(MusicTheme.accent)
                }
            }
            ForEach(candidates) { candidate in
                candidateRow(candidate)
            }
        }
    }

    private func searchResultRow(_ video: BilibiliSearchVideo) -> some View {
        HStack(spacing: 12) {
            Button {
                previewVideo = video
            } label: {
                searchResultArtwork(video)
                    .frame(width: 88, height: 50)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "play.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.black.opacity(0.62), in: Circle())
                            .padding(4)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("预览 \(video.title)")
            .accessibilityHint("打开 B 站官方视频预览")

            Button {
                inspectSearchVideo(video)
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(searchVideoDetail(video))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)
                    if selectedSearchVideoID == video.id && isInspecting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(QuietPressButtonStyle())
            .disabled(isInspecting || isDownloadingFavoriteList)
            .accessibilityLabel("选择 \(video.title)")
            .accessibilityHint("读取可用画质")
        }
        .padding(13)
        .background(MusicTheme.surface.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func searchResultArtwork(_ video: BilibiliSearchVideo) -> some View {
        if let thumbnailURL = video.thumbnailURL {
            AsyncImage(url: thumbnailURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    searchResultArtworkPlaceholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        } else {
            searchResultArtworkPlaceholder
        }
    }

    private var searchResultArtworkPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(MusicTheme.searchGradient)
            Image(systemName: "play.rectangle.fill")
                .foregroundStyle(MusicTheme.accent)
        }
    }

    private func searchVideoDetail(_ video: BilibiliSearchVideo) -> String {
        let plays = video.playCount > 0 ? "播放 \(formattedPlayCount(video.playCount))" : "播放未知"
        return "\(video.durationText) · \(video.uploaderName) · \(plays)"
    }

    private func formattedPlayCount(_ count: Int) -> String {
        if count >= 10_000 {
            return String(format: "%.1f 万", Double(count) / 10_000)
        }
        return "\(count)"
    }

    private func favoriteListResults(_ list: BilibiliFavoriteList) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(list.title)
                        .font(.headline)
                        .lineLimit(2)
                    Text("选择视频后再读取可用画质")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text("\(list.medias.count)/\(list.mediaCount)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Menu {
                    ForEach(FavoriteDownloadQuality.allCases) { quality in
                        Button {
                            favoriteDownloadQuality = quality
                        } label: {
                            if favoriteDownloadQuality == quality {
                                Label(quality.title, systemImage: "checkmark")
                            } else {
                                Text(quality.title)
                            }
                        }
                    }
                } label: {
                    Label(favoriteDownloadQuality.title, systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .disabled(isDownloadingFavoriteList)

                Button {
                    downloadFavoriteList(list)
                } label: {
                    HStack(spacing: 7) {
                        if isDownloadingFavoriteList {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.down.to.line.compact")
                        }
                        Text(isDownloadingFavoriteList ? "正在加入…" : "一键下载")
                    }
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(MusicTheme.accent)
                .disabled(isDownloadingFavoriteList || list.medias.isEmpty)
            }

            if isDownloadingFavoriteList {
                ProgressView(
                    value: Double(favoriteDownloadCurrent),
                    total: Double(max(favoriteDownloadTotal, 1))
                )
                Text("正在解析并加入下载任务：\(favoriteDownloadCurrent)/\(favoriteDownloadTotal)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let feedback, case .failure = feedback {
                Label(feedback.message, systemImage: feedback.icon)
                    .font(.footnote)
                    .foregroundStyle(feedback.color)
            }

            ForEach(list.medias) { media in
                favoriteMediaRow(media)
            }
        }
    }

    private func favoriteMediaRow(_ media: BilibiliFavoriteMedia) -> some View {
        Button {
            inspectFavoriteMedia(media)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(MusicTheme.accentSoft)
                    Image(systemName: "play.rectangle.fill")
                        .foregroundStyle(MusicTheme.accent)
                }
                .frame(width: 48, height: 40)

                VStack(alignment: .leading, spacing: 4) {
                    Text(media.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(favoriteMediaDetail(media))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)
                if selectedFavoriteMediaID == media.id && isInspecting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(13)
            .background(MusicTheme.surface.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isInspecting || isDownloadingFavoriteList)
    }

    private func favoriteMediaDetail(_ media: BilibiliFavoriteMedia) -> String {
        var details = [formattedDuration(media.duration)]
        if let uploaderName = media.uploaderName, !uploaderName.isEmpty {
            details.append(uploaderName)
        }
        if media.page > 1 {
            details.append("第 \(media.page) P")
        }
        details.append(media.bvid)
        return details.joined(separator: " · ")
    }

    private func formattedDuration(_ seconds: Int) -> String {
        guard seconds > 0 else { return "时长未知" }
        let minutes = seconds / 60
        let remainingSeconds = seconds % 60
        return String(format: "%02d:%02d", minutes, remainingSeconds)
    }

    private func candidateRow(_ candidate: VideoCandidate) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(MusicTheme.accentSoft)
                Image(systemName: "play.rectangle.fill")
                    .foregroundStyle(MusicTheme.accent)
            }
            .frame(width: 54, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(candidateDetail(candidate))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                download(candidate)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.down")
                    Text("加入任务")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(MusicTheme.accent)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(MusicTheme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(13)
        .background(MusicTheme.surface.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func candidateDetail(_ candidate: VideoCandidate) -> String {
        let host = candidate.url.host ?? "未知来源"
        guard
            let bytes = candidate.estimatedSize,
            !candidate.sourceDescription.contains("约 ")
        else { return "\(candidate.sourceDescription) · \(host)" }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return "\(candidate.sourceDescription) · 预计 \(size) · \(host)"
    }

    private func performPrimaryAction() {
        switch inputMode {
        case .bilibiliSearch:
            searchBilibiliVideos()
        case .videoLink:
            inspectLink()
        }
    }

    private func searchBilibiliVideos() {
        let query = urlText
        isInspecting = true
        candidates = []
        favoriteList = nil
        selectedFavoriteMediaID = nil
        selectedSearchVideoID = nil
        feedback = nil
        Task { @MainActor in
            defer { isInspecting = false }
            do {
                let cookieHeader = await bilibiliSession.cookieHeader()
                searchResults = try await VideoGrabber.searchBilibiliVideos(
                    query: query,
                    bilibiliCookieHeader: cookieHeader
                )
                feedback = .success("找到 \(searchResults.count) 个视频，请选择一个再读取画质")
            } catch is CancellationError {
                return
            } catch {
                feedback = .failure(error.localizedDescription)
            }
        }
    }

    private func inspectLink() {
        let input = urlText
        isInspecting = true
        candidates = []
        searchResults = []
        favoriteList = nil
        selectedFavoriteMediaID = nil
        selectedSearchVideoID = nil
        feedback = nil
        Task { @MainActor in
            defer { isInspecting = false }
            do {
                let cookieHeader = await bilibiliSession.cookieHeader()
                if VideoGrabber.isBilibiliFavoriteListInput(input) {
                    let list = try await VideoGrabber.inspectFavoriteList(
                        input,
                        bilibiliCookieHeader: cookieHeader
                    )
                    favoriteList = list
                    feedback = .success("已读取“\(list.title)”收藏夹，共 \(list.medias.count) 个可用视频")
                } else {
                    candidates = try await VideoGrabber.inspect(
                        input,
                        bilibiliCookieHeader: cookieHeader
                    )
                    feedback = .success("解析完成，请选择画质后下载")
                }
            } catch is CancellationError {
                return
            } catch {
                feedback = .failure(error.localizedDescription)
            }
        }
    }

    private func inspectFavoriteMedia(_ media: BilibiliFavoriteMedia) {
        guard !isInspecting else { return }
        let videoURL = media.videoURL
        selectedFavoriteMediaID = media.id
        candidates = []
        feedback = nil
        isInspecting = true
        Task { @MainActor in
            defer { isInspecting = false }
            do {
                let cookieHeader = await bilibiliSession.cookieHeader()
                candidates = try await VideoGrabber.inspect(
                    videoURL.absoluteString,
                    bilibiliCookieHeader: cookieHeader
                )
                feedback = .success("已解析“\(media.title)”，请选择画质后下载")
            } catch is CancellationError {
                return
            } catch {
                feedback = .failure(error.localizedDescription)
            }
        }
    }

    private func inspectSearchVideo(_ video: BilibiliSearchVideo) {
        guard !isInspecting else { return }
        selectedSearchVideoID = video.id
        candidates = []
        feedback = nil
        isInspecting = true
        Task { @MainActor in
            defer { isInspecting = false }
            do {
                let cookieHeader = await bilibiliSession.cookieHeader()
                candidates = try await VideoGrabber.inspect(
                    video.videoURL.absoluteString,
                    bilibiliCookieHeader: cookieHeader
                )
                feedback = .success("已解析“\(video.title)”，请选择画质后下载")
            } catch is CancellationError {
                return
            } catch {
                feedback = .failure(error.localizedDescription)
            }
        }
    }

    private func downloadFavoriteList(_ list: BilibiliFavoriteList) {
        guard !isDownloadingFavoriteList, !list.medias.isEmpty else { return }

        let medias = list.medias
        let quality = favoriteDownloadQuality
        isDownloadingFavoriteList = true
        favoriteDownloadCurrent = 0
        favoriteDownloadTotal = medias.count
        feedback = nil

        favoriteDownloadTask = Task { @MainActor in
            defer {
                isDownloadingFavoriteList = false
                favoriteDownloadTask = nil
            }

            let cookieHeader = await bilibiliSession.cookieHeader()
            var added = 0
            var duplicates = 0
            var unavailable = 0

            for (index, media) in medias.enumerated() {
                if Task.isCancelled {
                    feedback = .success("已停止加入下载任务：\(added) 个视频已加入")
                    return
                }

                favoriteDownloadCurrent = index + 1
                do {
                    let candidates = try await VideoGrabber.inspect(
                        media.videoURL.absoluteString,
                        bilibiliCookieHeader: cookieHeader
                    )
                    guard let candidate = quality.candidate(from: candidates) else {
                        unavailable += 1
                        continue
                    }
                    if downloads.add(candidate) {
                        added += 1
                    } else {
                        duplicates += 1
                    }
                } catch {
                    unavailable += 1
                }
            }

            var summary = "已加入 \(added) 个下载任务"
            if duplicates > 0 {
                summary += "，跳过 \(duplicates) 个重复任务"
            }
            if unavailable > 0 {
                summary += "，\(unavailable) 个视频没有可用的\(quality.title)下载地址"
            }
            feedback = .success(summary)
        }
    }

    private func download(_ candidate: VideoCandidate) {
        downloads.add(candidate)
        feedback = .success("已加入下载任务，可在任务列表查看速度和剩余时间")
    }
}

private enum FavoriteDownloadQuality: String, CaseIterable, Identifiable {
    case highestAvailable
    case p1080
    case p720
    case p480
    case p360

    var id: String { rawValue }

    var title: String {
        switch self {
        case .highestAvailable: "最高可用"
        case .p1080: "1080P"
        case .p720: "720P"
        case .p480: "480P"
        case .p360: "360P"
        }
    }

    private var maximumQualityID: Int? {
        switch self {
        case .highestAvailable: nil
        case .p1080: 80
        case .p720: 64
        case .p480: 32
        case .p360: 16
        }
    }

    func candidate(from candidates: [VideoCandidate]) -> VideoCandidate? {
        guard let maximumQualityID else {
            return candidates.max { ($0.qualityID ?? 0) < ($1.qualityID ?? 0) }
        }
        return candidates
            .filter { ($0.qualityID ?? 0) <= maximumQualityID }
            .max { ($0.qualityID ?? 0) < ($1.qualityID ?? 0) }
    }
}

private enum GrabberInputMode: String, CaseIterable, Identifiable {
    case bilibiliSearch
    case videoLink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bilibiliSearch: "搜索 B 站"
        case .videoLink: "粘贴链接"
        }
    }

    var placeholder: String {
        switch self {
        case .bilibiliSearch: "输入歌名、歌手或专辑"
        case .videoLink: "https://www.bilibili.com/video/BV…"
        }
    }

    var icon: String {
        switch self {
        case .bilibiliSearch: "magnifyingglass"
        case .videoLink: "link"
        }
    }

    var actionTitle: String {
        switch self {
        case .bilibiliSearch: "搜索视频"
        case .videoLink: "解析视频"
        }
    }

    var loadingTitle: String {
        switch self {
        case .bilibiliSearch: "正在搜索…"
        case .videoLink: "正在解析…"
        }
    }
}

private enum VideoGrabberSheet: String, Identifiable {
    case bilibiliLogin
    var id: String { rawValue }
}

private struct BilibiliLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: BilibiliSession
    @State private var isLoading = true
    @State private var isFinishing = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                BilibiliWebLoginView(isLoading: $isLoading)
                if isLoading {
                    ProgressView("正在打开哔哩哔哩官方页面…")
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 12)
                        .transition(.opacity)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 7) {
                    if let message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Text("请在官方页面完成登录，然后点右上角“完成授权”。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(.bar)
            }
            .navigationTitle("Bilibili 登录授权")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isFinishing ? "检测中…" : "完成授权") {
                        finishAuthorization()
                    }
                    .disabled(isFinishing)
                }
            }
        }
    }

    private func finishAuthorization() {
        isFinishing = true
        message = nil
        Task { @MainActor in
            await session.refreshLoginState()
            isFinishing = false
            if session.isLoggedIn {
                dismiss()
            } else {
                message = "尚未检测到登录状态，请完成登录后再试。"
            }
        }
    }
}

private struct BilibiliPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let video: BilibiliSearchVideo
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                BilibiliPreviewWebView(url: video.videoURL, isLoading: $isLoading)
                if isLoading {
                    ProgressView("正在打开 B 站预览…")
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 12)
                }
            }
            .navigationTitle("视频预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct BilibiliPreviewWebView: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148"
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding private var isLoading: Bool

        init(isLoading: Binding<Bool>) {
            _isLoading = isLoading
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
            isLoading = false
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation?,
            withError error: Error
        ) {
            isLoading = false
        }
    }
}

private struct BilibiliWebLoginView: UIViewRepresentable {
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        if let url = URL(string: "https://passport.bilibili.com/login") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding private var isLoading: Bool

        init(isLoading: Binding<Bool>) {
            _isLoading = isLoading
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
            isLoading = false
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation?,
            withError error: Error
        ) {
            isLoading = false
        }
    }
}

private enum GrabberFeedback {
    case success(String)
    case failure(String)

    var message: String {
        switch self {
        case let .success(value), let .failure(value): value
        }
    }

    var icon: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .failure: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .success: .green
        case .failure: .red
        }
    }
}
