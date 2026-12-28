import SwiftUI
import UIKit

struct DiagnosticView: View {
    @EnvironmentObject private var viewModel: DashboardViewModel
    @StateObject private var diagnosticService = DiagnosticService()
    @ObservedObject private var logStore = AppLogStore.shared

    @State private var isAPICommandsExpanded: Bool = true
    @State private var isVLCLogsExpanded: Bool = false
    @State private var expandedProbeIDs: Set<UUID> = []

    var body: some View {
        List {
            runnerSection

            if let fileURL = diagnosticService.latestFileURL {
                latestExportSection(fileURL: fileURL)
            }

            if let report = diagnosticService.latestReport {
                deviceAndScreenSection(report: report)
                networkAndAuthSection(report: report)
                apiCommandsSection(report: report)
                rtspProbesSection(report: report)
                if let vlcLogs = report.vlcLogs, !vlcLogs.isEmpty {
                    vlcLogsSection(logs: vlcLogs)
                }
            }

            savedFilesSection
            runtimeLogsSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Diagnostic & Logs")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            diagnosticService.refreshSavedFiles()
        }
    }

    // MARK: - Runner Section

    private var runnerSection: some View {
        Section {
            Toggle(
                "Masquer les données sensibles (SN, Wi-Fi, GPS, tokens)",
                isOn: $diagnosticService.redactSecrets
            )

            Button {
                Task {
                    _ = await diagnosticService.runFullDiagnostic(
                        client: viewModel.client,
                        authManager: viewModel.authManager,
                        wifiInfo: viewModel.localWiFiInfo,
                        candidates: viewModel.discoveredCandidates
                    )
                }
            } label: {
                HStack(spacing: 10) {
                    if diagnosticService.isRunning {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "stethoscope")
                    }
                    Text(
                        diagnosticService.isRunning
                            ? "Diagnostic en cours..."
                            : "Lancer le diagnostic complet (lecture seule)"
                    )
                    .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(diagnosticService.isRunning)

            if diagnosticService.isRunning || !diagnosticService.currentStepLabel.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: min(max(diagnosticService.progress, 0), 1))
                        .tint(.blue)
                    Text(diagnosticService.currentStepLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Collecte diagnostique")
        } footer: {
            Text("Exécute uniquement des requêtes de lecture seule (réseau, ports TCP, API DDPAI, RTSP OPTIONS/DESCRIBE) sans modifier la caméra.")
        }
    }

    // MARK: - Latest Export Section

    private func latestExportSection(fileURL: URL) -> some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(fileURL.lastPathComponent)
                        .font(.subheadline.monospaced().weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("Enregistré dans Fichiers → VisionDash → Diagnostics")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                ShareLink(item: fileURL) {
                    Label("Partager le fichier JSON", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    copyJSONToPasteboard(from: fileURL)
                } label: {
                    Label("Copier le JSON", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
            }
        } header: {
            Text("Rapport généré")
        }
    }

    // MARK: - Device & Screen Summary

    private func deviceAndScreenSection(report: DiagnosticReport) -> some View {
        Section("Appareil & Écran") {
            summaryRow(label: "Modèle", value: report.deviceModel)
            summaryRow(label: "iOS", value: report.iosVersion)
            summaryRow(label: "App VisionDash", value: report.appVersion)
            summaryRow(label: "Écran (points)", value: report.screenBounds)
            summaryRow(label: "Échelle écran", value: String(format: "%.0fx", report.screenScale))
            HStack {
                Text("MobileVLCKit")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(report.hasMobileVLCKit ? "Disponible" : "Indisponible")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(report.hasMobileVLCKit ? .green : .red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (report.hasMobileVLCKit ? Color.green : Color.red).opacity(0.14),
                        in: Capsule()
                    )
            }
        }
    }

    // MARK: - Network & Auth Summary

    private func networkAndAuthSection(report: DiagnosticReport) -> some View {
        Section("Réseau & Authentification") {
            summaryRow(label: "IP Dashcam", value: report.dashcamIP, monospaced: true)
            summaryRow(label: "IP Wi-Fi iPhone", value: report.localWiFiIP ?? "—", monospaced: true)
            if let netmask = report.localWiFiNetmask, !netmask.isEmpty {
                summaryRow(label: "Masque réseau", value: netmask, monospaced: true)
            }
            summaryRow(label: "Session Auth", value: report.authState)

            if !report.candidateIPs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("IP candidates")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(report.candidateIPs.joined(separator: ", "))
                        .font(.caption.monospaced())
                }
                .padding(.vertical, 2)
            }

            if !report.openPorts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sonde ports TCP")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(report.openPorts) { probe in
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(probe.open ? Color.green : Color.secondary.opacity(0.5))
                                        .frame(width: 7, height: 7)
                                    Text(":\(probe.port)")
                                        .font(.caption.monospaced().weight(.semibold))
                                    Text("\(probe.elapsedMs) ms")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    (probe.open ? Color.green : Color.secondary).opacity(0.13),
                                    in: Capsule()
                                )
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - API Commands Section

    private func apiCommandsSection(report: DiagnosticReport) -> some View {
        let okCount = report.commandProbes.filter(\.ok).count
        let failCount = report.commandProbes.count - okCount

        return Section {
            HStack(spacing: 12) {
                Label("\(okCount) OK", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)

                Label("\(failCount) échec(s)", systemImage: "xmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(failCount > 0 ? .orange : .secondary)

                Spacer()

                Text("\(report.commandProbes.count) total")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            DisclosureGroup("Détail des commandes API", isExpanded: $isAPICommandsExpanded) {
                ForEach(report.commandProbes) { probe in
                    commandProbeRow(probe)
                }
            }
        } header: {
            Text("Commandes API DDPAI")
        }
    }

    private func commandProbeRow(_ probe: DiagnosticCommandProbe) -> some View {
        let isExpanded = expandedProbeIDs.contains(probe.id)

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if isExpanded {
                    expandedProbeIDs.remove(probe.id)
                } else {
                    expandedProbeIDs.insert(probe.id)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: probe.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(probe.ok ? .green : .red)

                    Text(probe.command)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer()

                    if let status = probe.httpStatus {
                        Text("HTTP \(status)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((probe.ok ? Color.green : Color.orange).opacity(0.15), in: Capsule())
                            .foregroundStyle(probe.ok ? .green : .orange)
                    } else {
                        Text("ERR")
                            .font(.caption2.monospaced().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.15), in: Capsule())
                            .foregroundStyle(.red)
                    }

                    Text("\(probe.elapsedMs) ms")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.borderless)

            HStack(spacing: 10) {
                if let itemCount = probe.itemCount {
                    Text("\(itemCount) élément(s)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let setCookie = probe.setCookie, !setCookie.isEmpty {
                    Text("Set-Cookie: \(setCookie)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.blue)
                        .lineLimit(1)
                }
            }

            if let error = probe.error, !error.isEmpty {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            if isExpanded {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(probe.bodyPreview.isEmpty ? "(réponse vide)" : probe.bodyPreview)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - RTSP Probes Section

    private func rtspProbesSection(report: DiagnosticReport) -> some View {
        Section("Sondes RTSP (OPTIONS / DESCRIBE / PLAY)") {
            if report.rtspProbes.isEmpty {
                Text("Aucune sonde RTSP effectuée.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(report.rtspProbes) { probe in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(probe.path)
                                .font(.subheadline.monospaced().weight(.semibold))
                            Spacer()
                            if let options = probe.optionsStatus {
                                Text("OPT \(options)")
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.blue.opacity(0.14), in: Capsule())
                            }
                            if let describe = probe.describeStatus {
                                Text("DESC \(describe)")
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.14), in: Capsule())
                            }
                        }

                        if probe.setupStatus != nil || probe.playStatus != nil || probe.rtpBytesReceived != nil {
                            HStack(spacing: 6) {
                                if let setup = probe.setupStatus {
                                    Text("SETUP \(setup)")
                                        .font(.caption2.monospaced())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.14), in: Capsule())
                                }
                                if let play = probe.playStatus {
                                    Text("PLAY \(play)")
                                        .font(.caption2.monospaced())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.purple.opacity(0.14), in: Capsule())
                                }
                                if let rtp = probe.rtpBytesReceived {
                                    Text("RTP \(rtp) o")
                                        .font(.caption2.monospaced().weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background((rtp > 0 ? Color.green : Color.red).opacity(0.14), in: Capsule())
                                }
                            }
                        }

                        Text(probe.url)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let err = probe.error, !err.isEmpty {
                            Text(err)
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }

                        if let sdp = probe.sdpPreview, !sdp.isEmpty {
                            ScrollView(.horizontal, showsIndicators: true) {
                                Text(sdp)
                                    .font(.system(.caption2, design: .monospaced))
                                    .textSelection(.enabled)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 140)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - libVLC Logs Section

    private func vlcLogsSection(logs: [String]) -> some View {
        Section {
            DisclosureGroup(
                "Logs internes libVLC (\(logs.count) lignes)",
                isExpanded: $isVLCLogsExpanded
            ) {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(logs.joined(separator: "\n"))
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
        }
    }

    // MARK: - Saved Files Section

    private var savedFilesSection: some View {
        Section {
            if diagnosticService.savedFiles.isEmpty {
                Text("Aucun rapport enregistré dans Fichiers → VisionDash → Diagnostics.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(diagnosticService.savedFiles) { file in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(file.filename)
                                .font(.caption.monospaced().weight(.semibold))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(ByteFormatter.formatBytes(file.fileSize)) • \(file.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        ShareLink(item: file.url) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)

                        Button(role: .destructive) {
                            diagnosticService.deleteFile(file)
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            HStack {
                Text("Rapports sauvegardés (\(diagnosticService.savedFiles.count))")
                Spacer()
                Button {
                    diagnosticService.refreshSavedFiles()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    // MARK: - Runtime Logs Section

    private var runtimeLogsSection: some View {
        Section {
            if logStore.entries.isEmpty {
                Text("Aucun journal runtime enregistré pour cette session.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(logStore.entries.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(entry.level.uppercased())
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(logColor(for: entry.level).opacity(0.16), in: Capsule())
                                .foregroundStyle(logColor(for: entry.level))

                            Text(entry.category)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)

                            Spacer()

                            Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Text(entry.message)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            HStack {
                Text("Journaux runtime (\(logStore.entries.count))")
                Spacer()
                if !logStore.entries.isEmpty {
                    Button("Effacer", role: .destructive) {
                        logStore.clear()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    // MARK: - Helpers

    private func summaryRow(label: String, value: String, monospaced: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(monospaced ? .subheadline.monospaced() : .subheadline)
                .multilineTextAlignment(.trailing)
        }
    }

    private func logColor(for level: String) -> Color {
        switch level.lowercased() {
        case "error", "err", "fault":
            return .red
        case "warn", "warning":
            return .orange
        case "debug":
            return .purple
        default:
            return .blue
        }
    }

    private func copyJSONToPasteboard(from url: URL) {
        if let data = try? Data(contentsOf: url),
           let jsonString = String(data: data, encoding: .utf8) {
            UIPasteboard.general.string = jsonString
            viewModel.showToast("JSON diagnostic copié")
        } else {
            viewModel.showToast("Impossible de lire le fichier JSON")
        }
    }
}
