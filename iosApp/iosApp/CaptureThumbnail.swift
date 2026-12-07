import SwiftUI

/// Small async thumbnail for captured images in list rows.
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
        .frame(width: 44, height: 44)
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
        // Files live in app-private storage; downsample off the main actor to avoid full-res decodes.
        let loaded: UIImage? = await Task.detached(priority: .userInitiated) {
            guard let full = UIImage(contentsOfFile: path) else { return nil }
            return full.preparingThumbnail(of: CGSize(width: 116, height: 116)) ?? full
        }.value
        guard !Task.isCancelled else { return }
        if let loaded {
            image = loaded
        } else {
            didFail = true
        }
    }
}
