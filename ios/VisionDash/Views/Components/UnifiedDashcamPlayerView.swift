import AVFoundation
import AVKit
import SwiftUI
import UIKit

struct UnifiedDashcamPlayerView: View {
    @EnvironmentObject private var viewModel: DashboardViewModel
    @EnvironmentObject private var downloadManager: DownloadManager

    @StateObject private var vlcController = VLCPlayerController()

    @State private var avPlayer: AVPlayer?
    @State private var currentPlayerItem: AVPlayerItem?
    @State private var currentPlaybackRecordID: String?
    @State private var currentPlaybackIsLocal: Bool = false
    @State private var playbackElapsedSeconds: TimeInterval = 0
    @State private var timeObserverToken: Any?
    @State private var observedPlayerRef: AVPlayer?
    @State private var isFullScreen: Bool = false
    @State private var pulseDot: Bool = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private var playerStateToken: String {
        switch viewModel.playerMode {
        case .live:
            let statusKey: String
            switch viewModel.connectionStatus {
            case .online: statusKey = "online"
            case .checking: statusKey = "checking"
            case .offline: statusKey = "offline"
            }
            return "live-\(viewModel.liveChannel.rawValue)-\(statusKey)-\(viewModel.dashcamIP)-\(viewModel.rtspUseTCP)"
        case .playback(let record, let seekOffset):
            let cached = downloadManager.isDownloaded(record.filenameOnly)
            return "playback-\(record.id)-\(Int(seekOffset.rounded()))-\(cached)-\(viewModel.dashcamIP)"
        }
    }

    private var isLiveMode: Bool {
        if case .live = viewModel.playerMode { return true }
        return false
    }

    private var activePlaybackRecord: VideoRecord? {
        if case .playback(let record, _) = viewModel.playerMode {
            return record
        }
        return nil
    }

    private var playbackTimestampLabel: String {
        guard case .playback(let record, let seekOffset) = viewModel.playerMode else {
            return ""
        }
        let offset = max(seekOffset, playbackElapsedSeconds)
        if let start = record.startTimestamp, start > 0 {
            let date = Date(timeIntervalSince1970: start + offset)
            return Self.timeFormatter.string(from: date)
        }
        return ByteFormatter.formatDuration(Int(offset.rounded()))
    }

