import Foundation
import AVFoundation
#if canImport(SherpaOnnxC)
import SherpaOnnxC
#endif

@MainActor
final class LyricsModelDownloadProgress: ObservableObject {
    static let shared = LyricsModelDownloadProgress()

    enum State: Equatable {
        case idle
        case preparing
        case downloading(fileName: String, fileIndex: Int, fileCount: Int, receivedBytes: Int64, expectedBytes: Int64)
        case finished
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    var isDownloading: Bool {
        switch state {
        case .preparing, .downloading: true
        default: false
        }
    }

    var fractionCompleted: Double? {
        guard case let .downloading(_, _, _, received, expected) = state, expected > 0 else { return nil }
        return min(1, Double(received) / Double(expected))
    }

    var title: String {
        switch state {
        case .idle:
            return "模型尚未下载"
        case .preparing:
            return "正在准备模型下载"
        case let .downloading(fileName, index, count, _, _):
            return "正在下载 \(fileName)（\(index)/\(count)）"
        case .finished:
            return "完整 AED 模型已安装"
        case .failed:
            return "模型下载未完成"
        }
    }

    var detail: String {
        switch state {
        case .idle:
            return "完整 FireRedASR2 AED INT8 模型约 1.2 GB，仅需下载一次"
        case .preparing:
            return "正在检查本机存储空间并创建下载目录"
        case let .downloading(_, _, _, received, expected):
            if expected > 0 {
                return "\(Self.format(received)) / \(Self.format(expected))"
            }
            return "已下载 \(Self.format(received))"
        case .finished:
            return "可离线为本地歌曲生成歌词"
        case let .failed(message):
            return message
        }
    }

    func beginPreparation() { state = .preparing }

    func beginFile(name: String, index: Int, count: Int) {
        state = .downloading(fileName: name, fileIndex: index, fileCount: count, receivedBytes: 0, expectedBytes: 0)
    }

    func update(receivedBytes: Int64, expectedBytes: Int64) {
        guard case let .downloading(name, index, count, _, _) = state else { return }
        state = .downloading(
            fileName: name,
            fileIndex: index,
            fileCount: count,
            receivedBytes: receivedBytes,
            expectedBytes: expectedBytes
        )
    }

    func finish() { state = .finished }
    func fail(_ error: Error) { state = .failed(error.localizedDescription) }

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

@MainActor
final class LyricsGenerationProgress: ObservableObject {
    static let shared = LyricsGenerationProgress()

    enum State: Equatable {
        case idle
        case decodingAudio
        case recognizing(completed: Int, total: Int, resumed: Bool)
        case finalizing
    }

    @Published private(set) var state: State = .idle

    var fractionCompleted: Double? {
        guard case let .recognizing(completed, total, _) = state, total > 0 else { return nil }
        return min(1, Double(completed) / Double(total))
    }

    var title: String {
        switch state {
        case .idle: "准备生成歌词"
        case .decodingAudio: "正在准备音频"
        case let .recognizing(completed, total, resumed):
            resumed ? "正在继续识别 \(completed)/\(total) 段" : "正在识别 \(completed)/\(total) 段"
        case .finalizing: "正在整理并保存歌词"
        }
    }

    var detail: String {
        switch state {
        case .idle: ""
        case .decodingAudio: "正在将本地音频转换为识别所需格式"
        case let .recognizing(_, _, resumed):
            resumed ? "已从本机缓存恢复，已完成片段无需再次识别" : "模型正在使用多核处理每段约 10 秒的音频"
        case .finalizing: "正在生成 LRC 时间轴"
        }
    }

    func begin() { state = .decodingAudio }
    func recognize(completed: Int, total: Int, resumed: Bool = false) {
        state = .recognizing(completed: completed, total: total, resumed: resumed)
    }
    func finalize() { state = .finalizing }
    func reset() { state = .idle }
}

/// Owns AI lyric generation independently from the song actions screen.
/// The singleton stays alive for the lifetime of the app, so dismissing the
/// sheet or navigating to another tab does not cancel the active job.
@MainActor
final class LyricsGenerationCoordinator: ObservableObject {
    static let shared = LyricsGenerationCoordinator()

    @Published private(set) var activeTrackID: UUID?
    @Published private(set) var message: String?
    @Published private(set) var isRunning = false
    @Published private(set) var isInstallingModel = false

    private var task: Task<Void, Never>?

