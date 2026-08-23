import AVFoundation
import CryptoKit
import Foundation

private final class ExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession

    init(_ session: AVAssetExportSession) {
        self.session = session
    }
}

struct VideoCandidate: Identifiable, Hashable, Codable {
    let url: URL
    let audioURL: URL?
    let title: String
    let sourceDescription: String
    let referer: URL?
    let qualityID: Int?
    let estimatedSize: Int64?

    init(
        url: URL,
        audioURL: URL?,
        title: String,
        sourceDescription: String,
        referer: URL?,
        qualityID: Int?,
        estimatedSize: Int64? = nil
    ) {
        self.url = url
        self.audioURL = audioURL
        self.title = title
        self.sourceDescription = sourceDescription
        self.referer = referer
        self.qualityID = qualityID
        self.estimatedSize = estimatedSize
    }

    var id: String {
        "\(url.absoluteString)|\(audioURL?.absoluteString ?? "")"
    }
}

struct GrabbedVideo {
    let fileURL: URL
    let suggestedTitle: String
}

struct BilibiliFavoriteMedia: Identifiable, Hashable {
    let mediaID: Int64
    let title: String
    let duration: Int
    let bvid: String
    let page: Int
    let uploaderName: String?

    var id: String {
        "\(mediaID)-\(bvid)-\(page)"
    }

    var videoURL: URL {
        var components = URLComponents(string: "https://www.bilibili.com/video/\(bvid)/")!
        if page > 1 {
            components.queryItems = [URLQueryItem(name: "p", value: String(page))]
        }
        return components.url!
    }
}

struct BilibiliFavoriteList: Hashable {
    let title: String
    let mediaCount: Int
    let medias: [BilibiliFavoriteMedia]
}

struct BilibiliSearchVideo: Identifiable, Hashable {
    let bvid: String
    let title: String
    let durationText: String
    let uploaderName: String
    let thumbnailURL: URL?
    let playCount: Int

    var id: String { bvid }

    var videoURL: URL {
        URL(string: "https://www.bilibili.com/video/\(bvid)/")!
    }
}

enum VideoGrabber {
    private static let fileExtensions = Set(["mp4", "mov", "m4v"])

    static func searchBilibiliVideos(
        query: String,
        bilibiliCookieHeader: String? = nil
    ) async throws -> [BilibiliSearchVideo] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { throw VideoGrabberError.invalidSearchQuery }

        let searchURL = try await signedBilibiliSearchURL(query: trimmedQuery)
        let response: BilibiliSearchResponse = try await fetchJSON(
            searchURL,
            referer: URL(string: "https://www.bilibili.com/")!,
            cookieHeader: bilibiliCookieHeader
        )
        guard response.code == 0 else { throw VideoGrabberError.bilibiliSearchUnavailable }

