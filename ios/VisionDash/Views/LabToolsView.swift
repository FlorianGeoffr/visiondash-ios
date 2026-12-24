import SwiftUI
import UIKit

struct LabToolsView: View {
    @EnvironmentObject private var viewModel: DashboardViewModel

    @State private var ipDraft: String = ""
    @State private var commandText: String = "API_GetBaseInfo"
    @State private var paramsText: String = ""

    private let presets: [String] = [
        "G_DEV_TYPE",
        "API_GetBaseInfo",
        "API_GetStorageInfo",
        "API_GeneralQuery",
        "API_GetModuleState",
        "API_GetGpsState",
        "API_GpsFileListReq",
        "API_GsnFileListReq",
        "APP_FirstStorageFileListReq",
        "API_GetRearCamConnectInfo",
        "API_GetCamWifiCapacity",
        "APP_AvCapReq"
    ]

    var body: some View {
        Form {
            networkSection
            rawConsoleSection
            historySection
            aboutSection
        }
        .navigationTitle("Lab & Outils")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if ipDraft.isEmpty {
                ipDraft = viewModel.dashcamIP
            }
        }
        .onChange(of: viewModel.dashcamIP) { newValue in
            ipDraft = newValue
        }
    }

    private var networkSection: some View {
        Section {
            HStack {
                Text("Adresse IP")
                Spacer()
                TextField(DDPAIClient.defaultIP, text: $ipDraft)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
            }

            HStack(spacing: 12) {
                Button("Appliquer") {
                    let trimmed = ipDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    viewModel.updateIP(trimmed)
                    Task {
                        await viewModel.refreshAll()
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("Défaut (\(DDPAIClient.defaultIP))") {
                    ipDraft = DDPAIClient.defaultIP
                    viewModel.updateIP(DDPAIClient.defaultIP)
                    Task {
                        await viewModel.refreshAll()
                    }
                }
                .buttonStyle(.bordered)
            }

            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Label("Réglages iOS (Réseau local)", systemImage: "gear")
            }
        } header: {
            Text("Réseau")
        } footer: {
            Text("Par défaut, la dashcam DDPAI N5 Dual utilise l'adresse 193.168.0.1 sur son Wi-Fi direct.")
        }
    }

    private var rawConsoleSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { preset in
                        Button(preset) {
                            commandText = preset
                        }
                        .font(.caption.monospaced())
                        .buttonStyle(.bordered)
                        .tint(commandText == preset ? .blue : .secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            TextField("Commande (ex: API_GetBaseInfo)", text: $commandText)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            TextField("Paramètres key=val (espaces ou retours ligne)", text: $paramsText, axis: .vertical)
                .font(.caption.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .lineLimit(2...4)

            Button {
                let cmd = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cmd.isEmpty else { return }
                Task {
                    await viewModel.sendRaw(cmd: cmd, paramsText: paramsText)
                }
            } label: {
                HStack {
                    if viewModel.isSendingRaw {
                        ProgressView()
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                    Text("Envoyer")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSendingRaw)
        } header: {
            Text("Console API brute (/vcam/cmd.cgi)")
        }
    }

    private var historySection: some View {
        Section("Historique des réponses (\(viewModel.rawHistory.count))") {
            if viewModel.rawHistory.isEmpty {
                Text("Aucune requête envoyée pour le moment.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.rawHistory) { entry in
                    RawHistoryEntryRow(entry: entry) {
                        UIPasteboard.general.string = entry.prettyBody
                        viewModel.showToast("Réponse JSON copiée")
                    }
                }
            }
        }
    }

    private var aboutSection: some View {
        Section("À propos & Licence") {
            VStack(alignment: .leading, spacing: 8) {
                Text("VisionDash v2.0 pour DDPAI N5 Dual")
                    .font(.headline)

                Text("Outil compagnon non officiel à vocation éducative et de laboratoire pour interroger l'API locale HTTP (/vcam/cmd.cgi) et les flux RTSP de la dashcam.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Attribution : inspiré des recherches open-source de pwrtux/visiondash (Licence MIT).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }
}

private struct RawHistoryEntryRow: View {
    let entry: RawCommandResponse
    let onCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(entry.command)
                    .font(.subheadline.monospaced().weight(.semibold))
                Spacer()
                Text("HTTP \(entry.statusCode)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(statusColor)
            }

            let formattedParams = formatParams(entry.params)
            if !formattedParams.isEmpty {
                Text(formattedParams)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("\(entry.elapsedMs) ms • \(entry.timestamp.formatted(date: .omitted, time: .standard))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onCopy) {
                    Label("Copier JSON", systemImage: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                Text(entry.prettyBody.isEmpty ? "(réponse vide)" : entry.prettyBody)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 200)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(.vertical, 4)
    }

    private var statusColor: Color {
        (200..<300).contains(entry.statusCode) ? .green : .red
    }

    private func formatParams(_ params: String) -> String {
        params.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func formatParams(_ params: [String: String]) -> String {
        params
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
    }
}