    func start(track: Track, library: MusicLibrary, player: PlayerController) {
        guard task == nil else { return }

        activeTrackID = track.id
        message = nil
        isRunning = true
        isInstallingModel = !LocalLyricsGenerator.isOnDeviceModelInstalled

        task = Task { @MainActor [weak self] in
            do {
                if !LocalLyricsGenerator.isOnDeviceModelInstalled {
                    try await LocalLyricsGenerator.installOnDeviceModel()
                }
                self?.isInstallingModel = false

                guard !Task.isCancelled else { throw CancellationError() }
                let lrc = try await LocalLyricsGenerator.generate(for: track)
                try library.saveLyricsText(lrc, for: track.id)
                LocalLyricsGenerator.clearGenerationCache(for: track)
                player.refreshCurrentTrack()
                self?.message = "《\(track.title)》歌词已生成，可继续校对时间轴"
            } catch is CancellationError {
                self?.message = "AI 歌词生成已暂停，可再次点击继续"
            } catch {
                if self?.isInstallingModel == true {
                    LocalLyricsGenerator.downloadProgress.fail(error)
                }
                self?.message = "AI 歌词失败：\(error.localizedDescription)"
            }

            LocalLyricsGenerator.generationProgress.reset()
            self?.isInstallingModel = false
            self?.isRunning = false
            self?.task = nil
        }
    }

    func cancel() {
        task?.cancel()
    }
}

enum LocalLyricsGenerator {
    static let downloadProgress = LyricsModelDownloadProgress.shared
    static let generationProgress = LyricsGenerationProgress.shared
    private static var onDeviceModelDirectory: URL {
        Storage.documents
            .appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent("FireRedASR2-AED-INT8", isDirectory: true)
    }

    private static let onDeviceModelFiles = [
        ("encoder.int8.onnx", "https://hf-mirror.com/csukuangfj2/sherpa-onnx-fire-red-asr2-zh_en-int8-2026-02-26/resolve/main/encoder.int8.onnx"),
        ("decoder.int8.onnx", "https://hf-mirror.com/csukuangfj2/sherpa-onnx-fire-red-asr2-zh_en-int8-2026-02-26/resolve/main/decoder.int8.onnx"),
        ("tokens.txt", "https://hf-mirror.com/csukuangfj2/sherpa-onnx-fire-red-asr2-zh_en-int8-2026-02-26/resolve/main/tokens.txt")
    ]

    private static let modelInstallLock = ModelInstallLock()

    static var isOnDeviceModelInstalled: Bool {
        FileManager.default.fileExists(atPath: modelMarkerURL.path) &&
        onDeviceModelFiles.allSatisfy {
            FileManager.default.fileExists(atPath: onDeviceModelDirectory.appendingPathComponent($0.0).path)
        }
    }

    static func installOnDeviceModel() async throws {
        try await modelInstallLock.install()
    }

    private static var modelMarkerURL: URL {
        onDeviceModelDirectory.appendingPathComponent(".complete")
    }

    private final class ModelInstallLock: @unchecked Sendable {
        private let lock = NSLock()
        private var activeTask: Task<Void, Error>?

        func install() async throws {
            lock.lock()
            if LocalLyricsGenerator.isOnDeviceModelInstalled {
                lock.unlock()
                return
            }
            if let activeTask {
                lock.unlock()
                try await activeTask.value
                return
            }
            let task = Task { try await Self.downloadModel() }
            activeTask = task
            lock.unlock()
            defer {
                lock.lock()
                activeTask = nil
                lock.unlock()
            }
            try await task.value
        }

        private static func downloadModel() async throws {
            let manager = FileManager.default
            let directory = LocalLyricsGenerator.onDeviceModelDirectory
            let staging = directory
                .deletingLastPathComponent()
                .appendingPathComponent("FireRedASR2-AED-INT8.installing", isDirectory: true)
            await MainActor.run { LocalLyricsGenerator.downloadProgress.beginPreparation() }
            try? manager.removeItem(at: staging)
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? manager.removeItem(at: staging) }
            for (index, file) in LocalLyricsGenerator.onDeviceModelFiles.enumerated() {
                let (name, address) = file
                let destination = staging.appendingPathComponent(name)
                await MainActor.run {
                    LocalLyricsGenerator.downloadProgress.beginFile(
                        name: name,
                        index: index + 1,
                        count: LocalLyricsGenerator.onDeviceModelFiles.count
                    )
                }
                try await ModelFileDownloader.download(
                    from: URL(string: address)!,
                    to: destination,
                    progress: LocalLyricsGenerator.downloadProgress
                )
            }
            guard LocalLyricsGenerator.onDeviceModelFiles.allSatisfy({
                manager.fileExists(atPath: staging.appendingPathComponent($0.0).path)
            }) else {
                throw LocalLyricsGeneratorError.modelDownloadFailed
            }
            try? manager.removeItem(at: directory)
            try manager.moveItem(at: staging, to: directory)
            try Data("FireRedASR2-AED-INT8-v2".utf8)
                .write(to: LocalLyricsGenerator.modelMarkerURL, options: .atomic)
            await MainActor.run { LocalLyricsGenerator.downloadProgress.finish() }
        }
    }

