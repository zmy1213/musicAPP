import ImageIO
import SwiftUI
import UIKit

struct ArtworkView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    let track: Track
    var cornerRadius: CGFloat = 20
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                placeholder(size: proxy.size)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .task(id: requestID(for: proxy.size)) {
                await loadArtwork(for: proxy.size)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.16), radius: 16, y: 8)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityLabel("\(track.title)的封面")
    }

    private func placeholder(size: CGSize) -> some View {
        ZStack {
            Image("DefaultArtwork")
                .resizable()
                .scaledToFill()
            LinearGradient(
                colors: [.black.opacity(0.02), .black.opacity(0.42)],
                startPoint: .top,
                endPoint: .bottom
            )
            Image(systemName: track.kind == .video ? "play.rectangle.fill" : "music.note")
                .font(.system(size: min(size.width, size.height) * 0.3, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
        }
    }

    private func requestID(for size: CGSize) -> ArtworkRequestID {
        ArtworkRequestID(
            trackID: track.id,
            artworkFilename: track.artworkFilename,
            pixelLength: pixelLength(for: size)
        )
    }

    private func pixelLength(for size: CGSize) -> Int {
        let requested = max(size.width, size.height) * displayScale
        let bucket = max(64, Int(ceil(requested / 64)) * 64)
        return min(bucket, 1_600)
    }

    @MainActor
    private func loadArtwork(for size: CGSize) async {
        guard let url = Storage.artworkURL(for: track) else {
            image = nil
            return
        }
        let data = await ArtworkImageCache.shared.data(
            for: url,
            pixelLength: pixelLength(for: size)
        )
        guard !Task.isCancelled else { return }
        let loadedImage = data.flatMap(UIImage.init(data:))
        withAnimation(QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion)) {
            image = loadedImage
        }
    }
}

struct ArtworkBackdropView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    let track: Track
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .task(id: track.artworkFilename) {
            guard let url = Storage.artworkURL(for: track) else {
                image = nil
                return
            }
            let pixelLength = min(max(Int(1_000 * displayScale), 1_000), 1_800)
            let data = await ArtworkImageCache.shared.data(for: url, pixelLength: pixelLength)
            guard !Task.isCancelled else { return }
            withAnimation(QuietMotion.whenAllowed(QuietMotion.quick, reduceMotion: reduceMotion)) {
                image = data.flatMap(UIImage.init(data:))
            }
        }
    }
}

private struct ArtworkRequestID: Hashable {
    let trackID: UUID
    let artworkFilename: String?
    let pixelLength: Int
}

private actor ArtworkImageCache {
    static let shared = ArtworkImageCache()

    private struct Key: Hashable {
        let path: String
        let pixelLength: Int
    }

    private var values: [Key: Data] = [:]
    private var order: [Key] = []
    private let capacity = 180

    func data(for url: URL, pixelLength: Int) -> Data? {
        let key = Key(path: url.path, pixelLength: pixelLength)
        if let cached = values[key] { return cached }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelLength
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let data = UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.9)
        else { return nil }

        values[key] = data
        order.append(key)
        if order.count > capacity {
            values.removeValue(forKey: order.removeFirst())
        }
        return data
    }
}
