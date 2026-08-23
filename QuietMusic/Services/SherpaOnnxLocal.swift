#if canImport(SherpaOnnxC)
import Foundation
import SherpaOnnxC

struct LocalSherpaResult {
    let text: String
    let tokens: [String]
    let timestamps: [Float]
}

final class LocalSherpaOfflineRecognizer {
    private let recognizer: OpaquePointer

    init(encoder: String, decoder: String, tokens: String, numThreads: Int) throws {
        var createdRecognizer: OpaquePointer?
        var config = SherpaOnnxOfflineRecognizerConfig()
        var model = SherpaOnnxOfflineModelConfig()
        var fireRed = SherpaOnnxOfflineFireRedAsrModelConfig()
        var features = SherpaOnnxFeatureConfig()

        try encoder.withCString { encoderPointer in
            try decoder.withCString { decoderPointer in
                try tokens.withCString { tokensPointer in
                    try "cpu".withCString { providerPointer in
                        try "cjkchar".withCString { modelingUnitPointer in
                            try "greedy_search".withCString { decodingPointer in
                                fireRed.encoder = encoderPointer
                                fireRed.decoder = decoderPointer
                                model.fire_red_asr = fireRed
                                model.tokens = tokensPointer
                                model.num_threads = Int32(numThreads)
                                model.provider = providerPointer
                                model.modeling_unit = modelingUnitPointer
                                features.sample_rate = 16_000
                                features.feature_dim = 80
                                config.feat_config = features
                                config.model_config = model
                                config.decoding_method = decodingPointer
                                config.max_active_paths = 4
                                createdRecognizer = SherpaOnnxCreateOfflineRecognizer(&config)
                            }
                        }
                    }
                }
            }
        }
        guard let createdRecognizer else {
            throw LocalSherpaError.creationFailed
        }
        recognizer = createdRecognizer
    }

    deinit {
        SherpaOnnxDestroyOfflineRecognizer(recognizer)
    }

    func decode(samples: [Float], sampleRate: Int = 16_000) throws -> LocalSherpaResult {
        guard let stream = SherpaOnnxCreateOfflineStream(recognizer) else {
            throw LocalSherpaError.decodeFailed
        }
        defer { SherpaOnnxDestroyOfflineStream(stream) }
        samples.withUnsafeBufferPointer { buffer in
            SherpaOnnxAcceptWaveformOffline(stream, Int32(sampleRate), buffer.baseAddress, Int32(buffer.count))
        }
        SherpaOnnxDecodeOfflineStream(recognizer, stream)
        guard let result = SherpaOnnxGetOfflineStreamResult(stream) else {
            throw LocalSherpaError.decodeFailed
        }
        defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }

        let text = result.pointee.text.map(String.init(cString:)) ?? ""
        let count = Int(result.pointee.count)
        let timestamps = result.pointee.timestamps.map { Array(UnsafeBufferPointer(start: $0, count: count)) } ?? []
        var tokens: [String] = []
        if let tokenArray = result.pointee.tokens_arr {
            for index in 0..<count {
                if let token = tokenArray[index] {
                    tokens.append(String(cString: token))
                }
            }
        }
        return LocalSherpaResult(text: text, tokens: tokens, timestamps: timestamps)
    }
}

private enum LocalSherpaError: LocalizedError {
    case creationFailed
    case decodeFailed

    var errorDescription: String? {
        switch self {
        case .creationFailed: return "无法加载 FireRedASR2 AED 模型"
        case .decodeFailed: return "FireRedASR2 识别失败"
        }
    }
}
#endif
