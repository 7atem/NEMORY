import SwiftUI
import ImageIO

/// Async memory-safe thumbnail for captured images in list rows and cards.
struct CaptureThumbnail: View {
    let path: String?
    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(Color(.secondarySystemBackground))
            }
        }
        .frame(minWidth: 44, minHeight: 44)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            if path != nil && image == nil && !didFail {
                ProgressView()
                    .scaleEffect(0.6)
            }
        }
        .task(id: path) {
            await load()
        }
    }

    private func load() async {
        image = nil
        didFail = false
        guard let path else { return }
        // Downsample via ImageIO without decoding the full-res bitmap into memory.
        let loaded: UIImage? = await Task.detached(priority: .userInitiated) {
            let url = URL(fileURLWithPath: path)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 280
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: cgImage)
        }.value
        guard !Task.isCancelled else { return }
        if let loaded {
            image = loaded
        } else {
            didFail = true
        }
    }
}
