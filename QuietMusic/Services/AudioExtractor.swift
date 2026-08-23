import AVFoundation
import Foundation

struct AudioExtractionResult {
    let url: URL
    let preservedOriginalTrack: Bool
}

private final class ExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession

    init(_ session: AVAssetExportSession) {
        self.session = session
    }
}

enum AudioExtractor {
    static func extract(from source: URL) async throws -> AudioExtractionResult {
        let asset = AVURLAsset(url: source)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let sourceTrack = tracks.first else { throw ExtractionError.noAudioTrack }
        let sourceTimeRange = try await sourceTrack.load(.timeRange)
        let composition = AVMutableComposition()
        guard let audioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ExtractionError.cannotCreateExporter
        }
        try audioTrack.insertTimeRange(
            sourceTimeRange,
            of: sourceTrack,
            at: .zero
        )

        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).m4a")
        do {
            try await export(
                composition,
                to: output,
                presetName: AVAssetExportPresetPassthrough
            )
            return AudioExtractionResult(url: output, preservedOriginalTrack: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: output)
            try await export(
                composition,
                to: output,
                presetName: AVAssetExportPresetAppleM4A
            )
            return AudioExtractionResult(url: output, preservedOriginalTrack: false)
        }
    }

    private static func export(
        _ asset: AVAsset,
        to output: URL,
        presetName: String
    ) async throws {
        try? FileManager.default.removeItem(at: output)
        guard let exporter = AVAssetExportSession(
            asset: asset,
            presetName: presetName
        ) else {
            throw ExtractionError.cannotCreateExporter
        }
        guard exporter.supportedFileTypes.contains(.m4a) else {
            throw ExtractionError.incompatiblePassthrough
        }
        let exporterBox = ExportSessionBox(exporter)
        exporter.outputURL = output
        exporter.outputFileType = .m4a
        exporter.shouldOptimizeForNetworkUse = false

        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            exporterBox.session.exportAsynchronously {
                switch exporterBox.session.status {
                case .completed:
                    continuation.resume(returning: Void())
                case .failed:
                    continuation.resume(
                        throwing: exporterBox.session.error ?? ExtractionError.exportFailed
                    )
                case .cancelled:
                    continuation.resume(throwing: CancellationError())
                default:
                    continuation.resume(throwing: ExtractionError.exportFailed)
                }
            }
        }
    }
}

enum ExtractionError: LocalizedError {
    case noAudioTrack
    case cannotCreateExporter
    case incompatiblePassthrough
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .noAudioTrack: "这个视频没有可提取的音轨"
        case .cannotCreateExporter: "无法创建音频导出任务"
        case .incompatiblePassthrough: "原音轨无法直接封装为 M4A"
        case .exportFailed: "音频导出失败"
        }
    }
}