    static func generate(for track: Track) async throws -> String {
        let mediaURL = Storage.mediaURL(for: track)
        await MainActor.run { generationProgress.begin() }
        return try await Task.detached(priority: .utility) {
            guard isOnDeviceModelInstalled else {
                throw LocalLyricsGeneratorError.modelNotInstalled
            }
            #if canImport(SherpaOnnxC)
            let model = try FireRedASR2Model.local()
            let lyrics = try await model.generateLRC(mediaURL: mediaURL, track: track)
            await MainActor.run { generationProgress.finalize() }
            return lyrics
            #else
            throw LocalLyricsGeneratorError.runtimeUnavailable
            #endif
        }.value
    }

    static func clearGenerationCache(for track: Track) {
        try? FileManager.default.removeItem(at: generationCacheURL(for: track))
    }

    private static func generationCacheURL(for track: Track) -> URL {
        Storage.documents
            .appendingPathComponent("Lyrics", isDirectory: true)
            .appendingPathComponent(".ai-generation-cache", isDirectory: true)
            .appendingPathComponent("\(track.id.uuidString).json")
    }

    #if canImport(SherpaOnnxC)
    private struct FireRedASR2Model {
        let directory: URL

        static func local() throws -> FireRedASR2Model {
            let directory = onDeviceModelDirectory
            let encoder = directory.appendingPathComponent("encoder.int8.onnx")
            let decoder = directory.appendingPathComponent("decoder.int8.onnx")
            let tokens = directory.appendingPathComponent("tokens.txt")
            guard FileManager.default.fileExists(atPath: encoder.path),
                  FileManager.default.fileExists(atPath: decoder.path),
                  FileManager.default.fileExists(atPath: tokens.path) else {
                throw LocalLyricsGeneratorError.modelNotInstalled
            }
            return FireRedASR2Model(directory: directory)
        }

        func generateLRC(mediaURL: URL, track: Track) async throws -> String {
            let samples = try Self.samples(from: mediaURL)
            // AED attention memory grows quadratically with utterance length.
            // A complete model already occupies most available memory on iPad,
            // so reuse one recognizer and let ONNX Runtime use its CPU threads.
            let chunkSize = 10 * 16_000
            let totalChunks = Int(ceil(Double(samples.count) / Double(chunkSize)))
            let cacheURL = LocalLyricsGenerator.generationCacheURL(for: track)
            var cache = LyricsGenerationCache.load(
                from: cacheURL,
                mediaFilename: track.mediaFilename,
                sampleCount: samples.count,
                chunkSize: chunkSize,
                totalChunks: totalChunks
            )
            let recognizer = try LocalSherpaOfflineRecognizer(
                encoder: directory.appendingPathComponent("encoder.int8.onnx").path,
                decoder: directory.appendingPathComponent("decoder.int8.onnx").path,
                tokens: directory.appendingPathComponent("tokens.txt").path,
                numThreads: Self.recognitionThreadCount
            )
            var allText = ""
            var lrcChunks: [String] = []
            var completed = cache.chunks.count
            await MainActor.run {
                LyricsGenerationProgress.shared.recognize(
                    completed: completed,
                    total: totalChunks,
                    resumed: completed > 0
                )
            }
            for index in 0..<totalChunks {
                if cache.chunks[String(index)] != nil { continue }
                try Task.checkCancellation()
                let start = index * chunkSize
                let end = min(start + chunkSize, samples.count)
                let result = try recognizer.decode(samples: Array(samples[start..<end]), sampleRate: 16_000)
                if !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    cache.chunks[String(index)] = Self.makeLRC(
                        text: result.text,
                        tokens: result.tokens,
                        timestamps: result.timestamps,
                        windowStartTime: Double(start) / 16_000,
                        windowDuration: Double(end - start) / 16_000,
                        outputStartTime: Double(start) / 16_000,
                        outputDuration: Double(end - start) / 16_000
                    )
                } else {
                    // Cache silent windows too, so a resumed job does not keep
                    // spending time on the same non-lyric section.
                    cache.chunks[String(index)] = ""
                }
                try cache.save(to: cacheURL)
                completed += 1
                Task { @MainActor in
                    LyricsGenerationProgress.shared.recognize(completed: completed, total: totalChunks)
                }
            }
            for index in 0..<totalChunks {
                guard let chunk = cache.chunks[String(index)], !chunk.isEmpty else { continue }
                lrcChunks.append(chunk)
                allText += chunk
            }
            guard !allText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LocalLyricsGeneratorError.noLyrics
            }
            return lrcChunks.joined()
        }

