import Foundation
import Photos

enum DownloadManagerError: LocalizedError {
    case photoPermissionDenied
    case invalidImageData
    case fileMissing

    var errorDescription: String? {
        switch self {
        case .photoPermissionDenied:
            return "L'accès en écriture à la photothèque a été refusé."
        case .invalidImageData:
            return "Données d'image invalides."
        case .fileMissing:
            return "Fichier introuvable sur l'appareil."
        }
    }
}

@MainActor
final class DownloadManager: NSObject, ObservableObject {
    @Published var activeDownloads: [DownloadTaskItem] = []
    @Published var localFiles: [LocalRecordingFile] = []
    @Published var statusMessage: String?

    let recordingsDirectory: URL

    private final class TaskContext: @unchecked Sendable {
        let itemId: String
        let filenameOnly: String
        let destinationURL: URL
        let task: URLSessionDownloadTask
        let startedAt: Date
        var lastUIUpdateAt: Date
        var continuation: CheckedContinuation<Void, Never>?

        init(
            itemId: String,
            filenameOnly: String,
            destinationURL: URL,
            task: URLSessionDownloadTask
        ) {
            self.itemId = itemId
            self.filenameOnly = filenameOnly
            self.destinationURL = destinationURL
            self.task = task
            let now = Date()
            self.startedAt = now
            self.lastUIUpdateAt = .distantPast
        }
    }

    private final class ContextStore: @unchecked Sendable {
        private let lock = NSLock()
        private var contextsByTaskId: [Int: TaskContext] = [:]

        func insert(_ context: TaskContext, for taskIdentifier: Int) {
            lock.lock()
            contextsByTaskId[taskIdentifier] = context
            lock.unlock()
        }

        func pop(taskIdentifier: Int) -> (String, String, URL, CheckedContinuation<Void, Never>?)? {
            lock.lock()
            defer { lock.unlock() }
            guard let ctx = contextsByTaskId.removeValue(forKey: taskIdentifier) else {
                return nil
            }
            let continuation = ctx.continuation
            ctx.continuation = nil
            return (ctx.itemId, ctx.filenameOnly, ctx.destinationURL, continuation)
        }

        func pop(itemId: String) -> (URLSessionDownloadTask, CheckedContinuation<Void, Never>?)? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry = contextsByTaskId.first(where: { $0.value.itemId == itemId }) else {
                return nil
            }
            let task = entry.value.task
            let continuation = entry.value.continuation
            entry.value.continuation = nil
            contextsByTaskId.removeValue(forKey: entry.key)
            return (task, continuation)
        }

