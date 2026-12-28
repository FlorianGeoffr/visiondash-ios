import SwiftUI
import UIKit

private enum MaintenanceConfirmation: String, Identifiable {
    case adasCalibration
    case restartWiFi
    case rebootCamera
    case formatSD
    case formatEMMC

    var id: String { rawValue }

    var title: String {
        switch self {
        case .adasCalibration: return "Lancer la calibration ADAS ?"
        case .restartWiFi: return "Redémarrer le Wi-Fi de la caméra ?"
        case .rebootCamera: return "Redémarrer la caméra ?"
        case .formatSD: return "Formater la carte microSD ?"
        case .formatEMMC: return "Formater l'eMMC interne ?"
        }
    }

    var message: String {
        switch self {
        case .adasCalibration:
            return "Assurez-vous que le véhicule est stationné face à une route dégagée avant de démarrer la calibration ADAS."
        case .restartWiFi:
            return "Le point d'accès Wi-Fi de la dashcam sera redémarré. Vous devrez peut-être reconnecter l'iPhone."
        case .rebootCamera:
            return "La dashcam va redémarrer et couper temporairement sa connexion Wi-Fi."
        case .formatSD:
            return "Toutes les vidéos et données stockées sur la carte microSD seront définitivement effacées."
        case .formatEMMC:
            return "Toutes les données et événements verrouillés dans la mémoire eMMC interne seront définitivement effacés."
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .adasCalibration: return "Calibrer"
        case .restartWiFi: return "Redémarrer Wi-Fi"
        case .rebootCamera: return "Redémarrer"
        case .formatSD: return "Formater SD"
        case .formatEMMC: return "Formater eMMC"
        }
    }

    var isDestructive: Bool {
        self != .adasCalibration
    }
}

struct SettingsAndLabView: View {
    @EnvironmentObject private var viewModel: DashboardViewModel

    @State private var ipDraft: String = ""
    @State private var speakerVolume: Double = 70
    @State private var pendingConfirmation: MaintenanceConfirmation?
    @State private var isUpdatingCapturePreset = false

    private let resolutionPresets: [(label: String, param: String)] = [
        ("4K (2160p)", "3840x2160"),
        ("2K (1440p)", "2560x1440"),
        ("1080p", "1920x1080")
    ]

    private let bitratePresets: [(label: String, value: String)] = [
        ("Élevé", "high"),
        ("Standard", "medium"),
        ("Éco", "low")
    ]

    var body: some View {
        NavigationStack {
            Form {
                networkSection
                AuthSettingsSection(authManager: viewModel.authManager)
                clockAndCaptureSection
                firmwareSettingsSection
                maintenanceSection
                labAndAboutSection
            }
            .navigationTitle("Réglages")
            .onAppear {
                if ipDraft.isEmpty {
                    ipDraft = viewModel.dashcamIP
                }
            }
            .onChange(of: viewModel.dashcamIP) { newIP in
                ipDraft = newIP
            }
            .alert(item: $pendingConfirmation) { action in
                Alert(
                    title: Text(action.title),
                    message: Text(action.message),
                    primaryButton: action.isDestructive
                        ? .destructive(Text(action.confirmButtonTitle)) {
                            executeMaintenanceAction(action)
                        }
                        : .default(Text(action.confirmButtonTitle)) {
                            executeMaintenanceAction(action)
                        },
                    secondaryButton: .cancel(Text("Annuler"))
                )
            }
        }
    }