        let results = response.data?.result ?? []
        let videos = results.compactMap(\.searchVideo)
        guard !videos.isEmpty else { throw VideoGrabberError.noBilibiliSearchResults }
        return videos
    }

    static func isBilibiliFavoriteListInput(_ input: String) -> Bool {
        guard let url = try? normalizedURL(from: input) else { return false }
        return isBilibiliFavoriteList(url)
    }

    static func inspectFavoriteList(
        _ input: String,
        bilibiliCookieHeader: String? = nil
    ) async throws -> BilibiliFavoriteList {
        let pageURL = try normalizedURL(from: input)
        try validateSecureURL(pageURL)
        guard isBilibiliFavoriteList(pageURL) else {
            throw VideoGrabberError.invalidURL
        }
        return try await inspectBilibiliFavoriteList(
            pageURL,
            cookieHeader: bilibiliCookieHeader
        )
    }

    static func inspect(
        _ input: String,
        bilibiliCookieHeader: String? = nil
    ) async throws -> [VideoCandidate] {
        let pageURL = try normalizedURL(from: input)
        try validateSecureURL(pageURL)

        if isHLS(pageURL) {
            throw VideoGrabberError.unsupportedStream
        }
        if isBilibiliVideoPage(pageURL) {
            return try await inspectBilibili(
                pageURL,
                cookieHeader: bilibiliCookieHeader
            )
        }
        if isVideoFile(pageURL) {
            let size = await estimatedContentLength(for: pageURL, referer: nil)
            return [
                VideoCandidate(
                    url: pageURL,
                    audioURL: nil,
                    title: titleFromFilename(pageURL),
                    sourceDescription: "视频直链",
                    referer: nil,
                    qualityID: nil,
                    estimatedSize: size
                )
            ]
        }

        var request = URLRequest(url: pageURL)
        request.timeoutInterval = 25
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("text/html,video/*;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw VideoGrabberError.invalidResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw VideoGrabberError.httpStatus(httpResponse.statusCode)
        }

        if httpResponse.mimeType?.lowercased().contains("mpegurl") == true {
            throw VideoGrabberError.unsupportedStream
        }

        if httpResponse.mimeType?.lowercased().hasPrefix("video/") == true {
            return [
                VideoCandidate(
                    url: httpResponse.url ?? pageURL,
                    audioURL: nil,
                    title: titleFromFilename(httpResponse.url ?? pageURL),
                    sourceDescription: httpResponse.mimeType ?? "视频文件",
                    referer: nil,
                    qualityID: nil,
                    estimatedSize: httpResponse.expectedContentLength > 0
                        ? httpResponse.expectedContentLength
                        : nil
                )
            ]
        }

        guard let html = String(data: data, encoding: .utf8) else {
            throw VideoGrabberError.unreadablePage
        }
        let pageTitle = firstMatch(
            pattern: "(?is)<title[^>]*>(.*?)</title>",
            in: html
        )
        .map(cleanText)

        var discovered: [(String, String)] = []

        for tag in matches(pattern: "(?is)<(?:video|source)\\b[^>]*>", in: html) {
            if let source = attribute("src", in: tag) {
                discovered.append((source, "网页 video 标签"))
            }
        }

        for tag in matches(pattern: "(?is)<meta\\b[^>]*>", in: html) {
            let property = attribute("property", in: tag) ?? attribute("name", in: tag)
            guard
                let property,
                property.lowercased().hasPrefix("og:video"),
                let content = attribute("content", in: tag)
            else { continue }
            discovered.append((content, "Open Graph 视频"))
        }

        for value in matches(
            pattern: #"(?i)\"(?:contentUrl|embedUrl)\"\s*:\s*\"([^\"]+)\""#,
            in: html,
            captureGroup: 1
        ) {
            discovered.append((value.replacingOccurrences(of: #"\/"#, with: "/"), "网页结构化数据"))
        }

        var seen = Set<URL>()
        var candidates: [VideoCandidate] = []
        var foundHLS = false

        for (rawValue, sourceDescription) in discovered {
            let decoded = decodeHTMLAttribute(rawValue)
            guard let url = URL(string: decoded, relativeTo: pageURL)?.absoluteURL else { continue }
            guard url.scheme?.lowercased() == "https" else { continue }
            if isHLS(url) {
                foundHLS = true
                continue
            }
            guard seen.insert(url).inserted else { continue }
            let fallbackTitle = titleFromFilename(url)
            candidates.append(
                VideoCandidate(
                    url: url,
                    audioURL: nil,
                    title: pageTitle?.isEmpty == false ? pageTitle! : fallbackTitle,
                    sourceDescription: sourceDescription,
                    referer: pageURL,
                    qualityID: nil
                )
            )
        }

        if candidates.isEmpty, foundHLS {
            throw VideoGrabberError.unsupportedStream
        }
        guard !candidates.isEmpty else {
            throw VideoGrabberError.noVideoFound
        }
        return candidates
    }

    private static func inspectBilibili(
        _ pageURL: URL,
        cookieHeader: String?
    ) async throws -> [VideoCandidate] {
        guard let bvid = bilibiliBVID(from: pageURL) else {
            throw VideoGrabberError.invalidURL
        }

        let viewURL = try endpoint(
            "https://api.bilibili.com/x/web-interface/view",
            queryItems: [URLQueryItem(name: "bvid", value: bvid)]
        )
        let viewResponse: BilibiliViewResponse = try await fetchJSON(
            viewURL,
            referer: pageURL,
            cookieHeader: cookieHeader
        )
        guard viewResponse.code == 0, let video = viewResponse.data else {
            throw VideoGrabberError.bilibiliUnavailable
        }
        guard video.rights.download == 1 else {
            throw VideoGrabberError.downloadNotAllowed
        }

        let requestedPage = URLComponents(url: pageURL, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "p" })?
            .value
            .flatMap(Int.init) ?? 1
        guard !video.pages.isEmpty else {
            throw VideoGrabberError.bilibiliUnavailable
        }
        let pageIndex = min(max(requestedPage - 1, 0), video.pages.count - 1)
        let selectedPage = video.pages[pageIndex]

        let progressiveURL = try endpoint(
            "https://api.bilibili.com/x/player/playurl",
            queryItems: [
                URLQueryItem(name: "bvid", value: bvid),
                URLQueryItem(name: "cid", value: String(selectedPage.cid)),
                URLQueryItem(name: "qn", value: "127"),
                URLQueryItem(name: "fnval", value: "1"),
                URLQueryItem(name: "fourk", value: "1")
            ]
        )
        let dashURL = try endpoint(
            "https://api.bilibili.com/x/player/playurl",
            queryItems: [
                URLQueryItem(name: "bvid", value: bvid),
                URLQueryItem(name: "cid", value: String(selectedPage.cid)),
                URLQueryItem(name: "qn", value: "127"),
                URLQueryItem(name: "fnval", value: "16"),
                URLQueryItem(name: "fnver", value: "0"),
                URLQueryItem(name: "fourk", value: "1")
            ]
        )

        let title: String
        if video.pages.count > 1, !selectedPage.part.isEmpty {
            title = "\(video.title) · \(selectedPage.part)"
        } else {
            title = video.title
        }
        let referer = URL(string: "https://www.bilibili.com/video/\(bvid)/")
        var candidates: [VideoCandidate] = []
        let authorizationLabel = cookieHeader == nil ? "公开下载" : "账号授权"

        if
            let dashResponse: BilibiliPlayResponse = try? await fetchJSON(
                dashURL,
                referer: pageURL,
                cookieHeader: cookieHeader
            ),
            dashResponse.code == 0,
            let dash = dashResponse.data?.dash,
            let audioStream = dash.audio.max(by: { $0.bandwidth < $1.bandwidth }),
            let audioURL = audioStream.secureURL
        {
            let compatibleStreams = dash.video.filter { stream in
                stream.codecid == 7
                    || stream.codecid == 12
                    || stream.codecs.hasPrefix("avc1")
                    || stream.codecs.hasPrefix("hev1")
                    || stream.codecs.hasPrefix("hvc1")
            }
            let grouped = Dictionary(grouping: compatibleStreams, by: \.id)
            for qualityID in grouped.keys.sorted(by: >) {
                guard
                    let streams = grouped[qualityID],
                    let videoStream = streams.sorted(by: preferredCodecOrder).first,
                    let videoURL = videoStream.secureURL
                else { continue }
                let estimatedBytes = Int64(
                    Double(videoStream.bandwidth + audioStream.bandwidth)
                        * Double(dash.duration) / 8
                )
                let sizeDescription = ByteCountFormatter.string(
                    fromByteCount: estimatedBytes,
                    countStyle: .file
                )
                candidates.append(
                    VideoCandidate(
                        url: videoURL,
                        audioURL: audioURL,
                        title: title,
                        sourceDescription: "Bilibili \(authorizationLabel) · \(bilibiliQuality(qualityID)) · 高品质 AAC · 约 \(sizeDescription)",
                        referer: referer,
                        qualityID: qualityID,
                        estimatedSize: estimatedBytes
                    )
                )
            }
        }

        if
            let progressiveResponse: BilibiliPlayResponse = try? await fetchJSON(
                progressiveURL,
                referer: pageURL,
                cookieHeader: cookieHeader
            ),
            progressiveResponse.code == 0,
            let playData = progressiveResponse.data,
            let streams = playData.durl,
            streams.count == 1,
            let stream = streams.first,
            let mediaURL = stream.secureURL
        {
            let sizeDescription = ByteCountFormatter.string(
                fromByteCount: stream.size,
                countStyle: .file
            )
            candidates.removeAll { $0.qualityID == playData.quality }
            candidates.append(
                VideoCandidate(
                    url: mediaURL,
                    audioURL: nil,
                    title: title,
                    sourceDescription: "Bilibili \(authorizationLabel) · \(bilibiliQuality(playData.quality)) · \(sizeDescription)",
                    referer: referer,
                    qualityID: playData.quality,
                    estimatedSize: stream.size
                )
            )
        }

        guard !candidates.isEmpty else {
            throw VideoGrabberError.bilibiliUnavailable
        }
        return candidates.sorted { ($0.qualityID ?? 0) > ($1.qualityID ?? 0) }
    }

    private static func inspectBilibiliFavoriteList(
        _ pageURL: URL,
        cookieHeader: String?
    ) async throws -> BilibiliFavoriteList {
        guard let mediaID = bilibiliFavoriteID(from: pageURL) else {
            throw VideoGrabberError.invalidURL
        }

        var page = 1
        var hasMore = true
        var title = "收藏夹"
        var mediaCount = 0
        var medias: [BilibiliFavoriteMedia] = []
        var seen = Set<String>()

        for _ in 0..<50 {
            let listURL = try endpoint(
                "https://api.bilibili.com/x/v3/fav/resource/list",
                queryItems: [
                    URLQueryItem(name: "media_id", value: String(mediaID)),
                    URLQueryItem(name: "ps", value: "40"),
                    URLQueryItem(name: "pn", value: String(page)),
                    URLQueryItem(name: "platform", value: "web")
                ]
            )
            let response: BilibiliFavoriteListResponse = try await fetchJSON(
                listURL,
                referer: pageURL,
                cookieHeader: cookieHeader
            )
            guard response.code == 0, let payload = response.data else {
                throw VideoGrabberError.bilibiliFavoriteUnavailable
            }

            if let info = payload.info {
                if !info.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    title = info.title
                }
                mediaCount = info.mediaCount
            }

            let pageMedias = payload.medias ?? []
            for media in pageMedias.compactMap(\.favoriteMedia) {
                if seen.insert(media.id).inserted {
                    medias.append(media)
                }
            }

            hasMore = payload.hasMore
            if !hasMore || pageMedias.isEmpty {
                break
            }
            page += 1
        }

        guard !medias.isEmpty, !hasMore else {
            throw VideoGrabberError.bilibiliFavoriteUnavailable
        }
        return BilibiliFavoriteList(
            title: title,
            mediaCount: mediaCount > 0 ? mediaCount : medias.count,
            medias: medias
        )
    }

    static func download(_ candidate: VideoCandidate) async throws -> GrabbedVideo {
        try validateSecureURL(candidate.url)
        if let audioURL = candidate.audioURL {
            try validateSecureURL(audioURL)
        }
        guard !isHLS(candidate.url) else {
            throw VideoGrabberError.unsupportedStream
        }

        if let audioURL = candidate.audioURL {
            async let downloadedVideo = downloadResource(
                candidate.url,
                referer: candidate.referer,
                fileExtension: "mp4"
            )
            async let downloadedAudio = downloadResource(
                audioURL,
                referer: candidate.referer,
                fileExtension: "m4a"
            )
            let (videoURL, audioURL) = try await (downloadedVideo, downloadedAudio)
            defer {
                try? FileManager.default.removeItem(at: videoURL)
                try? FileManager.default.removeItem(at: audioURL)
            }
            let mergedURL = try await merge(videoURL: videoURL, audioURL: audioURL)
            return GrabbedVideo(fileURL: mergedURL, suggestedTitle: candidate.title)
        }

        let stagingURL = try await downloadResource(
            candidate.url,
            referer: candidate.referer,
            fileExtension: nil
        )
        return GrabbedVideo(fileURL: stagingURL, suggestedTitle: candidate.title)
    }

    static func finishDownloaded(
        _ candidate: VideoCandidate,
        videoURL: URL,
        audioURL: URL?
    ) async throws -> GrabbedVideo {
        if let audioURL {
            let mergedURL = try await merge(videoURL: videoURL, audioURL: audioURL)
            return GrabbedVideo(fileURL: mergedURL, suggestedTitle: candidate.title)
        }
        return GrabbedVideo(fileURL: videoURL, suggestedTitle: candidate.title)
    }

    private static func downloadResource(
        _ url: URL,
        referer: URL?,
        fileExtension: String?
    ) async throws -> URL {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("video/*,*/*;q=0.5", forHTTPHeaderField: "Accept")
        if let referer {
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        }

        let (temporaryURL, response) = try await URLSession.shared.download(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw VideoGrabberError.invalidResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw VideoGrabberError.httpStatus(httpResponse.statusCode)
        }

        let mimeType = httpResponse.mimeType?.lowercased() ?? ""
        if mimeType.contains("mpegurl") {
            throw VideoGrabberError.unsupportedStream
        }
        let responseURL = httpResponse.url ?? url
        let pathExtension = responseURL.pathExtension.lowercased()
        guard
            fileExtension != nil
                || mimeType.hasPrefix("video/")
                || fileExtensions.contains(pathExtension)
        else {
            throw VideoGrabberError.responseIsNotVideo
        }

        let storedExtension = fileExtension
            ?? preferredExtension(for: responseURL, mimeType: mimeType)
        let stagingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("grabbed-\(UUID().uuidString)")
            .appendingPathExtension(storedExtension)
        try FileManager.default.moveItem(at: temporaryURL, to: stagingURL)
        return stagingURL
    }

    private static func estimatedContentLength(for url: URL, referer: URL?) async -> Int64? {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 15
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )
        if let referer { request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
        guard
            let (_, response) = try? await URLSession.shared.data(for: request),
            response.expectedContentLength > 0
        else { return nil }
        return response.expectedContentLength
    }

    private static func merge(videoURL: URL, audioURL: URL) async throws -> URL {
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)
        guard let sourceVideo = try await videoAsset.loadTracks(withMediaType: .video).first else {
            throw VideoGrabberError.missingVideoTrack
        }
        guard let sourceAudio = try await audioAsset.loadTracks(withMediaType: .audio).first else {
            throw VideoGrabberError.missingAudioTrack
        }
        let videoDuration = try await videoAsset.load(.duration)
        let audioDuration = try await audioAsset.load(.duration)
        let duration = CMTimeMinimum(videoDuration, audioDuration)
        let composition = AVMutableComposition()
        guard
            let videoTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ),
            let audioTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            )
        else {
            throw VideoGrabberError.cannotCreateComposition
        }
        try videoTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: duration),
            of: sourceVideo,
            at: .zero
        )
        try audioTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: duration),
            of: sourceAudio,
            at: .zero
        )
        videoTrack.preferredTransform = try await sourceVideo.load(.preferredTransform)

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("merged-\(UUID().uuidString)")
            .appendingPathExtension("mp4")
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw VideoGrabberError.cannotCreateExporter
        }
        exporter.outputURL = destination
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        let exporterBox = ExportSessionBox(exporter)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            exporterBox.session.exportAsynchronously {
                switch exporterBox.session.status {
                case .completed:
                    continuation.resume(returning: Void())
                case .cancelled:
                    continuation.resume(throwing: CancellationError())
                default:
                    continuation.resume(
                        throwing: exporterBox.session.error ?? VideoGrabberError.mergeFailed
                    )
                }
            }
        }
        return destination
    }

    private static func normalizedURL(from input: String) throws -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VideoGrabberError.invalidURL }
        let value = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: value), url.host != nil else {
            throw VideoGrabberError.invalidURL
        }
        return url
    }

    private static func isBilibiliVideoPage(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return (host == "bilibili.com" || host.hasSuffix(".bilibili.com"))
            && bilibiliBVID(from: url) != nil
    }

    private static func isBilibiliFavoriteList(_ url: URL) -> Bool {
        guard isBilibiliHost(url.host) else { return false }
        let pathComponents = url.path
            .split(separator: "/")
            .map(String.init)
            .map { $0.lowercased() }
        return pathComponents.contains("favlist") && bilibiliFavoriteID(from: url) != nil
    }

    private static func bilibiliBVID(from url: URL) -> String? {
        firstMatch(pattern: "(?i)/(BV[0-9A-Za-z]+)(?:/|$)", in: url.path)
    }

    private static func bilibiliFavoriteID(from url: URL) -> Int64? {
        guard isBilibiliHost(url.host) else { return nil }
        guard url.path.split(separator: "/").contains(where: { $0.lowercased() == "favlist" }) else {
            return nil
        }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name.lowercased() == "fid" })?
            .value
            .flatMap(Int64.init)
    }

    private static func endpoint(_ value: String, queryItems: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(string: value) else {
            throw VideoGrabberError.invalidURL
        }
        components.queryItems = queryItems
        guard let url = components.url else { throw VideoGrabberError.invalidURL }
        return url
    }

    private static func signedBilibiliSearchURL(query: String) async throws -> URL {
        let referer = URL(string: "https://www.bilibili.com/")!
        let navigationURL = URL(string: "https://api.bilibili.com/x/web-interface/nav")!
        let navigation: BilibiliNavigationResponse = try await fetchJSON(
            navigationURL,
            referer: referer,
            cookieHeader: nil
        )
        guard
            let imageKey = wbiKey(from: navigation.data?.wbiImageURL),
            let subKey = wbiKey(from: navigation.data?.wbiSubURL)
        else {
            throw VideoGrabberError.bilibiliSearchUnavailable
        }

        let parameters = [
            ("keyword", query),
            ("page", "1"),
            ("page_size", "20"),
            ("search_type", "video"),
            ("wts", String(Int(Date().timeIntervalSince1970)))
        ]
        let encodedQuery = parameters
            .sorted { $0.0 < $1.0 }
            .map { key, value in
                "\(percentEncodeWBI(key))=\(percentEncodeWBI(filteredWBIValue(value)))"
            }
            .joined(separator: "&")
        let signature = Insecure.MD5.hash(
            data: Data("\(encodedQuery)\(mixedWBIKey(imageKey + subKey))".utf8)
        )
        .map { String(format: "%02x", $0) }
        .joined()

        guard var components = URLComponents(string: "https://api.bilibili.com/x/web-interface/wbi/search/type") else {
            throw VideoGrabberError.bilibiliSearchUnavailable
        }
        components.percentEncodedQuery = "\(encodedQuery)&w_rid=\(signature)"
        guard let url = components.url else { throw VideoGrabberError.bilibiliSearchUnavailable }
        return url
    }

    private static func wbiKey(from urlString: String?) -> String? {
        guard
            let urlString,
            let url = URL(string: urlString)
        else { return nil }
        let key = url.deletingPathExtension().lastPathComponent
        return key.isEmpty ? nil : key
    }

    private static func mixedWBIKey(_ source: String) -> String {
        let indices = [
            46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
            27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
            37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
            22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52
        ]
        let characters = Array(source)
        return String(indices.compactMap { characters.indices.contains($0) ? characters[$0] : nil }.prefix(32))
    }

    private static func filteredWBIValue(_ value: String) -> String {
        value.replacingOccurrences(of: #"[!'()*]"#, with: "", options: .regularExpression)
    }

    private static func percentEncodeWBI(_ value: String) -> String {
        value.utf8.map { byte in
            switch byte {
            case 45, 46, 48...57, 65...90, 95, 97...122, 126:
                String(UnicodeScalar(byte))
            default:
                String(format: "%%%02X", byte)
            }
        }
        .joined()
    }

    private static func fetchJSON<T: Decodable>(
        _ url: URL,
        referer: URL,
        cookieHeader: String?
    ) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookieHeader, isBilibiliHost(url.host) {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw VideoGrabberError.invalidResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw VideoGrabberError.httpStatus(httpResponse.statusCode)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw VideoGrabberError.bilibiliUnavailable
        }
    }

    private static func bilibiliQuality(_ quality: Int) -> String {
        switch quality {
        case 127: "8K"
        case 126: "杜比视界"
        case 120: "4K"
        case 116: "1080P 60帧"
        case 112: "1080P+"
        case 80: "1080P"
        case 64: "720P"
        case 32: "480P"
        case 16: "360P"
        case 6: "240P"
        default: "360P"
        }
    }

    private static func preferredCodecOrder(
        _ lhs: BilibiliPlayResponse.DashStream,
        _ rhs: BilibiliPlayResponse.DashStream
    ) -> Bool {
        let lhsRank = codecRank(lhs)
        let rhsRank = codecRank(rhs)
        if lhsRank == rhsRank { return lhs.bandwidth > rhs.bandwidth }
        return lhsRank < rhsRank
    }

    private static func codecRank(_ stream: BilibiliPlayResponse.DashStream) -> Int {
        if stream.codecid == 7 || stream.codecs.hasPrefix("avc1") { return 0 }
        if stream.codecid == 12
            || stream.codecs.hasPrefix("hev1")
            || stream.codecs.hasPrefix("hvc1") { return 1 }
        return 2
    }

    private static func isBilibiliHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "bilibili.com" || host.hasSuffix(".bilibili.com")
    }

    private static func validateSecureURL(_ url: URL) throws {
        guard url.scheme?.lowercased() == "https" else {
            throw VideoGrabberError.httpsRequired
        }
    }

    private static func isVideoFile(_ url: URL) -> Bool {
        fileExtensions.contains(url.pathExtension.lowercased())
    }

    private static func isHLS(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "m3u8"
    }

    private static func titleFromFilename(_ url: URL) -> String {
        let value = url.deletingPathExtension().lastPathComponent
            .removingPercentEncoding ?? url.deletingPathExtension().lastPathComponent
        return value.isEmpty ? "网络视频" : value
    }

    private static func preferredExtension(for url: URL, mimeType: String) -> String {
        let ext = url.pathExtension.lowercased()
        if fileExtensions.contains(ext) { return ext }
        switch mimeType {
        case "video/quicktime": return "mov"
        case "video/x-m4v": return "m4v"
        default: return "mp4"
        }
    }

    private static func matches(
        pattern: String,
        in text: String,
        captureGroup: Int = 0
    ) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            guard
                captureGroup < match.numberOfRanges,
                let resultRange = Range(match.range(at: captureGroup), in: text)
            else { return nil }
            return String(text[resultRange])
        }
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        matches(pattern: pattern, in: text, captureGroup: 1).first
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let escapedName = NSRegularExpression.escapedPattern(for: name)
        let pattern = "(?i)\\b\(escapedName)\\s*=\\s*[\\\"']([^\\\"']+)[\\\"']"
        return firstMatch(pattern: pattern, in: tag)
    }

    private static func decodeHTMLAttribute(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "\\u0026", with: "&")
    }

    private static func cleanText(_ value: String) -> String {
        decodeHTMLAttribute(
            value.replacingOccurrences(
                of: "<[^>]+>",
                with: "",
                options: .regularExpression
            )
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum VideoGrabberError: LocalizedError {
    case invalidURL
    case invalidSearchQuery
    case httpsRequired
    case invalidResponse
    case httpStatus(Int)
    case unreadablePage
    case noVideoFound
    case unsupportedStream
    case responseIsNotVideo
    case bilibiliUnavailable
    case bilibiliSearchUnavailable
    case noBilibiliSearchResults
    case bilibiliFavoriteUnavailable
    case downloadNotAllowed
    case segmentedVideoUnsupported
    case missingVideoTrack
    case missingAudioTrack
    case cannotCreateComposition
    case cannotCreateExporter
    case mergeFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "请输入完整、有效的视频或网页地址"
        case .invalidSearchQuery:
            "请输入要搜索的歌名、歌手或专辑"
        case .httpsRequired:
            "为了安全，目前只支持 HTTPS 地址"
        case .invalidResponse:
            "服务器返回了无法识别的响应"
        case let .httpStatus(code):
            "服务器请求失败（HTTP \(code)）"
        case .unreadablePage:
            "无法读取网页内容"
        case .noVideoFound:
            "没有发现可直接下载的视频。动态网页、登录内容和 blob 地址暂不支持"
        case .unsupportedStream:
            "发现了 HLS 流媒体。当前版本暂不下载 HLS、加密视频或 DRM 内容"
        case .responseIsNotVideo:
            "下载地址返回的不是可识别的视频文件"
        case .bilibiliUnavailable:
            "Bilibili 暂时没有返回可用的公开下载地址，请稍后重试"
        case .bilibiliSearchUnavailable:
            "Bilibili 搜索暂时不可用，请稍后重试"
        case .noBilibiliSearchResults:
            "没有找到相关 Bilibili 视频，请换一个关键词"
        case .bilibiliFavoriteUnavailable:
            "Bilibili 收藏夹暂时无法读取，可能已被删除、设为私密或暂时不可用"
        case .downloadNotAllowed:
            "该 Bilibili 视频没有开放下载，App 不会绕过平台限制"
        case .segmentedVideoUnsupported:
            "该 Bilibili 视频由多个旧式分段组成，当前版本暂不支持合并"
        case .missingVideoTrack:
            "下载内容中没有可合并的视频轨道"
        case .missingAudioTrack:
            "下载内容中没有可合并的音频轨道"
        case .cannotCreateComposition, .cannotCreateExporter, .mergeFailed:
            "视频与音频合并失败，请重新解析后再试"
        }
    }
}

