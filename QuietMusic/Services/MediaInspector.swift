import AVFoundation
import Foundation

enum MediaInspector {
    static func inspect(track: Track) async throws -> MediaTechnicalInfo {
        let url = Storage.mediaURL(for: track)
        let asset = AVURLAsset(url: url)
        var info = MediaTechnicalInfo()
        info.fileSize = Int64(
            (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        )
        info.duration = try await asset.load(.duration).seconds

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        if let video = videoTracks.first {
            let naturalSize = try await video.load(.naturalSize)
            let transform = try await video.load(.preferredTransform)
            let rendered = naturalSize.applying(transform)
            info.resolution = "\(Int(abs(rendered.width))) × \(Int(abs(rendered.height)))"
            info.frameRate = try await video.load(.nominalFrameRate)
            let descriptions = try await video.load(.formatDescriptions)
            info.videoCodec = codecName(from: descriptions.first)
        }

        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        if let audio = audioTracks.first {
            let descriptions = try await audio.load(.formatDescriptions)
            info.audioCodec = codecName(from: descriptions.first)
            let rate = try await audio.load(.estimatedDataRate)
            info.audioBitrate = rate > 0 ? Int(rate / 1_000) : nil
            if let description = descriptions.first,
               let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description) {
                info.sampleRate = basic.pointee.mSampleRate
                info.channelCount = Int(basic.pointee.mChannelsPerFrame)
            }
        }
        return info
    }

    private static func codecName(from description: CMFormatDescription?) -> String? {
        guard let description = description else { return nil }
        let code = CMFormatDescriptionGetMediaSubType(description)
        let characters: [Character] = [24, 16, 8, 0].compactMap { shift -> Character? in
            let value = (code >> UInt32(shift)) & 0xff
            guard let scalar = UnicodeScalar(value) else { return nil }
            return Character(scalar)
        }
        let value = String(characters).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