        func progressSnapshot(
            taskIdentifier: Int,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) -> (itemId: String, elapsed: TimeInterval)? {
            lock.lock()
            defer { lock.unlock() }
            guard let ctx = contextsByTaskId[taskIdentifier] else {
                return nil
            }
            let now = Date()
            let isDone = totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite
            guard isDone || now.timeIntervalSince(ctx.lastUIUpdateAt) >= 0.15 else {
                return nil
            }
            ctx.lastUIUpdateAt = now
            return (ctx.itemId, max(0.05, now.timeIntervalSince(ctx.startedAt)))
        }
    }

    private let contextStore = ContextStore()
    private lazy var downloadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 3600
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    override init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.recordingsDirectory = docs.appendingPathComponent("Recordings", isDirectory: true)
        super.init()
        ensureRecordingsDirectory()
        refreshLocalFiles()
    }

    private func ensureRecordingsDirectory() {
        try? FileManager.default.createDirectory(
            at: recordingsDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )
    }

    func refreshLocalFiles() {
        ensureRecordingsDirectory()
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: recordingsDirectory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            localFiles = []
            return
        }

        let files: [LocalRecordingFile] = urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else {
                return nil
            }
            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? Date.distantPast
            return LocalRecordingFile(
                id: url.lastPathComponent,
                url: url,
                filename: url.lastPathComponent,
                fileSize: size,
                modifiedDate: modified
            )
        }
        .sorted { $0.modifiedDate > $1.modifiedDate }

        localFiles = files
    }

    func isDownloaded(_ filename: String) -> Bool {
        localURL(for: filename) != nil
    }

    func localURL(for filename: String) -> URL? {
        let cleanName = (filename as NSString).lastPathComponent
        guard !cleanName.isEmpty else { return nil }
        let candidate = recordingsDirectory.appendingPathComponent(cleanName)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    func download(record: VideoRecord, client: DDPAIClient) async {
        ensureRecordingsDirectory()

        if let existing = activeDownloads.first(where: { $0.id == record.id }) {
            switch existing.state {
            case .queued, .downloading:
                return
            case .completed, .failed, .cancelled:
                break
            }
        }

        guard let url = record.directURL(ip: client.dashcamIP) else {
            upsertTaskItem(
                DownloadTaskItem(
                    id: record.id,
                    remoteName: record.name,
                    filenameOnly: record.filenameOnly,
                    state: .failed("URL de fichier invalide.")
                )
            )
            return
        }

        let destinationURL = recordingsDirectory.appendingPathComponent(record.filenameOnly)
        upsertTaskItem(
            DownloadTaskItem(
                id: record.id,
                remoteName: record.name,
                filenameOnly: record.filenameOnly,
                state: .queued
            )
        )

        let request = client.makeAuthorizedURLRequest(url: url, method: "GET", timeout: 300)
        let task = downloadSession.downloadTask(with: request)
        let context = TaskContext(
            itemId: record.id,
            filenameOnly: record.filenameOnly,
            destinationURL: destinationURL,
            task: task
        )

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            context.continuation = continuation
            contextStore.insert(context, for: task.taskIdentifier)
            task.resume()
        }
    }

    func downloadBatch(_ records: [VideoRecord], client: DDPAIClient) async {
        guard !records.isEmpty else { return }
        statusMessage = "Téléchargement de \(records.count) vidéo(s)..."
        for (index, record) in records.enumerated() {
            statusMessage = "Téléchargement \(index + 1)/\(records.count) : \(record.filenameOnly)"
            await download(record: record, client: client)
        }
        statusMessage = "Lot terminé (\(records.count) vidéo(s))."
        refreshLocalFiles()
    }

    func cancelDownload(id: String) {
        let popped = contextStore.pop(itemId: id)
        popped?.0.cancel()
        updateState(id: id, state: .cancelled)
        popped?.1?.resume()
    }

    func deleteLocalFile(_ file: LocalRecordingFile) {
        do {
            try FileManager.default.removeItem(at: file.url)
            statusMessage = "\(file.filename) supprimé."
        } catch {
            statusMessage = "Suppression impossible : \(error.localizedDescription)"
        }
        refreshLocalFiles()
    }

    func saveVideoToPhotos(url: URL) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw DownloadManagerError.fileMissing
        }
        try await ensurePhotoAddAuthorization()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
        statusMessage = "Vidéo enregistrée dans Photos."
    }

    func saveImageDataToPhotos(_ data: Data) async throws {
        guard !data.isEmpty else {
            throw DownloadManagerError.invalidImageData
        }
        try await ensurePhotoAddAuthorization()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
        }
        statusMessage = "Capture enregistrée dans Photos."
    }

    // MARK: - Private Helpers

    private func ensurePhotoAddAuthorization() async throws {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch current {
        case .authorized, .limited:
            return
        case .notDetermined:
            let granted = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard granted == .authorized || granted == .limited else {
                throw DownloadManagerError.photoPermissionDenied
            }
        default:
            throw DownloadManagerError.photoPermissionDenied
        }
    }

    private func upsertTaskItem(_ item: DownloadTaskItem) {
        if let idx = activeDownloads.firstIndex(where: { $0.id == item.id }) {
            activeDownloads[idx] = item
        } else {
            activeDownloads.insert(item, at: 0)
        }
    }

    private func updateState(id: String, state: DownloadState) {
        guard let idx = activeDownloads.firstIndex(where: { $0.id == id }) else { return }
        activeDownloads[idx].state = state
    }

    private func finishDownloadOnMain(id: String, state: DownloadState, message: String?) {
        updateState(id: id, state: state)
        if let message = message {
            statusMessage = message
        }
        refreshLocalFiles()
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let snapshot = contextStore.progressSnapshot(
            taskIdentifier: downloadTask.taskIdentifier,
            totalBytesWritten: totalBytesWritten,
            totalBytesExpectedToWrite: totalBytesExpectedToWrite
        ) else {
            return
        }

        let itemId = snapshot.itemId
        let elapsed = snapshot.elapsed
        let progress = totalBytesExpectedToWrite > 0
            ? min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
            : 0.0
        let speed = Double(totalBytesWritten) / elapsed

        Task { @MainActor [weak self] in
            self?.updateState(
                id: itemId,
                state: .downloading(
                    progress: progress,
                    bytesWritten: totalBytesWritten,
                    totalBytes: max(0, totalBytesExpectedToWrite),
                    speedBytesPerSec: speed
                )
            )
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let (itemId, filename, destination, continuation) = contextStore.pop(
            taskIdentifier: downloadTask.taskIdentifier
        ) else {
            return
        }

        if let http = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: location)
            let state = DownloadState.failed("Erreur HTTP \(http.statusCode)")
            Task { @MainActor [weak self] in
                self?.finishDownloadOnMain(id: itemId, state: state, message: "Échec : \(filename)")
                continuation?.resume()
            }
            return
        }

        do {
            let fm = FileManager.default
            try fm.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: location, to: destination)

            Task { @MainActor [weak self] in
                self?.finishDownloadOnMain(
                    id: itemId,
                    state: .completed(destination),
                    message: "\(filename) téléchargé."
                )
                continuation?.resume()
            }
        } catch {
            Task { @MainActor [weak self] in
                self?.finishDownloadOnMain(
                    id: itemId,
                    state: .failed(error.localizedDescription),
                    message: "Échec : \(error.localizedDescription)"
                )
                continuation?.resume()
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error = error else { return }

        guard let (itemId, filename, _, continuation) = contextStore.pop(
            taskIdentifier: task.taskIdentifier
        ) else {
            return
        }

        let nsError = error as NSError
        let state: DownloadState = (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)
            ? .cancelled
            : .failed(error.localizedDescription)

        Task { @MainActor [weak self] in
            self?.finishDownloadOnMain(
                id: itemId,
                state: state,
                message: state == .cancelled ? "\(filename) annulé." : "Échec : \(error.localizedDescription)"
            )
            continuation?.resume()
        }
    }
}