        private static var recognitionThreadCount: Int {
            let process = ProcessInfo.processInfo
            // Keep recognition responsive without occupying every performance
            // core. Low Power Mode and thermal pressure take the cooler path.
            switch process.thermalState {
            case .serious, .critical:
                return 2
            case .fair:
                return 2
            default:
                return process.isLowPowerModeEnabled
                    ? 2
                    : min(4, max(2, process.activeProcessorCount - 1))
            }
        }

        private static func samples(from url: URL) throws -> [Float] {
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw LocalLyricsGeneratorError.mediaMissing
            }
            let asset = AVURLAsset(url: url)
            guard let track = asset.tracks(withMediaType: .audio).first else {
                throw LocalLyricsGeneratorError.audioConversionFailed
            }
            let reader = try AVAssetReader(asset: asset)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw LocalLyricsGeneratorError.audioConversionFailed }
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? LocalLyricsGeneratorError.audioConversionFailed }

            var samples: [Float] = []
            while let sampleBuffer = output.copyNextSampleBuffer() {
                guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                var length = 0
                var pointer: UnsafeMutablePointer<Int8>?
                let status = CMBlockBufferGetDataPointer(dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer)
                guard status == kCMBlockBufferNoErr, let pointer else { continue }
                let count = length / MemoryLayout<Float>.size
                samples.append(contentsOf: UnsafeBufferPointer(start: UnsafeRawPointer(pointer).assumingMemoryBound(to: Float.self), count: count))
                CMSampleBufferInvalidate(sampleBuffer)
            }
            guard !samples.isEmpty, reader.status == .completed else {
                throw reader.error ?? LocalLyricsGeneratorError.audioConversionFailed
            }
            return samples
        }

        private static func makeLRC(
            text: String,
            tokens: [String],
            timestamps: [Float],
            windowStartTime: Double,
            windowDuration: Double,
            outputStartTime: Double,
            outputDuration: Double
        ) -> String {
            let units = tokens.isEmpty ? Array(text.replacingOccurrences(of: " ", with: "")).map(String.init) : tokens
            guard !units.isEmpty else { return "" }
            let count = min(units.count, timestamps.count)
            guard count > 0 else {
                return makeApproximateLRC(
                    from: text,
                    windowStartTime: windowStartTime,
                    windowDuration: windowDuration,
                    outputStartTime: outputStartTime,
                    outputDuration: outputDuration
                )
            }
            var lines: [String] = []
            var line = ""
            var lineTime = 0.0
            for index in 0..<count {
                if line.isEmpty { lineTime = windowStartTime + Double(timestamps[index]) }
                line.append(units[index])
                if line.count >= 14 || units[index] == "，" || units[index] == "。" || units[index] == "！" || units[index] == "？" {
                    if lineTime >= outputStartTime, lineTime < outputStartTime + outputDuration {
                        lines.append("[\(format(time: lineTime))]\(line)")
                    }
                    line = ""
                }
            }
            if !line.isEmpty, lineTime >= outputStartTime, lineTime < outputStartTime + outputDuration {
                lines.append("[\(format(time: lineTime))]\(line)")
            }
            return lines.joined(separator: "\n") + "\n"
        }

        private static func makeApproximateLRC(
            from text: String,
            windowStartTime: Double,
            windowDuration: Double,
            outputStartTime: Double,
            outputDuration: Double
        ) -> String {
            let normalized = text
                .replacingOccurrences(of: "<sil>", with: "")
                .replacingOccurrences(of: "<blank>", with: "")
                .replacingOccurrences(of: " ", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty else { return "" }
            var lines: [(offset: Int, text: String)] = []
            var line = ""
            var consumed = 0
            for (index, unit) in normalized.map(String.init).enumerated() {
                line.append(unit)
                if line.count >= 14 || unit == "，" || unit == "。" || unit == "！" || unit == "？" {
                    lines.append((offset: consumed, text: line))
                    line = ""
                    consumed = index + 1
                }
            }
            if !line.isEmpty { lines.append((offset: consumed, text: line)) }
            let totalUnits = max(normalized.count, 1)
            return lines.compactMap { line in
                let progress = Double(line.offset) / Double(totalUnits)
                let time = windowStartTime + windowDuration * progress
                guard time >= outputStartTime, time < outputStartTime + outputDuration else { return nil }
                return "[\(format(time: time))]\(line.text)"
            }
            .joined(separator: "\n") + "\n"
        }

        private static func format(time: Double) -> String {
            let minutes = Int(time / 60)
            let seconds = time - Double(minutes * 60)
            return String(format: "%02d:%05.2f", minutes, seconds)
        }
    }
    #endif

}

