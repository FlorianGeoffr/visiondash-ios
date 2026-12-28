import AVFoundation
import AVKit
import SwiftUI
import UIKit

struct VideoPlayerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var viewModel: DashboardViewModel
    @EnvironmentObject private var downloadManager: DownloadManager

    private let record: VideoRecord?
    private let initialLocalFile: LocalRecordingFile?

    @State private var player: AVPlayer?
    @State private var loadError: String?
    @State private var isSavingToPhotos = false
    @State private var showTrimmerSheet = false

    init(record: VideoRecord) {
        self.record = record
        self.initialLocalFile = nil
    }

    init(localFile: LocalRecordingFile) {
        self.record = nil
        self.initialLocalFile = localFile
    }

    private var filename: String {
        record?.filenameOnly ?? initialLocalFile?.filename ?? "Vidéo"
    }

    private var resolvedLocalURL: URL? {
        if let local = downloadManager.localURL(for: filename) {
            return local
        }
        return initialLocalFile?.url
    }

    private var directRemoteURL: URL? {
        guard let record else { return nil }
        return record.directURL(ip: viewModel.dashcamIP) ?? viewModel.client.directFileURL(for: record.name)
    }

    private var activeDownload: DownloadTaskItem? {
        guard let record else { return nil }
        return downloadManager.activeDownloads.first {
            $0.filenameOnly == record.filenameOnly || $0.remoteName == record.name
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                playerContainer

                Divider()

                metadataSection

                Divider()

                actionBar
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(filename)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fermer") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                configurePlayer()
            }
            .onDisappear {
                cleanupPlayer()
            }
            .sheet(isPresented: $showTrimmerSheet) {
                if let localURL = resolvedLocalURL {
                    VideoTrimmerSheet(localURL: localURL)
                }
            }
        }
    }

    @ViewBuilder
    private var playerContainer: some View {
        if let player {
            VideoPlayer(player: player)
                .frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
                .background(Color.black)
        } else if let loadError {
            VStack(spacing: 12) {
                Image(systemName: "video.slash")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("Lecture impossible")
                    .font(.headline)
                Text(loadError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.9))
        } else {
            ProgressView("Préparation du lecteur...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.9))
        }
    }

    private var metadataSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                if let record {
                    HStack(spacing: 8) {
                        Text("\(record.formattedDate) • \(record.formattedDuration)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Text(record.category == .emmc ? record.category.label : "\(record.channel.shortLabel) • \(record.category.label)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                } else if let local = initialLocalFile {
                    Text("\(ByteFormatter.formatBytes(local.fileSize)) • \(local.modifiedDate.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Text(resolvedLocalURL != nil ? "Lecture depuis le stockage local" : "Streaming HTTP (en-tête doi-lel)")
                    .font(.caption)
                    .foregroundStyle(resolvedLocalURL != nil ? .green : .blue)
            }

            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
    }

    private var actionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                if let localURL = resolvedLocalURL {
                    Button {
                        Task {
                            await saveToPhotos(url: localURL)
                        }
                    } label: {
                        if isSavingToPhotos {
                            ProgressView()
                        } else {
                            Label("Photos", systemImage: "photo.on.rectangle")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSavingToPhotos)

                    ShareLink(item: localURL) {
                        Label("Partager", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        player?.pause()
                        showTrimmerSheet = true
                    } label: {
                        Label("Découper", systemImage: "scissors")
                    }
                    .buttonStyle(.bordered)
                } else if let record {
                    downloadButton(for: record)
                }

                if let remoteURL = directRemoteURL {
                    Button {
                        UIPasteboard.general.string = remoteURL.absoluteString
                        viewModel.showToast("URL directe copiée")
                    } label: {
                        Label("Copier l'URL", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding()
        }
        .background(Color(.secondarySystemGroupedBackground))
    }

    @ViewBuilder
    private func downloadButton(for record: VideoRecord) -> some View {
        if let task = activeDownload {
            switch task.state {
            case .queued:
                Button {
                    downloadManager.cancelDownload(id: task.id)
                } label: {
                    Label("En attente...", systemImage: "xmark.circle")
                }
                .buttonStyle(.bordered)
            case .downloading(let progress, _, _, _):
                Button {
                    downloadManager.cancelDownload(id: task.id)
                } label: {
                    Label("Téléchargement \(Int((min(max(progress, 0), 1) * 100).rounded()))%", systemImage: "xmark.circle")
                }
                .buttonStyle(.bordered)
            case .completed, .failed, .cancelled:
                Button {
                    Task {
                        await downloadManager.download(record: record, client: viewModel.client)
                    }
                } label: {
                    Label("Télécharger", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            Button {
                Task {
                    await downloadManager.download(record: record, client: viewModel.client)
                }
            } label: {
                Label("Télécharger", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func configurePlayer() {
        cleanupPlayer()
        loadError = nil

        if let localURL = resolvedLocalURL {
            let avPlayer = AVPlayer(url: localURL)
            player = avPlayer
            avPlayer.play()
            return
        }

        if let remoteURL = directRemoteURL {
            let asset = AVURLAsset(
                url: remoteURL,
                options: ["AVURLAssetHTTPHeaderFieldsKey": DDPAIClient.defaultHeaders]
            )
            let item = AVPlayerItem(asset: asset)
            let avPlayer = AVPlayer(playerItem: item)
            player = avPlayer
            avPlayer.play()
            return
        }

        loadError = "URL vidéo introuvable pour \(filename)."
    }

    private func cleanupPlayer() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func saveToPhotos(url: URL) async {
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }

        do {
            try await downloadManager.saveVideoToPhotos(url: url)
            viewModel.showToast("Vidéo enregistrée dans Photos")
        } catch {
            viewModel.showToast("Erreur Photos : \(error.localizedDescription)")
        }
    }
}
