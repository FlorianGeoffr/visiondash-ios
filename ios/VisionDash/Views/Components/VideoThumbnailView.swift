import SwiftUI
import UIKit

struct VideoThumbnailView: View {
    let url: URL?
    let cacheKey: String
    let isRemote: Bool
    var placeholderIcon: String = "film"

    @State private var loadedImage: UIImage?
    @State private var isLoading: Bool = false

    private var displayImage: UIImage? {
        loadedImage ?? VideoThumbnailCache.shared.cachedImage(for: cacheKey)
    }

    var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.14, green: 0.16, blue: 0.22),
                        Color(red: 0.08, green: 0.09, blue: 0.13)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                if let image = displayImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Image(systemName: placeholderIcon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(isLoading ? 0.25 : 0.45))

                        if isLoading {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(.white.opacity(0.75))
                        }
                    }
                }
            }
            .clipped()
            .task(id: "\(cacheKey)-\(url?.absoluteString ?? "none")") {
                if let cached = VideoThumbnailCache.shared.cachedImage(for: cacheKey) {
                    loadedImage = cached
                    return
                }
                guard let url else { return }
                isLoading = true
                let image = await VideoThumbnailCache.shared.thumbnail(
                    for: url,
                    cacheKey: cacheKey,
                    isRemote: isRemote
                )
                if !Task.isCancelled {
                    loadedImage = image
                    isLoading = false
                }
            }
    }
}