private struct BilibiliFavoriteListResponse: Decodable {
    let code: Int
    let data: Payload?

    struct Payload: Decodable {
        let hasMore: Bool
        let info: Info?
        let medias: [Media]?

        private enum CodingKeys: String, CodingKey {
            case hasMore = "has_more"
            case info
            case medias
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            hasMore = try container.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
            info = try container.decodeIfPresent(Info.self, forKey: .info)
            medias = try container.decodeIfPresent([Media].self, forKey: .medias)
        }
    }

    struct Info: Decodable {
        let title: String
        let mediaCount: Int

        private enum CodingKeys: String, CodingKey {
            case title
            case mediaCount = "media_count"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decodeIfPresent(String.self, forKey: .title) ?? "收藏夹"
            mediaCount = try container.decodeIfPresent(Int.self, forKey: .mediaCount) ?? 0
        }
    }

    struct Media: Decodable {
        let id: Int64?
        let title: String?
        let duration: Int?
        let bvid: String?
        let bvID: String?
        let page: Int?
        let upper: Upper?

        private enum CodingKeys: String, CodingKey {
            case id
            case title
            case duration
            case bvid
            case bvID = "bv_id"
            case page
            case upper
        }

        var favoriteMedia: BilibiliFavoriteMedia? {
            guard
                let rawBVID = bvid ?? bvID,
                let normalizedBVID = normalizedBVID(rawBVID)
            else { return nil }
            return BilibiliFavoriteMedia(
                mediaID: id ?? 0,
                title: title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? title!
                    : "未命名视频",
                duration: max(duration ?? 0, 0),
                bvid: normalizedBVID,
                page: max(page ?? 1, 1),
                uploaderName: upper?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        private func normalizedBVID(_ value: String) -> String? {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.range(of: #"^BV[0-9A-Za-z]+$"#, options: .regularExpression) != nil else {
                return nil
            }
            return trimmed
        }
    }

    struct Upper: Decodable {
        let name: String?
    }
}

private struct BilibiliNavigationResponse: Decodable {
    let data: Payload?

