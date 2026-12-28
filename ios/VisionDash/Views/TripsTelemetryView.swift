import MapKit
import SwiftUI

private struct TelemetryMapPin: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let tint: Color
}

struct TripsTelemetryView: View {
    @EnvironmentObject private var viewModel: DashboardViewModel

    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522),
        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    )
    @State private var loadingTrackId: String?
    @State private var selectedTrackId: String?
    @State private var showRawGPSFields = false

    private var mapPins: [TelemetryMapPin] {
        let track = viewModel.activeTrackPoints
        if !track.isEmpty {
            return sampledTrackPins(from: track)
        }
        if let gps = viewModel.gpsStatus,
           let lat = gps.latitude,
           let lon = gps.longitude,
           isValidCoordinate(latitude: lat, longitude: lon) {
            return [
                TelemetryMapPin(
                    id: "live-gps",
                    coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                    tint: gps.isFixed ? .green : .orange
                )
            ]
        }
        return []
    }

    private var trackStats: (count: Int, maxSpeed: Double?, avgSpeed: Double?)? {
        let points = viewModel.activeTrackPoints
        guard !points.isEmpty else { return nil }
        let speeds = points.compactMap(\.speedKmh).filter { $0 >= 0 }
        let maxSpeed = speeds.max()
        let avgSpeed = speeds.isEmpty ? nil : (speeds.reduce(0, +) / Double(speeds.count))
        return (points.count, maxSpeed, avgSpeed)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    mapCard
                    gpsStatusCard
                    hardwareSensorsCard
                    storageAndHealthCard
                    gpsFilesCard
                    gsensorFilesCard
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("GPS & Capteurs")
            .refreshable {
                await viewModel.loadGPSAndTracks()
            }
            .task {
                if viewModel.gpsFiles.isEmpty {
                    await viewModel.loadGPSAndTracks()
                }
                updateRegionFromCurrentData()
            }
            .onChange(of: viewModel.activeTrackPoints) { _ in
                updateRegionFromCurrentData()
            }
            .onChange(of: viewModel.gpsStatus) { _ in
                if viewModel.activeTrackPoints.isEmpty {
                    updateRegionFromCurrentData()
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await viewModel.loadGPSAndTracks()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Actualiser la télémétrie")
                }
            }
        }
    }

    private var mapCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    viewModel.activeTrackPoints.isEmpty ? "Position GPS en direct" : "Aperçu de la trace GPS",
                    systemImage: "map.fill"
                )
                .font(.headline)

                Spacer()

                if !viewModel.activeTrackPoints.isEmpty {
                    Button("Position live") {
                        viewModel.activeTrackPoints = []
                        selectedTrackId = nil
                        updateRegionFromCurrentData()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            ZStack(alignment: .bottomLeading) {
                Map(coordinateRegion: $region, annotationItems: mapPins) { pin in
                    MapMarker(coordinate: pin.coordinate, tint: pin.tint)
                }
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                if mapPins.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "location.slash")
                            .foregroundStyle(.orange)
                        Text("En attente de fix GPS ou sélectionnez une trace ci-dessous")
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(10)
                } else if let stats = trackStats {
                    HStack(spacing: 12) {
                        Label("\(stats.count) pts", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                        if let max = stats.maxSpeed {
                            Text("Max \(Int(max.rounded())) km/h")
                        }
                        if let avg = stats.avgSpeed {
                            Text("Moy \(Int(avg.rounded())) km/h")
                        }
                    }
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(10)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var gpsStatusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Statut GPS", systemImage: "location.fill")
                    .font(.headline)
                Spacer()
                if let gps = viewModel.gpsStatus {
                    Text(gps.isFixed ? "Fix acquis" : "En attente")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(gps.isFixed ? .green : .orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background((gps.isFixed ? Color.green : Color.orange).opacity(0.15), in: Capsule())
                }
            }

            if let gps = viewModel.gpsStatus {
                VStack(spacing: 8) {
                    infoRow(
                        label: "Satellites",
                        value: gps.satelliteCount.map(String.init) ?? "—"
                    )
                    Divider()
                    infoRow(
                        label: "Latitude",
                        value: gps.latitude.map { String(format: "%.5f°", $0) } ?? "—"
                    )
                    Divider()
                    infoRow(
                        label: "Longitude",
                        value: gps.longitude.map { String(format: "%.5f°", $0) } ?? "—"
                    )
                    Divider()
                    infoRow(
                        label: "Vitesse",
                        value: gps.speedKmh.map { String(format: "%.1f km/h", $0) } ?? "—"
                    )
                }

                if !gps.rawFields.isEmpty {
                    DisclosureGroup("Champs GPS bruts (\(gps.rawFields.count))", isExpanded: $showRawGPSFields) {
                        VStack(spacing: 6) {
                            ForEach(gps.rawFields) { field in
                                infoRow(label: field.key, value: field.value)
                            }
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
            } else {
                Text("Aucune télémétrie GPS disponible. Vérifiez la connexion à la caméra.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var hardwareSensorsCard: some View {
        let state = viewModel.cameraLiveState

        return VStack(alignment: .leading, spacing: 12) {
            Label("Capteurs & Flux caméra", systemImage: "cpu")
                .font(.headline)

            if let state {
                VStack(spacing: 8) {
                    infoRow(
                        label: "Enregistrement",
                        value: state.isRecording ? "Actif" : "Arrêté",
                        tint: state.isRecording ? .green : .secondary
                    )
                    Divider()
                    infoRow(
                        label: "Radar",
                        value: state.radarState ?? "—"
                    )
                    Divider()
                    infoRow(
                        label: "Caméra arrière",
                        value: state.rearCamConnected.map { $0 ? "Connectée" : "Déconnectée" } ?? "—",
                        tint: state.rearCamConnected == true ? .green : .secondary
                    )
                    Divider()
                    infoRow(
                        label: "Microphone",
                        value: state.micEnabled.map { $0 ? "Activé" : "Muet" } ?? "—",
                        tint: state.micEnabled == true ? .blue : .secondary
                    )
                    Divider()
                    infoRow(
                        label: "Résolution",
                        value: state.resolution ?? "—"
                    )
                    Divider()
                    infoRow(
                        label: "Débit vidéo",
                        value: state.bitRate ?? "—"
                    )
                }
            } else {
                Text("État matériel non disponible. Vérifiez la connexion à la caméra.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var storageAndHealthCard: some View {
        let sdHealth = viewModel.cameraLiveState?.sdHealthFields ?? []

        return VStack(alignment: .leading, spacing: 12) {
            Label("Stockage & Santé SMART SD", systemImage: "sdcard.fill")
                .font(.headline)

            if let storage = viewModel.storageInfo {
                if let warning = storage.warningMessage, !warning.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(warning)
                            .font(.caption)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                ForEach(storage.volumes) { volume in
                    let ratio = min(max(volume.usedRatio, 0), 1)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(volume.title)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(Int((ratio * 100).rounded())) %")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: ratio)
                            .tint(volumeTint(ratio: ratio))
                        HStack {
                            Text("\(ByteFormatter.formatBytes(volume.usedBytes)) / \(ByteFormatter.formatBytes(volume.totalBytes))")
                            Spacer()
                            Text("\(ByteFormatter.formatBytes(volume.freeBytes)) libres")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }

                if storage.sdBrand != nil || storage.wearDegree != nil || storage.remainingLifetime != nil {
                    Divider()
                    VStack(spacing: 6) {
                        if let brand = storage.sdBrand, !brand.isEmpty {
                            infoRow(label: "Marque SD", value: brand)
                        }
                        if let wear = storage.wearDegree, !wear.isEmpty {
                            infoRow(label: "Usure", value: wear)
                        }
                        if let life = storage.remainingLifetime, !life.isEmpty {
                            infoRow(label: "Durée de vie restante", value: life)
                        }
                    }
                }
            } else {
                Text("Informations de stockage non disponibles.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !sdHealth.isEmpty {
                Divider()
                Text("Détails SMART SD")
                    .font(.subheadline.weight(.semibold))
                VStack(spacing: 6) {
                    ForEach(sdHealth) { item in
                        infoRow(label: item.key, value: item.value)
                    }
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var gpsFilesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Traces GPS (\(viewModel.gpsFiles.count))", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    .font(.headline)
                Spacer()
                Text("API_GpsFileListReq")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            if viewModel.gpsFiles.isEmpty {
                Text("Aucun fichier GPS remonté par la caméra.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(viewModel.gpsFiles.enumerated()), id: \.element.id) { index, file in
                        if index > 0 {
                            Divider()
                        }
                        Button {
                            selectedTrackId = file.id
                            loadingTrackId = file.id
                            Task {
                                await viewModel.loadTrackPreview(for: file)
                                loadingTrackId = nil
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selectedTrackId == file.id ? "map.circle.fill" : "location.circle")
                                    .font(.title3)
                                    .foregroundStyle(selectedTrackId == file.id ? .green : .blue)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(file.filenameOnly)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("\(file.formattedDate) • \(file.formattedDuration)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if loadingTrackId == file.id {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var gsensorFilesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Fichiers G-Sensor (\(viewModel.gsensorFiles.count))", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                Text("API_GsnFileListReq")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            if viewModel.gsensorFiles.isEmpty {
                Text("Aucun journal d'accéléromètre disponible.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(viewModel.gsensorFiles.enumerated()), id: \.element.id) { index, file in
                        if index > 0 {
                            Divider()
                        }
                        HStack(spacing: 12) {
                            Image(systemName: "gyroscope")
                                .font(.title3)
                                .foregroundStyle(.orange)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(file.filenameOnly)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("\(file.formattedDate) • \(file.formattedDuration)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()
                        }
                    }
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func infoRow(label: String, value: String, tint: Color = .primary) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value.isEmpty ? "—" : value)
                .font(.subheadline.monospaced())
                .foregroundStyle(tint)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func volumeTint(ratio: Double) -> Color {
        if ratio >= 0.9 { return .red }
        if ratio >= 0.75 { return .orange }
        return .blue
    }

    private func isValidCoordinate(latitude: Double, longitude: Double) -> Bool {
        (-90...90).contains(latitude)
            && (-180...180).contains(longitude)
            && !(abs(latitude) < 0.0001 && abs(longitude) < 0.0001)
    }

    private func sampledTrackPins(from points: [GPSCoordinatePoint]) -> [TelemetryMapPin] {
        let valid = points.filter { isValidCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
        guard !valid.isEmpty else { return [] }
        if valid.count == 1, let only = valid.first {
            return [
                TelemetryMapPin(
                    id: only.id.uuidString,
                    coordinate: CLLocationCoordinate2D(latitude: only.latitude, longitude: only.longitude),
                    tint: .green
                )
            ]
        }

        let maxSamples = 25
        let step = max(1, valid.count / maxSamples)
        var pins: [TelemetryMapPin] = []
        for idx in stride(from: 0, to: valid.count, by: step) {
            let pt = valid[idx]
            let isFirst = idx == 0
            let isLast = idx == valid.count - 1
            let tint: Color = isFirst ? .green : (isLast ? .red : .blue)
            pins.append(
                TelemetryMapPin(
                    id: pt.id.uuidString,
                    coordinate: CLLocationCoordinate2D(latitude: pt.latitude, longitude: pt.longitude),
                    tint: tint
                )
            )
        }
        if let last = valid.last, pins.last?.id != last.id.uuidString {
            pins.append(
                TelemetryMapPin(
                    id: last.id.uuidString,
                    coordinate: CLLocationCoordinate2D(latitude: last.latitude, longitude: last.longitude),
                    tint: .red
                )
            )
        }
        return pins
    }

    private func updateRegionFromCurrentData() {
        let validTrack = viewModel.activeTrackPoints.filter {
            isValidCoordinate(latitude: $0.latitude, longitude: $0.longitude)
        }

        if !validTrack.isEmpty {
            let lats = validTrack.map(\.latitude)
            let lons = validTrack.map(\.longitude)
            if let minLat = lats.min(), let maxLat = lats.max(),
               let minLon = lons.min(), let maxLon = lons.max() {
                let center = CLLocationCoordinate2D(
                    latitude: (minLat + maxLat) / 2.0,
                    longitude: (minLon + maxLon) / 2.0
                )
                let latDelta = max((maxLat - minLat) * 1.35, 0.006)
                let lonDelta = max((maxLon - minLon) * 1.35, 0.006)
                region = MKCoordinateRegion(
                    center: center,
                    span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lonDelta)
                )
                return
            }
        }

        if let gps = viewModel.gpsStatus,
           let lat = gps.latitude,
           let lon = gps.longitude,
           isValidCoordinate(latitude: lat, longitude: lon) {
            region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            )
        }
    }
}
