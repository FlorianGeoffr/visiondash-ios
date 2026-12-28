import SwiftUI
import UIKit

struct DashcamMainView: View {
    @EnvironmentObject private var viewModel: DashboardViewModel
    @EnvironmentObject private var downloadManager: DownloadManager

    @State private var dismissedSnapshotID: UUID?

    private let backgroundColor = Color(red: 0.04, green: 0.05, blue: 0.08)
    private let cardBackground = Color(red: 0.09, green: 0.10, blue: 0.14)
    private let elevatedBackground = Color(red: 0.13, green: 0.15, blue: 0.20)

    private var activeDownloadTargetRecord: VideoRecord? {
        if case .playback(let record, _) = viewModel.playerMode {
            return record
        }
        return viewModel.timelineSegments.last?.record ?? viewModel.recentEvents.first
    }

    private var activeDownloadTask: DownloadTaskItem? {
        guard let target = activeDownloadTargetRecord else { return nil }
        return downloadManager.activeDownloads.first {
            $0.id == target.id || $0.filenameOnly == target.filenameOnly
        }
    }

    private var visibleSnapshot: SnapshotResult? {
        guard let snap = viewModel.latestSnapshot,
              snap.imageData != nil,
              snap.id != dismissedSnapshotID else {
            return nil
        }
        return snap
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let isCompactWidth = geometry.size.width < 380

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        topStatusBar

                        if viewModel.connectionStatus == .offline {
                            offlineDiscoveryBanner
                        }

                        UnifiedDashcamPlayerView()

                        InteractiveTimelineView()

                        quickActionDock(isCompact: isCompactWidth)

                        if let snapshot = visibleSnapshot, let data = snapshot.imageData {
                            snapshotPreviewBanner(snapshot: snapshot, imageData: data)
                        }

                        recentEventsSection

                        systemTelemetryStrip
                    }
                    .padding(.horizontal, isCompactWidth ? 12 : 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .refreshable {
                    await viewModel.refreshAll()
                }
            }
            .background(backgroundColor.ignoresSafeArea())
            .navigationTitle("Caméra")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    NavigationLink {
                        DiagnosticView()
                    } label: {
                        Image(systemName: "stethoscope")
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Diagnostic et logs")

                    Button {
                        Task {
                            if viewModel.connectionStatus == .offline && viewModel.autoDiscoverIP {
                                await viewModel.autoDiscoverAndConnect()
                            } else {
                                await viewModel.refreshAll()
                            }
                        }
                    } label: {
                        if viewModel.isRefreshingAll || viewModel.connectionStatus == .checking {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(.white)
                        }
                    }
                    .disabled(viewModel.isRefreshingAll)
                    .accessibilityLabel("Actualiser la caméra")
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Top Status Bar

    private var topStatusBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                connectionPill

                if let info = viewModel.deviceInfo {
                    HStack(spacing: 5) {
                        Image(systemName: "cpu")
                            .font(.caption2)
                            .foregroundStyle(.cyan)
                        Text(info.model)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                        if info.firmwareVersion != "—" && !info.firmwareVersion.isEmpty {
                            Text("• \(info.firmwareVersion)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(cardBackground, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    )
                }

                gpsBadge

                if let bitRate = viewModel.cameraLiveState?.bitRate, !bitRate.isEmpty {
                    Text(bitRate)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(cardBackground, in: Capsule())
                }
            }
        }
    }

    private var connectionPill: some View {
        HStack(spacing: 6) {
            switch viewModel.connectionStatus {
            case .online:
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
                Text("En ligne • \(viewModel.dashcamIP)")
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(.white)
            case .checking:
                ProgressView()
                    .scaleEffect(0.65)
                    .tint(.orange)
                Text("Recherche...")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
            case .offline:
                Circle()
                    .fill(Color.red)
                    .frame(width: 7, height: 7)
                Text("Hors ligne")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(cardBackground, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    viewModel.connectionStatus == .online
                        ? Color.green.opacity(0.35)
                        : (viewModel.connectionStatus == .offline ? Color.red.opacity(0.35) : Color.orange.opacity(0.35)),
                    lineWidth: 1
                )
        )
    }

    private var gpsBadge: some View {
        let gps = viewModel.gpsStatus
        let fixed = gps?.isFixed ?? false
        let speedText: String = {
            if let speed = gps?.speedKmh, fixed {
                return "\(Int(speed.rounded())) km/h"
            }
            if let sats = gps?.satelliteCount, sats > 0 {
                return "GPS \(sats) sat"
            }
            return fixed ? "GPS Fix" : "GPS —"
        }()

        return HStack(spacing: 5) {
            Image(systemName: fixed ? "location.fill" : "location.slash")
                .font(.caption2)
                .foregroundStyle(fixed ? .green : .white.opacity(0.45))
            Text(speedText)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(fixed ? .white : .white.opacity(0.55))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(cardBackground, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(fixed ? Color.green.opacity(0.3) : Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Offline Discovery Banner

    private var offlineDiscoveryBanner: some View {
        let candidates: [String] = {
            var list: [String] = []
            if let wifi = viewModel.localWiFiInfo {
                list.append(contentsOf: wifi.gatewayCandidates)
            }
            for item in viewModel.discoveredCandidates where !list.contains(item) {
                list.append(item)
            }
            if list.isEmpty {
                list.append(viewModel.dashcamIP)
            }
            return list
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.headline)
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Dashcam hors ligne")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Rejoignez le Wi-Fi DDPAI_XXXX ou lancez la découverte auto.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                }

                Spacer()
            }

            HStack(spacing: 12) {
                if let wifi = viewModel.localWiFiInfo {
                    Label("\(wifi.interfaceName): \(wifi.ipAddress)", systemImage: "iphone")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.cyan)
                } else {
                    Label("Interface en0 indisponible", systemImage: "iphone.slash")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                }

                Spacer()

                Text("Cibles : \(candidates.prefix(3).joined(separator: ", "))")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            HStack(spacing: 10) {
                Button {
                    Task {
                        await viewModel.autoDiscoverAndConnect()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.connectionStatus == .checking {
                            ProgressView()
                                .tint(.black)
                        } else {
                            Image(systemName: "dot.radiowaves.left.and.right")
                        }
                        Text("Rechercher la caméra")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.orange, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.connectionStatus == .checking)

                NavigationLink {
                    DiagnosticView()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "stethoscope")
                        Text("Diagnostic & Logs")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(elevatedBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Quick Action Dock

    private func quickActionDock(isCompact: Bool) -> some View {
        let isOnline = viewModel.connectionStatus == .online
        let isRec = viewModel.cameraLiveState?.isRecording == true
        let micEnabled = viewModel.cameraLiveState?.micEnabled ?? true
        let targetRecord = activeDownloadTargetRecord
        let isAlreadyDownloaded = targetRecord.map { downloadManager.isDownloaded($0.filenameOnly) } ?? false

        return HStack(spacing: isCompact ? 8 : 10) {
            dockButton(
                title: "Photo",
                icon: "camera.fill",
                tint: .cyan,
                isActive: false,
                isBusy: viewModel.isCapturingSnapshot,
                disabled: !isOnline || viewModel.isCapturingSnapshot
            ) {
                Task {
                    await viewModel.captureSnapshot()
                }
            }

            dockButton(
                title: "Enreg.",
                icon: isRec ? "record.circle.fill" : "record.circle",
                tint: .red,
                isActive: isRec,
                isBusy: false,
                disabled: !isOnline
            ) {
                Task {
                    await viewModel.toggleRecording()
                }
            }

            dockButton(
                title: "Micro",
                icon: micEnabled ? "mic.fill" : "mic.slash.fill",
                tint: micEnabled ? .green : .orange,
                isActive: micEnabled,
                isBusy: false,
                disabled: !isOnline
            ) {
                Task {
                    await viewModel.toggleMic()
                }
            }

            downloadDockButton(
                targetRecord: targetRecord,
                isDownloaded: isAlreadyDownloaded,
                isOnline: isOnline
            )

            dockButton(
                title: viewModel.liveChannel == .front ? "Avant" : "Arrière",
                icon: "arrow.triangle.2.circlepath.camera.fill",
                tint: .indigo,
                isActive: viewModel.liveChannel == .rear,
                isBusy: false,
                disabled: false
            ) {
                let nextChannel: CameraChannel = (viewModel.liveChannel == .front) ? .rear : .front
                viewModel.liveChannel = nextChannel
                Task {
                    await viewModel.loadTimelineData(for: nextChannel)
                }
            }
        }
    }

    private func dockButton(
        title: String,
        icon: String,
        tint: Color,
        isActive: Bool,
        isBusy: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(isActive ? tint.opacity(0.24) : elevatedBackground)
                        .frame(width: 42, height: 42)
                        .overlay(
                            Circle()
                                .strokeBorder(isActive ? tint.opacity(0.7) : Color.white.opacity(0.08), lineWidth: 1)
                        )

                    if isBusy {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(disabled ? Color.white.opacity(0.32) : (isActive ? tint : .white))
                    }
                }

                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(disabled ? Color.white.opacity(0.4) : Color.white.opacity(0.88))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    @ViewBuilder
    private func downloadDockButton(
        targetRecord: VideoRecord?,
        isDownloaded: Bool,
        isOnline: Bool
    ) -> some View {
        let isDownloading: Bool = {
            guard let state = activeDownloadTask?.state else { return false }
            switch state {
            case .queued, .downloading: return true
            case .completed, .failed, .cancelled: return false
            }
        }()

        let canTrigger = targetRecord != nil && (isOnline || isDownloaded)

        dockButton(
            title: isDownloaded ? "En cache" : "Téléch.",
            icon: isDownloaded ? "checkmark.circle.fill" : "arrow.down.circle.fill",
            tint: isDownloaded ? .green : .blue,
            isActive: isDownloaded,
            isBusy: isDownloading,
            disabled: !canTrigger || isDownloaded || isDownloading
        ) {
            guard let record = targetRecord else { return }
            Task {
                await downloadManager.download(record: record, client: viewModel.client)
                viewModel.showToast("Téléchargement lancé : \(record.filenameOnly)")
            }
        }
    }

    // MARK: - Snapshot Preview Banner

    private func snapshotPreviewBanner(snapshot: SnapshotResult, imageData: Data) -> some View {
        HStack(spacing: 12) {
            if let uiImage = UIImage(data: imageData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 84, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Instantané capturé")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                Text(snapshot.timestamp.formatted(date: .omitted, time: .standard))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.6))

                Button {
                    Task {
                        do {
                            try await downloadManager.saveImageDataToPhotos(imageData)
                            viewModel.showToast("Photo enregistrée dans Photos.")
                        } catch {
                            viewModel.showToast("Erreur Photos : \(error.localizedDescription)")
                        }
                    }
                } label: {
                    Label("Enregistrer dans Photos", systemImage: "photo.on.rectangle.angled")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.cyan)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button {
                dismissedSnapshotID = snapshot.id
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer l'aperçu")
        }
        .padding(12)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.cyan.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Recent Events Carousel

    private var recentEventsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Événements récents", systemImage: "bolt.shield.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)

                Spacer()

                if !viewModel.recentEvents.isEmpty {
                    Text("\(viewModel.recentEvents.count)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(elevatedBackground, in: Capsule())
                }
            }

            if viewModel.recentEvents.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.4))
                    Text("Aucun événement récent (collision ou parking) détecté.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                }
                .padding(14)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(viewModel.recentEvents) { record in
                            eventCard(for: record)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func eventCard(for record: VideoRecord) -> some View {
        let localURL = downloadManager.localURL(for: record.filenameOnly)
        let remoteURL = record.directURL(ip: viewModel.dashcamIP) ?? viewModel.client.directFileURL(for: record.name)
        let isCached = localURL != nil
        let isCurrentlyPlaying: Bool = {
            if case .playback(let active, _) = viewModel.playerMode {
                return active.id == record.id
            }
            return false
        }()

        let badgeTitle: String
        let badgeIcon: String
        let badgeColor: Color
        switch record.category {
        case .events:
            badgeTitle = "Collision"
            badgeIcon = "exclamationmark.triangle.fill"
            badgeColor = .red
        case .parking:
            badgeTitle = "Parking"
            badgeIcon = "parkingsign.circle.fill"
            badgeColor = .purple
        case .normal:
            badgeTitle = "Clip"
            badgeIcon = "film.fill"
            badgeColor = .cyan
        case .emmc:
            badgeTitle = "eMMC"
            badgeIcon = "internaldrive.fill"
            badgeColor = .orange
        }

        return Button {
            viewModel.jumpToEvent(record)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    VideoThumbnailView(
                        url: localURL ?? remoteURL,
                        cacheKey: record.filenameOnly,
                        isRemote: localURL == nil,
                        placeholderIcon: badgeIcon
                    )
                    .frame(height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Text(record.channel.shortLabel.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .padding(6)
                }

                HStack(spacing: 6) {
                    Image(systemName: badgeIcon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(badgeColor)
                    Text(badgeTitle)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(badgeColor)

                    Spacer()
                }

                Text(record.formattedDate)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)

                HStack {
                    Label(record.formattedDuration, systemImage: "clock")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.65))

                    Spacer()

                    if isCached {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    } else {
                        Image(systemName: "play.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
            .padding(10)
            .frame(width: 184, alignment: .leading)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isCurrentlyPlaying ? Color.orange : Color.white.opacity(0.08),
                        lineWidth: isCurrentlyPlaying ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Compact System Telemetry Strip

    private var systemTelemetryStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Télémétrie système", systemImage: "gauge.with.dots.needle.33percent")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                if let wear = viewModel.storageInfo?.wearDegree, !wear.isEmpty {
                    Text("Usure SD : \(wear)")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }

            if let volumes = viewModel.storageInfo?.volumes, !volumes.isEmpty {
                HStack(spacing: 10) {
                    ForEach(volumes) { volume in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(volume.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(Int((volume.usedRatio * 100).rounded()))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(volume.usedRatio > 0.85 ? .orange : .cyan)
                            }

                            GeometryReader { barGeo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.1))
                                    Capsule()
                                        .fill(volume.usedRatio > 0.85 ? Color.orange : Color.cyan)
                                        .frame(width: max(4, barGeo.size.width * CGFloat(volume.usedRatio)))
                                }
                            }
                            .frame(height: 5)

                            Text("\(ByteFormatter.formatBytes(volume.freeBytes)) libres / \(ByteFormatter.formatBytes(volume.totalBytes))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            } else {
                Text("Stockage SD / eMMC non remonté.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
            }

            HStack(spacing: 8) {
                telemetryChip(
                    icon: "antenna.radiowaves.left.and.right",
                    label: "Radar",
                    value: viewModel.cameraLiveState?.radarState ?? "—",
                    tint: .purple
                )

                telemetryChip(
                    icon: "video.fill",
                    label: "Cam. Arrière",
                    value: {
                        if let connected = viewModel.cameraLiveState?.rearCamConnected {
                            return connected ? "Connectée" : "Débranchée"
                        }
                        return "—"
                    }(),
                    tint: (viewModel.cameraLiveState?.rearCamConnected == true) ? .green : .white.opacity(0.5)
                )
            }
        }
        .padding(12)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func telemetryChip(icon: String, label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
            Spacer()
            Text(value)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