    private var networkSection: some View {
        Section {
            Toggle("Auto-détection IP Wi-Fi", isOn: $viewModel.autoDiscoverIP)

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
                Button {
                    let trimmed = ipDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        if !trimmed.isEmpty && trimmed != viewModel.dashcamIP {
                            viewModel.updateIP(trimmed)
                            await viewModel.refreshAll()
                        } else if viewModel.autoDiscoverIP {
                            await viewModel.autoDiscoverAndConnect()
                        } else {
                            await viewModel.refreshAll()
                        }
                    }
                } label: {
                    Label("Tester / Rechercher", systemImage: "dot.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }

            if !viewModel.discoveredCandidates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Passerelles détectées")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(viewModel.discoveredCandidates, id: \.self) { candidate in
                                Button(candidate) {
                                    ipDraft = candidate
                                    viewModel.updateIP(candidate)
                                    Task {
                                        await viewModel.refreshAll()
                                    }
                                }
                                .font(.caption.monospaced())
                                .buttonStyle(.bordered)
                                .tint(viewModel.dashcamIP == candidate ? .green : .secondary)
                            }
                        }
                    }
                }
            }

            if let wifi = viewModel.localWiFiInfo {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Interface iPhone (\(wifi.interfaceName))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(wifi.ipAddress)
                            .font(.caption.monospaced())
                    }
                    HStack {
                        Text("Masque")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(wifi.netmask)
                            .font(.caption.monospaced())
                    }
                }
            }

            Toggle("Flux RTSP sur TCP", isOn: $viewModel.rtspUseTCP)
            Toggle("Overlay télémétrie sur le lecteur", isOn: $viewModel.showTelemetryOverlay)

            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Label("Réglages iOS (Wi-Fi & Réseau local)", systemImage: "gear")
            }
        } header: {
            Text("Connexion & Réseau")
        } footer: {
            Text("En Wi-Fi direct DDPAI N5 Dual, l'adresse est généralement 193.168.0.1. Activez RTSP sur TCP en cas d'artefacts vidéo.")
        }
    }

    private var clockAndCaptureSection: some View {
        Section("Horloge & Capture") {
            Button {
                Task {
                    await viewModel.syncCameraTime()
                }
            } label: {
                Label("Synchroniser l'heure avec l'iPhone", systemImage: "clock.arrow.2.circlepath")
            }

            Button {
                Task {
                    await viewModel.toggleRecording()
                }
            } label: {
                let isRecording = viewModel.cameraLiveState?.isRecording == true
                HStack {
                    Label(
                        isRecording ? "Arrêter l'enregistrement" : "Démarrer l'enregistrement",
                        systemImage: isRecording ? "record.circle.fill" : "record.circle"
                    )
                    .foregroundStyle(isRecording ? .red : .primary)
                    Spacer()
                    Text(viewModel.cameraLiveState.map { $0.isRecording ? "Actif" : "Arrêté" } ?? "—")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isRecording ? .green : .secondary)
                }
            }

            Button {
                Task {
                    await viewModel.toggleMic()
                }
            } label: {
                let micOn = viewModel.cameraLiveState?.micEnabled ?? true
                HStack {
                    Label(
                        micOn ? "Couper le microphone" : "Activer le microphone",
                        systemImage: micOn ? "mic.fill" : "mic.slash.fill"
                    )
                    Spacer()
                    Text(viewModel.cameraLiveState?.micEnabled.map { $0 ? "Activé" : "Muet" } ?? "—")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(micOn ? .blue : .secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Volume haut-parleur", systemImage: "speaker.wave.2.fill")
                    Spacer()
                    Text("\(Int(speakerVolume)) %")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Slider(value: $speakerVolume, in: 0...100, step: 10) { editing in
                    if !editing {
                        let level = Int(speakerVolume)
                        Task {
                            await viewModel.setSpeakerVolume(level)
                        }
                    }
                }

                HStack(spacing: 8) {
                    ForEach([0, 50, 80, 100], id: \.self) { level in
                        Button("\(level)%") {
                            speakerVolume = Double(level)
                            Task {
                                await viewModel.setSpeakerVolume(level)
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(Int(speakerVolume) == level ? .accentColor : .secondary)
                    }
                }
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Résolution vidéo (APP_AvCapSet)")
                        .font(.subheadline)
                    Spacer()
                    if let currentRes = viewModel.cameraLiveState?.resolution {
                        Text(currentRes)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    ForEach(resolutionPresets, id: \.param) { preset in
                        Button(preset.label) {
                            Task {
                                await applyResolutionPreset(label: preset.label, param: preset.param)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isUpdatingCapturePreset)
                    }
                }
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Débit vidéo (API_SetBitRate)")
                        .font(.subheadline)
                    Spacer()
                    if let currentBitRate = viewModel.cameraLiveState?.bitRate {
                        Text(currentBitRate)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    ForEach(bitratePresets, id: \.value) { preset in
                        Button(preset.label) {
                            Task {
                                await viewModel.sendRaw(cmd: "API_SetBitRate", paramsText: "bitrate=\(preset.value)")
                                viewModel.showToast("Débit défini sur \(preset.label)")
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(.vertical, 4)

            Button {
                pendingConfirmation = .adasCalibration
            } label: {
                Label("Calibration ADAS", systemImage: "viewfinder.circle")
            }
        }
    }

    private var firmwareSettingsSection: some View {
        Section {
            Button {
                Task {
                    await viewModel.loadSettings()
                }
            } label: {
                HStack {
                    Label("Charger les paramètres", systemImage: "arrow.down.circle")
                    Spacer()
                    if viewModel.isLoadingSettings {
                        ProgressView()
                    }
                }
            }
            .disabled(viewModel.isLoadingSettings)

            if viewModel.generalSettings.isEmpty {
                Text("Appuyez sur « Charger les paramètres » pour lire la configuration firmware (API_GeneralQuery).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.generalSettings) { item in
                    GeneralSettingRow(item: item) { newValue in
                        await viewModel.saveSetting(item, newValue: newValue)
                    }
                }
            }
        } header: {
            Text("Paramètres avancés du firmware (API_GeneralQuery)")
        }
    }

    private var maintenanceSection: some View {
        Section {
            Button {
                pendingConfirmation = .restartWiFi
            } label: {
                Label("Redémarrer le Wi-Fi", systemImage: "wifi.exclamationmark")
            }

            Button(role: .destructive) {
                pendingConfirmation = .rebootCamera
            } label: {
                Label("Redémarrer la caméra", systemImage: "power")
            }

            Button(role: .destructive) {
                pendingConfirmation = .formatSD
            } label: {
                Label("Formater la carte microSD", systemImage: "sdcard")
            }

            Button(role: .destructive) {
                pendingConfirmation = .formatEMMC
            } label: {
                Label("Formater l'eMMC interne", systemImage: "internaldrive")
            }
        } header: {
            Text("Maintenance & Zone sensible")
        } footer: {
            Text("Les opérations de formatage effacent définitivement les fichiers enregistrés sur la caméra.")
        }
    }

    private var labAndAboutSection: some View {
        Section("Diagnostic, Lab & À propos") {
            NavigationLink {
                DiagnosticView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Diagnostic complet & Export Logs JSON")
                            .font(.subheadline.weight(.semibold))
                        Text("Sonde réseau, API DDPAI, RTSP/SDP et journaux")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "stethoscope")
                        .foregroundStyle(.blue)
                }
            }

            NavigationLink {
                LabToolsView()
            } label: {
                Label("Console API brute (/vcam/cmd.cgi)", systemImage: "terminal.fill")
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("VisionDash")
                        .font(.headline)
                    Spacer()
                    Text("v2.1")
                        .font(.caption.monospaced().weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                Text("Client compagnon non officiel pour dashcam DDPAI N5 Dual. Inspiré de pwrtux/visiondash (Licence MIT).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func applyResolutionPreset(label: String, param: String) async {
        isUpdatingCapturePreset = true
        defer { isUpdatingCapturePreset = false }
        do {
            _ = try await viewModel.client.setVideoResolution(params: ["resolution": param])
            viewModel.showToast("Résolution appliquée : \(label)")
        } catch {
            viewModel.showToast("Échec résolution : \(error.localizedDescription)")
        }
    }

    private func executeMaintenanceAction(_ action: MaintenanceConfirmation) {
        Task {
            switch action {
            case .adasCalibration:
                await viewModel.triggerADASCalibration()
            case .restartWiFi:
                await viewModel.restartCameraWiFi()
            case .rebootCamera:
                await viewModel.rebootDashcam()
            case .formatSD:
                await viewModel.formatSDCard()
            case .formatEMMC:
                await viewModel.formatInternalEMMC()
            }
        }
    }
}

private struct AuthSettingsSection: View {
    @EnvironmentObject private var viewModel: DashboardViewModel
    @ObservedObject var authManager: AuthSessionManager

    @State private var usernameDraft: String = ""
    @State private var passwordDraft: String = ""

    private var stateBadgeColor: Color {
        switch authManager.state {
        case .authenticated:
            return .green
        case .authenticating:
            return .orange
        case .headerOnlyFallback:
            return .cyan
        case .failed:
            return .red
        case .idle:
            return .secondary
        }
    }

    var body: some View {
        Section {
            Toggle("Authentification session DDPAI", isOn: $authManager.authEnabled)

            HStack {
                Text("Identifiant")
                Spacer()
                TextField("admin", text: $usernameDraft)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
            }

            HStack {
                Text("Mot de passe")
                Spacer()
                SecureField("••••••••", text: $passwordDraft)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            HStack(spacing: 10) {
                Button {
                    authManager.authEnabled = true
                    authManager.saveCredentials(username: usernameDraft, password: passwordDraft)
                    Task {
                        await authManager.establishSession(using: viewModel.client)
                    }
                } label: {
                    Label("Enregistrer & Connecter", systemImage: "key.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isAuthenticating)

                Button(role: .destructive) {
                    Task {
                        await authManager.logout(using: viewModel.client)
                    }
                } label: {
                    Text("Déconnecter")
                }
                .buttonStyle(.bordered)
                .disabled(!authManager.state.isAuthenticated && !isAuthenticating)
            }

            Button {
                usernameDraft = "admin"
                passwordDraft = "admin"
                authManager.authEnabled = true
                authManager.saveCredentials(username: "admin", password: "admin")
                Task {
                    await authManager.establishSession(using: viewModel.client)
                }
            } label: {
                Label("Par défaut (admin / admin)", systemImage: "person.badge.key.fill")
                    .font(.caption.weight(.medium))
            }
            .disabled(isAuthenticating)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Statut session")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(authManager.state.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(stateBadgeColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(stateBadgeColor.opacity(0.14), in: Capsule())
                }

                if let heartbeat = authManager.lastHeartbeatAt {
                    HStack {
                        Text("Dernier heartbeat")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(heartbeat.formatted(date: .omitted, time: .standard))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if !usernameDraft.isEmpty || !passwordDraft.isEmpty {
                    Button(role: .destructive) {
                        authManager.clearCredentials()
                        usernameDraft = ""
                        passwordDraft = ""
                    } label: {
                        Label("Effacer les identifiants du Keychain", systemImage: "trash")
                            .font(.caption)
                    }
                }
            }
        } header: {
            Text("Authentification & Session DDPAI")
        } footer: {
            Text("Authentification HTTP DDPAI via API_RequestSessionID + API_RequestCertificate (identifiants HTTP par défaut : admin / admin, distincts du mot de passe Wi-Fi). Maintient la session via API_HeartBeat.")
        }
        .onAppear {
            if usernameDraft.isEmpty {
                usernameDraft = authManager.username
            }
            if passwordDraft.isEmpty {
                passwordDraft = authManager.password
            }
        }
    }

    private var isAuthenticating: Bool {
        if case .authenticating = authManager.state {
            return true
        }
        return false
    }
}

private struct GeneralSettingRow: View {
    let item: GeneralSettingItem
    let onSave: (String) async -> Void

    @State private var draftValue: String = ""
    @State private var boolValue: Bool = false
    @State private var isSaving: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.isBoolean {
                Toggle(isOn: Binding(
                    get: { boolValue },
                    set: { newBool in
                        boolValue = newBool
                        let encoded = encodedBooleanString(newBool, template: item.value)
                        draftValue = encoded
                        Task {
                            isSaving = true
                            await onSave(encoded)
                            isSaving = false
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.displayName)
                            .font(.subheadline.weight(.medium))
                        Text(item.key)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(isSaving)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName)
                        .font(.subheadline.weight(.medium))
                    Text(item.key)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    TextField("Valeur", text: $draftValue)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    if let intVal = Int(draftValue) {
                        Stepper(
                            "",
                            onIncrement: { draftValue = String(intVal + 1) },
                            onDecrement: { draftValue = String(max(0, intVal - 1)) }
                        )
                        .labelsHidden()
                    }

                    Button {
                        let valueToSave = draftValue
                        Task {
                            isSaving = true
                            await onSave(valueToSave)
                            isSaving = false
                        }
                    } label: {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("OK")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isSaving || draftValue == item.value)
                }
            }
        }
        .padding(.vertical, 2)
        .onAppear {
            syncFromItem(item)
        }
        .onChange(of: item.value) { _ in
            syncFromItem(item)
        }
    }

    private func syncFromItem(_ item: GeneralSettingItem) {
        draftValue = item.value
        let lower = item.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        boolValue = (lower == "1" || lower == "true" || lower == "on" || lower == "yes")
    }

    private func encodedBooleanString(_ flag: Bool, template: String) -> String {
        let lower = template.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "true" || lower == "false" {
            return flag ? "true" : "false"
        }
        if lower == "on" || lower == "off" {
            return flag ? "on" : "off"
        }
        return flag ? "1" : "0"
    }
}