    struct Payload: Decodable {
        let wbiImageURL: String?
        let wbiSubURL: String?

        private enum CodingKeys: String, CodingKey {
            case wbiImage = "wbi_img"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let image = try container.decodeIfPresent(WBIImage.self, forKey: .wbiImage)
            wbiImageURL = image?.imageURL
            wbiSubURL = image?.subURL
        }
    }

    struct WBIImage: Decodable {
        let imageURL: String?
        let subURL: String?

        private enum CodingKeys: String, CodingKey {
            case imageURL = "img_url"
            case subURL = "sub_url"
        }
    }
}

private struct BilibiliSearchResponse: Decodable {
    let code: Int
    let data: Payload?

    struct Payload: Decodable {
        let result: [Result]?
    }

    struct Result: Decodable {
        let bvid: String?
        let title: String?
        let duration: String?
        let author: String?
        let pic: String?
        let play: Int?

        var searchVideo: BilibiliSearchVideo? {
            guard let bvid = normalizedBVID(bvid) else { return nil }
            let cleanedTitle = cleanHTML(title ?? "")
            let title = cleanedTitle.isEmpty ? "未命名视频" : cleanedTitle
            let thumbnailURL = normalizedThumbnailURL(pic)
            return BilibiliSearchVideo(
                bvid: bvid,
                title: title,
                durationText: duration?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? duration!
                    : "时长未知",
                uploaderName: author?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? author!
                    : "未知上传者",
                thumbnailURL: thumbnailURL,
                playCount: max(play ?? 0, 0)
            )
        }