    var body: some View {
        Group {
            if isFullScreen {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.6))
                            Text("Lecture en plein écran")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
            } else {
                playerSurface(fullscreen: false)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            }
        }
        .onAppear {
            syncPlayerWithState()
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulseDot = true
            }
        }
        .onDisappear {
            if !isFullScreen {
                stopAllPlayers()
            }
        }
        .onChange(of: playerStateToken) { _ in
            syncPlayerWithState()
        }
        .onChange(of: viewModel.isMuted) { muted in
            vlcController.setMuted(muted)
            avPlayer?.isMuted = muted
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
                .receive(on: DispatchQueue.main)
        ) { notification in
            guard !isLiveMode,
                  let finishedItem = notification.object as? AVPlayerItem,
                  finishedItem === currentPlayerItem else {
                return
            }
            viewModel.advanceToNextSegment()
        }
        .fullScreenCover(isPresented: $isFullScreen, onDismiss: {
            syncPlayerWithState()
        }) {
            ZStack {
                Color.black.ignoresSafeArea()
                playerSurface(fullscreen: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .preferredColorScheme(.dark)
            .statusBarHidden(true)
        }
    }

    @ViewBuilder
    private func playerSurface(fullscreen: Bool) -> some View {
        ZStack {
            Color.black

            videoContentLayer

            hudOverlay(fullscreen: fullscreen)
        }
    }

    @ViewBuilder
    private var videoContentLayer: some View {
        switch viewModel.playerMode {
        case .live:
            if viewModel.connectionStatus == .online,
               let rtspURL = viewModel.client.rtspURL(for: viewModel.liveChannel) {
                ZStack {
                    VLCPlayerView(controller: vlcController)

                    if let error = vlcController.errorMessage {
                        liveStatusOverlay(
                            icon: "exclamationmark.triangle.fill",
                            title: "Flux RTSP indisponible",
                            subtitle: error,
                            showSpinner: false,
                            showReconnect: true,
                            rtspURL: rtspURL
                        )
                    } else if vlcController.isBuffering && !vlcController.isPlaying {
                        liveStatusOverlay(
                            icon: nil,
                            title: "Connexion au direct (\(viewModel.liveChannel.shortLabel))...",
                            subtitle: rtspURL.absoluteString,
                            showSpinner: true,
                            showReconnect: true,
                            rtspURL: rtspURL
                        )
                    }
                }
            } else if viewModel.connectionStatus == .checking {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    Text("Recherche de la dashcam...")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(offlineGradient)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "video.slash.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.white.opacity(0.55))
                    Text("Caméra hors ligne")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("Connectez-vous au Wi-Fi DDPAI ou parcourez vos clips locaux ci-dessous.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(offlineGradient)
            }

        case .playback:
            if let avPlayer {
                VideoPlayer(player: avPlayer)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    Text("Chargement de la séquence...")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
            }
        }
    }

    private func liveStatusOverlay(
        icon: String?,
        title: String,
        subtitle: String,
        showSpinner: Bool,
        showReconnect: Bool,
        rtspURL: URL
    ) -> some View {
        VStack(spacing: 10) {
            if showSpinner {
                ProgressView()
                    .tint(.white)
            } else if let icon {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(.orange)
            }

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            Text(subtitle)
                .font(.caption2.monospaced())
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 24)

            Text("Transport : \(vlcController.activeTransportLabel)")
                .font(.caption2.weight(.semibold).monospaced())
                .foregroundStyle(.cyan.opacity(0.9))

            if showReconnect && (vlcController.isBuffering || vlcController.errorMessage != nil) {
                HStack(spacing: 8) {
                    Button {
                        Task {
                            await viewModel.client.notifyLiveState(active: true)
                        }
                        vlcController.forceReconnect(
                            url: rtspURL,
                            useTCP: viewModel.rtspUseTCP,
                            muted: viewModel.isMuted
                        )
                    } label: {
                        Label("Réessayer", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        viewModel.rtspUseTCP.toggle()
                        Task {
                            await viewModel.client.notifyLiveState(active: true)
                        }
                        vlcController.forceReconnect(
                            url: rtspURL,
                            useTCP: viewModel.rtspUseTCP,
                            muted: viewModel.isMuted
                        )
                    } label: {
                        Label("Basculer TCP/UDP", systemImage: "arrow.left.arrow.right")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func hudOverlay(fullscreen: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                // Top-left status pill + REC badge
                HStack(spacing: 8) {
                    statusPill

                    if viewModel.cameraLiveState?.isRecording == true {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 6, height: 6)
                            Text("REC")
                                .font(.caption2.weight(.bold).monospaced())
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.28), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.red.opacity(0.6), lineWidth: 0.8)
                        )
                    }

                    if let resolution = viewModel.cameraLiveState?.resolution, !resolution.isEmpty, isLiveMode {
                        Text(resolution)
                            .font(.caption2.weight(.semibold).monospaced())
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.55), in: Capsule())
                    }
                }

                Spacer()

                // Top-right controls
                HStack(spacing: 8) {
                    Button {
                        switchChannel()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.2.circlepath.camera")
                                .font(.caption2.weight(.bold))
                            Text(viewModel.liveChannel == .front ? "AVANT" : "ARRIÈRE")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.62), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Changer de caméra")

                    Button {
                        viewModel.isMuted.toggle()
                    } label: {
                        Image(systemName: viewModel.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.black.opacity(0.62), in: Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(viewModel.isMuted ? "Activer le son" : "Couper le son")

                    Button {
                        isFullScreen.toggle()
                    } label: {
                        Image(systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.black.opacity(0.62), in: Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(fullscreen ? "Quitter le plein écran" : "Plein écran")
                }
            }
            .padding(fullscreen ? 18 : 10)

            Spacer()

            if !isLiveMode || (viewModel.showTelemetryOverlay && viewModel.gpsStatus != nil) {
                HStack(alignment: .center, spacing: 8) {
                    if viewModel.showTelemetryOverlay, let gps = viewModel.gpsStatus {
                        telemetryOverlayPill(gps: gps)
                    }

                    if !isLiveMode, let record = activePlaybackRecord {
                        HStack(spacing: 6) {
                            Image(systemName: currentPlaybackIsLocal ? "internaldrive.fill" : "wifi")
                                .font(.caption2)
                                .foregroundStyle(currentPlaybackIsLocal ? .green : .cyan)
                            Text(record.filenameOnly)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.6), in: Capsule())
                    }

                    Spacer()

                    if !isLiveMode {
                        Button {
                            viewModel.switchToLive()
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 7, height: 7)
                                Text("Revenir au DIRECT")
                                    .font(.caption.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                LinearGradient(
                                    colors: [Color.red.opacity(0.92), Color.orange.opacity(0.88)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                in: Capsule()
                            )
                            .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(fullscreen ? 18 : 10)
            }
        }
    }

    private func telemetryOverlayPill(gps: GPSStatusInfo) -> some View {
        HStack(spacing: 6) {
            Image(systemName: gps.isFixed ? "location.fill" : "location.slash")
                .font(.caption2)
                .foregroundStyle(gps.isFixed ? .green : .orange)

            if let speed = gps.speedKmh {
                Text("\(Int(speed.rounded())) km/h")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
            } else {
                Text(gps.isFixed ? "GPS Fix" : "GPS —")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.62), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(gps.isFixed ? Color.green.opacity(0.4) : Color.white.opacity(0.18), lineWidth: 0.8)
        )
    }

    @ViewBuilder
    private var statusPill: some View {
        if isLiveMode {
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.connectionStatus == .online ? Color.red : Color.gray)
                    .frame(width: 7, height: 7)
                    .opacity(viewModel.connectionStatus == .online ? (pulseDot ? 1.0 : 0.35) : 0.7)
                Text("DIRECT")
                    .font(.caption2.weight(.bold).monospaced())
                    .foregroundStyle(.white)
                if viewModel.connectionStatus == .online {
                    Text(vlcController.activeTransportLabel)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.65), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
            )
        } else {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 7, height: 7)
                Text("LECTURE • \(playbackTimestampLabel)")
                    .font(.caption2.weight(.bold).monospaced())
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.68), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.orange.opacity(0.55), lineWidth: 0.8)
            )
        }
    }

    private var offlineGradient: some View {
        LinearGradient(
            colors: [
                Color(red: 0.08, green: 0.09, blue: 0.13),
                Color(red: 0.03, green: 0.04, blue: 0.06)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func switchChannel() {
        let nextChannel: CameraChannel = (viewModel.liveChannel == .front) ? .rear : .front
        viewModel.liveChannel = nextChannel
        Task {
            await viewModel.loadTimelineData(for: nextChannel)
        }
    }

    private func syncPlayerWithState() {
        switch viewModel.playerMode {
        case .live:
            cleanupAVPlayer()
            if viewModel.connectionStatus == .online,
               let url = viewModel.client.rtspURL(for: viewModel.liveChannel) {
                Task {
                    await viewModel.client.notifyLiveState(active: true)
                }
                vlcController.play(
                    url: url,
                    useTCP: viewModel.rtspUseTCP,
                    muted: viewModel.isMuted
                )
            } else {
                vlcController.stop()
            }

        case .playback(let record, let seekOffset):
            vlcController.stop()
            configureAVPlayer(for: record, seekOffset: seekOffset)
        }
    }

    private func configureAVPlayer(for record: VideoRecord, seekOffset: TimeInterval) {
        let clampedSeek = max(0, seekOffset)
        let targetTime = CMTime(seconds: clampedSeek, preferredTimescale: 600)

        if currentPlaybackRecordID == record.id, let existing = avPlayer {
            existing.isMuted = viewModel.isMuted
            existing.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                existing.play()
            }
            playbackElapsedSeconds = clampedSeek
            return
        }

        cleanupAVPlayer()

        let localURL = downloadManager.localURL(for: record.filenameOnly)
        let item: AVPlayerItem?
        if let localURL {
            item = AVPlayerItem(url: localURL)
            currentPlaybackIsLocal = true
        } else if let remoteURL = record.directURL(ip: viewModel.dashcamIP) ?? viewModel.client.directFileURL(for: record.name) {
            let asset = AVURLAsset(
                url: remoteURL,
                options: ["AVURLAssetHTTPHeaderFieldsKey": DDPAIClient.defaultHeaders]
            )
            item = AVPlayerItem(asset: asset)
            currentPlaybackIsLocal = false
        } else {
            item = nil
            currentPlaybackIsLocal = false
        }

        guard let playerItem = item else { return }

        let newPlayer = AVPlayer(playerItem: playerItem)
        newPlayer.isMuted = viewModel.isMuted
        currentPlaybackRecordID = record.id
        currentPlayerItem = playerItem
        playbackElapsedSeconds = clampedSeek
        avPlayer = newPlayer

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        observedPlayerRef = newPlayer
        timeObserverToken = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let secs = CMTimeGetSeconds(time)
            if secs.isFinite && secs >= 0 {
                Task { @MainActor in
                    self.playbackElapsedSeconds = secs
                    self.viewModel.updatePlaybackProgress(record: record, currentSeconds: secs)
                }
            }
        }

        if clampedSeek > 0 {
            newPlayer.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                newPlayer.play()
            }
        } else {
            newPlayer.play()
        }
    }

    private func cleanupAVPlayer() {
        if let token = timeObserverToken, let observed = observedPlayerRef {
            observed.removeTimeObserver(token)
        }
        timeObserverToken = nil
        observedPlayerRef = nil
        currentPlayerItem = nil
        avPlayer?.pause()
        avPlayer?.replaceCurrentItem(with: nil)
        avPlayer = nil
        currentPlaybackRecordID = nil
        currentPlaybackIsLocal = false
        playbackElapsedSeconds = 0
    }

    private func stopAllPlayers() {
        vlcController.stop()
        cleanupAVPlayer()
    }
}