private struct LyricsGenerationCache: Codable {
    private static let formatVersion = 3

    let formatVersion: Int
    let mediaFilename: String
    let sampleCount: Int
    let chunkSize: Int
    let totalChunks: Int
    var chunks: [String: String]

    static func load(
        from url: URL,
        mediaFilename: String,
        sampleCount: Int,
        chunkSize: Int,
        totalChunks: Int
    ) -> LyricsGenerationCache {
        guard let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(LyricsGenerationCache.self, from: data),
              cache.formatVersion == formatVersion,
              cache.mediaFilename == mediaFilename,
              cache.sampleCount == sampleCount,
              cache.chunkSize == chunkSize,
              cache.totalChunks == totalChunks
        else {
            return LyricsGenerationCache(
                formatVersion: formatVersion,
                mediaFilename: mediaFilename,
                sampleCount: sampleCount,
                chunkSize: chunkSize,
                totalChunks: totalChunks,
                chunks: [:]
            )
        }
        return cache
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: .atomic)
    }
}

private enum ModelFileDownloadError: LocalizedError {
    case invalidResponse
    case unsuccessfulStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "模型服务器返回了无效响应"
        case let .unsuccessfulStatus(status):
            return "模型服务器返回错误（HTTP \(status)）"
        }
    }
}

private final class ModelFileDownloader: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate {
    private let destination: URL
    private let progress: LyricsModelDownloadProgress
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?

    private init(destination: URL, progress: LyricsModelDownloadProgress) {
        self.destination = destination
        self.progress = progress
    }

    static func download(from url: URL, to destination: URL, progress: LyricsModelDownloadProgress) async throws {
        let downloader = ModelFileDownloader(destination: destination, progress: progress)
        try await downloader.start(url: url)
    }

    private func start(url: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 60 * 60
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            self.session = session
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        Task { @MainActor [progress] in
            progress.update(receivedBytes: totalBytesWritten, expectedBytes: totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response as? HTTPURLResponse else {
                throw ModelFileDownloadError.invalidResponse
            }
            guard response.statusCode == 200 else {
                throw ModelFileDownloadError.unsuccessfulStatus(response.statusCode)
            }
            let manager = FileManager.default
            try? manager.removeItem(at: destination)
            try manager.moveItem(at: location, to: destination)
            complete(.success(()))
        } catch {
            complete(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { complete(.failure(error)) }
    }

    private func complete(_ result: Result<Void, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        session?.finishTasksAndInvalidate()
        session = nil
        continuation.resume(with: result)
    }
}

private enum LocalLyricsGeneratorError: LocalizedError {
    case modelNotInstalled
    case modelDownloadFailed
    case audioConversionFailed
    case mediaMissing
    case runtimeUnavailable
    case noLyrics

    var errorDescription: String? {
        switch self {
        case .modelNotInstalled:
            return "尚未安装完整 AED 歌词模型，请先下载或导入约 1.18 GB 的 FireRedASR2 INT8 模型"
        case .modelDownloadFailed:
            return "AI 歌词模型下载失败，请检查网络后重试"
        case .audioConversionFailed:
            return "音频无法转换为 16 kHz 单声道格式"
        case .mediaMissing:
            return "找不到这首歌的本地文件"
        case .runtimeUnavailable:
            return "当前平台未包含 sherpa-onnx 运行库"
        case .noLyrics:
            return "未识别到可用歌词，请尝试人声更清晰的音频"
        }
    }
}