        private func normalizedBVID(_ value: String?) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.range(of: #"^BV[0-9A-Za-z]+$"#, options: .regularExpression) != nil else {
                return nil
            }
            return trimmed
        }

        private func normalizedThumbnailURL(_ value: String?) -> URL? {
            guard var value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
                return nil
            }
            if value.hasPrefix("//") { value = "https:" + value }
            return URL(string: value)
        }

        private func cleanHTML(_ value: String) -> String {
            value
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

private struct BilibiliViewResponse: Decodable {
    let code: Int
    let data: VideoData?

    struct VideoData: Decodable {
        let title: String
        let rights: Rights
        let pages: [Page]
    }

    struct Rights: Decodable {
        let download: Int
    }

    struct Page: Decodable {
        let cid: Int64
        let part: String
    }
}

private struct BilibiliPlayResponse: Decodable {
    let code: Int
    let data: PlayData?

    struct PlayData: Decodable {
        let quality: Int
        let durl: [Stream]?
        let dash: Dash?
    }

    struct Stream: Decodable {
        let url: String
        let backupURL: [String]
        let size: Int64

        private enum CodingKeys: String, CodingKey {
            case url
            case backupURL = "backup_url"
            case size
        }

        var secureURL: URL? {
            ([url] + backupURL)
                .compactMap(URL.init(string:))
                .first { $0.scheme?.lowercased() == "https" }
        }
    }

    struct Dash: Decodable {
        let duration: Int
        let video: [DashStream]
        let audio: [DashStream]
    }

    struct DashStream: Decodable {
        let id: Int
        let baseURL: String
        let backupURL: [String]
        let bandwidth: Int
        let codecs: String
        let codecid: Int

        private enum CodingKeys: String, CodingKey {
            case id
            case baseURL = "baseUrl"
            case backupURL = "backupUrl"
            case bandwidth
            case codecs
            case codecid
        }

        var secureURL: URL? {
            ([baseURL] + backupURL)
                .compactMap(URL.init(string:))
                .first { $0.scheme?.lowercased() == "https" }
        }
    }
}
