import AVFoundation
import AVKit
import SwiftUI
import UIKit

struct VideoTrimmerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var viewModel: DashboardViewModel
    @EnvironmentObject private var downloadManager: DownloadManager

    let localURL: URL

    @State private var player: AVPlayer?
    @State private var observedPlayer: AVPlayer?
    @State private var timeObserverToken: Any?

    @State private var durationSeconds: Double = 0
    @State private var startSeconds: Double = 0
    @State private var endSeconds: Double = 0
    @State private var currentPlaybackSeconds: Double = 0

    @State private var isLoadingAsset: Bool = true
    @State private var loadError: String?

    @State private var isExporting: Bool = false
    @State private var exportProgress: Double = 0
    @State private var exportedURL: URL?
    @State private var exportError: String?
    @State private var isSavingToPhotos: Bool = false

    private var selectedDuration: Double {
        max(0, endSeconds - startSeconds)
    }

    private var filename: String {
        localURL.lastPathComponent
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    playerPreviewSection

                    if isLoadingAsset {
                        ProgressView("Analyse de la vidéo...")
                            .padding(.vertical, 24)
                    } else if let loadError {
                        errorBanner(message: loadError)
                    } else {
                        trimControlsCard
                        presetsRow
                        exportSection
                    }

                    if let exportedURL {
                        exportedResultCard(url: exportedURL)
                    }

                    if let exportError {
                        errorBanner(message: exportError)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Découper le clip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fermer") {
                        dismiss()
                    }
                }
            }
            .task {
                await prepareAssetAndPlayer()
            }
            .onDisappear {
                cleanupPlayer()
            }
        }
    }

    @ViewBuilder
    private var playerPreviewSection: some View {
        ZStack(alignment: .bottomLeading) {
            if let player {
                VideoPlayer(player: player)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        ProgressView()
                            .tint(.white)
                    }
            }

            Text("\(formatSeconds(currentPlaybackSeconds)) / \(formatSeconds(durationSeconds))")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.65), in: Capsule())
                .padding(10)
        }
    }

    private var trimControlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(filename, systemImage: "film")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text("Sélection : \(formatSeconds(selectedDuration))")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.blue)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Début")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(formatSeconds(startSeconds))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }

                Slider(
                    value: Binding(
                        get: { startSeconds },
                        set: { newValue in
                            let maxStart = max(0, endSeconds - 1.0)
                            let clamped = min(max(0, newValue), maxStart)
                            startSeconds = clamped
                            seekPreview(to: clamped)
                        }
                    ),
                    in: 0...max(1.0, durationSeconds)
                )
                .tint(.green)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Fin")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(formatSeconds(endSeconds))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }

                Slider(
                    value: Binding(
                        get: { endSeconds },
                        set: { newValue in
                            let minEnd = min(durationSeconds, startSeconds + 1.0)
                            let clamped = max(minEnd, min(durationSeconds, newValue))
                            endSeconds = clamped
                            seekPreview(to: clamped)
                        }
                    ),
                    in: 0...max(1.0, durationSeconds)
                )
                .tint(.orange)
            }

            Button {
                previewSelectedRange()
            } label: {
                Label("Lire le segment sélectionné", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var presetsRow: some View {
        HStack(spacing: 10) {
            presetButton(title: "15 s") {
                applyPresetDuration(15)
            }
            presetButton(title: "30 s") {
                applyPresetDuration(30)
            }
            presetButton(title: "Tout (\(formatSeconds(durationSeconds)))") {
                startSeconds = 0
                endSeconds = durationSeconds
                seekPreview(to: 0)
            }
        }
    }

    private func presetButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.bordered)
        .disabled(durationSeconds <= 0)
    }

    private var exportSection: some View {
        VStack(spacing: 10) {
            Button {
                Task {
                    await exportTrimmedClip()
                }
            } label: {
                HStack(spacing: 8) {
                    if isExporting {
                        ProgressView()
                            .tint(.white)
                        Text("Export en cours (\(Int((exportProgress * 100).rounded()))%)...")
                    } else {
                        Image(systemName: "scissors")
                        Text("Exporter le clip (.mp4)")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isExporting || selectedDuration < 0.5)

            if isExporting {
                ProgressView(value: min(max(exportProgress, 0), 1))
                    .tint(.blue)
            }
        }
    }

    private func exportedResultCard(url: URL) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clip prêt dans Fichiers")
                        .font(.subheadline.weight(.semibold))
                    Text(url.lastPathComponent)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            HStack(spacing: 10) {
                Button {
                    Task {
                        await saveExportedToPhotos(url: url)
                    }
                } label: {
                    HStack {
                        if isSavingToPhotos {
                            ProgressView()
                        } else {
                            Label("Enregistrer dans Photos", systemImage: "photo.on.rectangle")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSavingToPhotos)

                ShareLink(item: url) {
                    Label("Partager", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.green.opacity(0.4), lineWidth: 1)
        )
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding()
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func prepareAssetAndPlayer() async {
        isLoadingAsset = true
        loadError = nil

        let asset = AVURLAsset(url: localURL)
        do {
            let loadedDuration = try await asset.load(.duration)
            let secs = CMTimeGetSeconds(loadedDuration)
            guard secs.isFinite && secs > 0 else {
                loadError = "Durée vidéo invalide."
                isLoadingAsset = false
                return
            }

            durationSeconds = secs
            startSeconds = 0
            endSeconds = secs

            let item = AVPlayerItem(asset: asset)
            let newPlayer = AVPlayer(playerItem: item)
            player = newPlayer
            observedPlayer = newPlayer

            let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
            timeObserverToken = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
                let current = CMTimeGetSeconds(time)
                if current.isFinite && current >= 0 {
                    Task { @MainActor in
                        self.currentPlaybackSeconds = current
                        if current >= self.endSeconds && self.player?.rate != 0 {
                            self.player?.pause()
                        }
                    }
                }
            }

            isLoadingAsset = false
        } catch {
            loadError = "Impossible de charger la vidéo : \(error.localizedDescription)"
            isLoadingAsset = false
        }
    }

    private func cleanupPlayer() {
        if let token = timeObserverToken, let observed = observedPlayer {
            observed.removeTimeObserver(token)
        }
        timeObserverToken = nil
        observedPlayer = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func seekPreview(to seconds: Double) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player?.pause()
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentPlaybackSeconds = seconds
    }

    private func previewSelectedRange() {
        let target = CMTime(seconds: max(0, startSeconds), preferredTimescale: 600)
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in
                self.player?.play()
            }
        }
    }

    private func applyPresetDuration(_ seconds: Double) {
        guard durationSeconds > 0 else { return }
        let clampedStart = min(startSeconds, max(0, durationSeconds - 1))
        let candidateEnd = clampedStart + seconds
        if candidateEnd <= durationSeconds {
            startSeconds = clampedStart
            endSeconds = candidateEnd
        } else {
            endSeconds = durationSeconds
            startSeconds = max(0, durationSeconds - seconds)
        }
        seekPreview(to: startSeconds)
    }

    private func exportTrimmedClip() async {
        guard !isExporting else { return }
        let clampedStart = max(0, min(startSeconds, max(0, durationSeconds - 0.5)))
        let clampedEnd = max(clampedStart + 0.5, min(endSeconds, durationSeconds))
        guard clampedEnd > clampedStart else {
            exportError = "La plage sélectionnée est trop courte."
            return
        }

        isExporting = true
        exportError = nil
        exportedURL = nil
        exportProgress = 0
        player?.pause()

        let asset = AVURLAsset(url: localURL)
        let baseName = localURL.deletingPathExtension().lastPathComponent
        let startTag = Int(clampedStart.rounded())
        let endTag = Int(clampedEnd.rounded())
        let suffix = Int(Date().timeIntervalSince1970) % 10000
        let outputName = "\(baseName)_trim_\(startTag)s-\(endTag)s_\(suffix).mp4"
        let outputURL = downloadManager.recordingsDirectory.appendingPathComponent(outputName)

        try? FileManager.default.createDirectory(
            at: downloadManager.recordingsDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )

        let timeRange = CMTimeRange(
            start: CMTime(seconds: clampedStart, preferredTimescale: 600),
            end: CMTime(seconds: clampedEnd, preferredTimescale: 600)
        )

        let presets = [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality]
        var lastError = "Impossible d'exporter la vidéo."

        for preset in presets {
            guard let session = AVAssetExportSession(asset: asset, presetName: preset),
                  session.supportedFileTypes.contains(.mp4) else {
                continue
            }

            if FileManager.default.fileExists(atPath: outputURL.path) {
                try? FileManager.default.removeItem(at: outputURL)
            }

            session.outputURL = outputURL
            session.outputFileType = .mp4
            session.timeRange = timeRange
            session.shouldOptimizeForNetworkUse = true

            let progressMonitor = Task { @MainActor in
                while !Task.isCancelled && (session.status == .waiting || session.status == .exporting) {
                    exportProgress = Double(session.progress)
                    try? await Task.sleep(nanoseconds: 120_000_000)
                }
            }

            let status = await withCheckedContinuation { (continuation: CheckedContinuation<AVAssetExportSession.Status, Never>) in
                session.exportAsynchronously {
                    continuation.resume(returning: session.status)
                }
            }

            progressMonitor.cancel()

            if status == .completed {
                exportProgress = 1.0
                downloadManager.refreshLocalFiles()
                exportedURL = outputURL
                isExporting = false
                viewModel.showToast("Clip exporté : \(outputName)")
                return
            }

            if let err = session.error {
                lastError = err.localizedDescription
            }
        }

        isExporting = false
        exportError = lastError
    }

    private func saveExportedToPhotos(url: URL) async {
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }

        do {
            try await downloadManager.saveVideoToPhotos(url: url)
            viewModel.showToast("Clip enregistré dans Photos")
        } catch {
            viewModel.showToast("Erreur Photos : \(error.localizedDescription)")
        }
    }

    private func formatSeconds(_ value: Double) -> String {
        let clamped = max(0, Int(value.rounded()))
        return ByteFormatter.formatDuration(clamped)
    }
}
