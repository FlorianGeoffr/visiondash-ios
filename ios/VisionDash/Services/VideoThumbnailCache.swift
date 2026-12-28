import Foundation
import AVFoundation
import UIKit
import CryptoKit
import Combine

@MainActor
final class VideoThumbnailCache: ObservableObject {
    static let shared = VideoThumbnailCache()

    private let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()

    private let diskDirectory: URL
    private let maxConcurrentGenerations = 2
    private var activeGenerations = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.diskDirectory = caches.appendingPathComponent("Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    func cachedImage(for key: String) -> UIImage? {
        let nsKey = key as NSString
        if let memImage = memoryCache.object(forKey: nsKey) {
            return memImage
        }

        let fileURL = diskURL(for: key)
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let diskImage = UIImage(data: data) else {
            return nil
        }

        memoryCache.setObject(diskImage, forKey: nsKey)
        return diskImage
    }

    func thumbnail(for url: URL, cacheKey: String, isRemote: Bool) async -> UIImage? {
        if let existing = cachedImage(for: cacheKey) {
            return existing
        }

        await acquireSlot()
        defer { releaseSlot() }

        if let existingAfterWait = cachedImage(for: cacheKey) {
            return existingAfterWait
        }

        let generatedImage: UIImage? = await Task.detached(priority: .utility) {
            let options: [String: Any]? = isRemote
                ? ["AVURLAssetHTTPHeaderFieldsKey": DDPAIClient.defaultHeaders]
                : nil
            let asset = AVURLAsset(url: url, options: options)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 270)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)

            let candidateTimes = [
                CMTime(seconds: 1.0, preferredTimescale: 600),
                CMTime.zero
            ]

            for time in candidateTimes {
                if let cgImage = try? await generator.image(at: time).image {
                    return UIImage(cgImage: cgImage)
                }
            }
            return nil
        }.value

        guard let image = generatedImage else {
            return nil
        }

        memoryCache.setObject(image, forKey: cacheKey as NSString)
        saveToDisk(image, for: cacheKey)
        return image
    }

    private func acquireSlot() async {
        if activeGenerations < maxConcurrentGenerations {
            activeGenerations += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
        activeGenerations += 1
    }

    private func releaseSlot() {
        activeGenerations = max(0, activeGenerations - 1)
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        }
    }

    private func diskURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent("\(hex).jpg")
    }

    private func saveToDisk(_ image: UIImage, for key: String) {
        guard let data = image.jpegData(compressionQuality: 0.75) else { return }
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        let url = diskURL(for: key)
        try? data.write(to: url, options: [.atomic])
    }
}
