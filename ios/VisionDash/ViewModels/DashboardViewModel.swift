import Foundation
import Combine

@MainActor
final class DashboardViewModel: ObservableObject {
    private static let ipDefaultsKey = "visiondash.dashcamIP"
    private static let autoDiscoverDefaultsKey = "visiondash_autodiscover"
    private static let rtspTCPDefaultsKey = "visiondash.rtspUseTCP.v2"
    private static let telemetryOverlayDefaultsKey = "visiondash.showTelemetryOverlay"

    @Published var dashcamIP: String {
        didSet {
            client.dashcamIP = dashcamIP
            UserDefaults.standard.set(dashcamIP, forKey: Self.ipDefaultsKey)
        }
    }

    @Published var autoDiscoverIP: Bool {
        didSet {
            UserDefaults.standard.set(autoDiscoverIP, forKey: Self.autoDiscoverDefaultsKey)
        }
    }

    @Published var localWiFiInfo: LocalWiFiInterfaceInfo?
    @Published var discoveredCandidates: [String] = []

    @Published var rtspUseTCP: Bool {
        didSet {
            client.rtspUseTCP = rtspUseTCP
            UserDefaults.standard.set(rtspUseTCP, forKey: Self.rtspTCPDefaultsKey)
        }
    }

    @Published var connectionStatus: ConnectionStatus = .checking
    @Published var deviceInfo: DeviceInfo?
    @Published var storageInfo: StorageInfo?
    @Published var diagnostics: [KeyValueItem] = []
    @Published var recordings: [VideoRecord] = []
    @Published var selectedChannel: CameraChannel = .front
    @Published var selectedCategory: RecordingCategory = .normal
    @Published var sortField: VideoSortField = .date
    @Published var sortDirection: SortDirection = .descending
    @Published var searchQuery: String = ""
    @Published var isLoadingVideos: Bool = false
    @Published var isRefreshingAll: Bool = false
    @Published var errorMessage: String?
    @Published var toastMessage: String?
    @Published var latestSnapshot: SnapshotResult?
    @Published var isCapturingSnapshot: Bool = false
    @Published var rawHistory: [RawCommandResponse] = []
    @Published var isSendingRaw: Bool = false

    // MARK: - v2 Live, Timeline, Telemetry & Settings State

    @Published var playerMode: PlayerMode = .live
    @Published var liveChannel: CameraChannel = .front
    @Published var isMuted: Bool = false
    @Published var timelineSegments: [TimelineSegment] = []
    @Published var recentEvents: [VideoRecord] = []
    @Published var cameraLiveState: CameraLiveState?
    @Published var gpsStatus: GPSStatusInfo?
    @Published var gpsFiles: [VideoRecord] = []
    @Published var gsensorFiles: [VideoRecord] = []
    @Published var activeTrackPoints: [GPSCoordinatePoint] = []
    @Published var generalSettings: [GeneralSettingItem] = []
    @Published var isLoadingSettings: Bool = false

    // MARK: - v2.1 Auth, Playback Telemetry & Overlay State

    @Published var currentPlaybackDate: Date?
    @Published var showTelemetryOverlay: Bool {
        didSet {
            UserDefaults.standard.set(showTelemetryOverlay, forKey: Self.telemetryOverlayDefaultsKey)
        }
    }

    let client: DDPAIClient
    let authManager: AuthSessionManager
    private var toastDismissTask: Task<Void, Never>?

    init(client: DDPAIClient?, authManager: AuthSessionManager) {
        let savedIP = UserDefaults.standard.string(forKey: Self.ipDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedIP = (savedIP?.isEmpty == false) ? savedIP! : DDPAIClient.defaultIP
        let resolvedAutoDiscover = UserDefaults.standard.object(forKey: Self.autoDiscoverDefaultsKey) as? Bool ?? true
        let resolvedRTSPTCP = UserDefaults.standard.object(forKey: Self.rtspTCPDefaultsKey) as? Bool ?? false
        let resolvedTelemetryOverlay = UserDefaults.standard.object(forKey: Self.telemetryOverlayDefaultsKey) as? Bool ?? true

        self.dashcamIP = resolvedIP
        self.autoDiscoverIP = resolvedAutoDiscover
        self.rtspUseTCP = resolvedRTSPTCP
        self.showTelemetryOverlay = resolvedTelemetryOverlay
        self.authManager = authManager

        if let providedClient = client {
            providedClient.dashcamIP = resolvedIP
            providedClient.rtspUseTCP = resolvedRTSPTCP
            self.client = providedClient
        } else {
            let newClient = DDPAIClient(dashcamIP: resolvedIP)
            newClient.rtspUseTCP = resolvedRTSPTCP
            self.client = newClient
        }
    }

    convenience init(client: DDPAIClient? = nil) {
        self.init(client: client, authManager: AuthSessionManager())
    }

    var filteredSortedRecordings: [VideoRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [VideoRecord]
        if query.isEmpty {
            filtered = recordings
        } else {
            filtered = recordings.filter { record in
                record.filenameOnly.lowercased().contains(query)
                    || record.name.lowercased().contains(query)
                    || record.formattedDate.lowercased().contains(query)
            }
        }

        return filtered.sorted { lhs, rhs in
            let ascending: Bool
            switch sortField {
            case .date:
                let lt = lhs.startTimestamp ?? 0
                let rt = rhs.startTimestamp ?? 0
                if lt != rt {
                    ascending = lt < rt
                } else {
                    ascending = lhs.filenameOnly.localizedCaseInsensitiveCompare(rhs.filenameOnly) == .orderedAscending
                }
            case .name:
                let cmp = lhs.filenameOnly.localizedCaseInsensitiveCompare(rhs.filenameOnly)
                if cmp != .orderedSame {
                    ascending = cmp == .orderedAscending
                } else {
                    ascending = (lhs.startTimestamp ?? 0) < (rhs.startTimestamp ?? 0)
                }
            case .duration:
                let ld = lhs.durationSeconds ?? -1
                let rd = rhs.durationSeconds ?? -1
                if ld != rd {
                    ascending = ld < rd
                } else {
                    ascending = (lhs.startTimestamp ?? 0) < (rhs.startTimestamp ?? 0)
                }
            }
            return sortDirection == .ascending ? ascending : !ascending
        }
    }

    func refreshAll() async {
        guard !isRefreshingAll else { return }
        isRefreshingAll = true
        defer { isRefreshingAll = false }

        connectionStatus = .checking
        errorMessage = nil

        let (status, statusItems) = await client.checkStatus()
        connectionStatus = status

        guard status == .online else {
            authManager.stopHeartbeat()
            errorMessage = "Dashcam injoignable sur \(dashcamIP). Vérifiez que l'iPhone est connecté au Wi-Fi de la caméra."
            return
        }

        await authManager.establishSession(using: client)

        async let fetchedDevice = try? client.fetchDeviceInfo()
        async let fetchedStorage = try? client.fetchStorageInfo()
        async let fetchedDiag = client.fetchDiagnostics()
        async let fetchedVideos = try? client.fetchVideos(channel: selectedChannel, category: selectedCategory)
        async let fetchedLiveState = client.fetchCameraState()
        async let fetchedGPS = client.fetchGPSStatus()

        if let dev = await fetchedDevice {
            deviceInfo = dev
        }
        if let stor = await fetchedStorage {
            storageInfo = stor
        }
        let diagItems = await fetchedDiag
        diagnostics = diagItems.isEmpty ? statusItems : diagItems

        if let vids = await fetchedVideos {
            recordings = vids
        }
        cameraLiveState = await fetchedLiveState
        if let gps = await fetchedGPS {
            gpsStatus = gps
        }
        await loadTimelineData(for: liveChannel)
    }

    // MARK: - v2 Network Discovery, Timeline, Controls, Settings & GPS

    func autoDiscoverAndConnect() async {
        let wifi = NetworkDiscovery.currentWiFiInfo()
        localWiFiInfo = wifi
        discoveredCandidates = NetworkDiscovery.candidateDashcamIPs(preferredIP: dashcamIP, wifiInfo: wifi)

        if autoDiscoverIP {
            connectionStatus = .checking
            if let discovered = await NetworkDiscovery.discoverDashcam(preferredIP: dashcamIP) {
                if discovered.ip != dashcamIP {
                    dashcamIP = discovered.ip
                    showToast("Dashcam détectée sur \(discovered.ip)")
                }
            }
        }

        await refreshAll()
    }

    func loadTimelineData(for channel: CameraChannel) async {
        async let normalReq = try? client.fetchVideos(channel: channel, category: .normal)
        async let eventsReq = try? client.fetchVideos(channel: channel, category: .events)
        async let parkingReq = try? client.fetchVideos(channel: channel, category: .parking)

        let normalVideos = (await normalReq) ?? []
        let eventVideos = (await eventsReq) ?? []
        let parkingVideos = (await parkingReq) ?? []

        AppLogStore.record(
            "Timeline \(channel.shortLabel): \(normalVideos.count) clips, \(eventVideos.count) événements, \(parkingVideos.count) parking",
            category: "Timeline"
        )

        let combined = normalVideos + eventVideos + parkingVideos
        var seenSegmentIDs = Set<String>()
        var segments: [TimelineSegment] = []

        for record in combined {
            guard let startTS = record.startTimestamp, startTS > 0 else { continue }
            guard seenSegmentIDs.insert(record.id).inserted else { continue }

            let startDate = Date(timeIntervalSince1970: startTS)
            let resolvedEndTS = max(startTS + 1, record.endTimestamp ?? (startTS + 60))
            let endDate = Date(timeIntervalSince1970: resolvedEndTS)

            segments.append(
                TimelineSegment(
                    id: record.id,
                    record: record,
                    startDate: startDate,
                    endDate: endDate,
                    category: record.category
                )
            )
        }

        timelineSegments = segments.sorted { $0.startDate < $1.startDate }

        var seenEventIDs = Set<String>()
        let mergedEvents = (eventVideos + parkingVideos).filter { seenEventIDs.insert($0.id).inserted }
        recentEvents = mergedEvents.sorted { ($0.startTimestamp ?? 0) > ($1.startTimestamp ?? 0) }
    }

    func switchToLive() {
        currentPlaybackDate = nil
        playerMode = .live
        Task {
            await client.notifyLiveState(active: true)
        }
    }

    func updatePlaybackProgress(record: VideoRecord, currentSeconds: TimeInterval) {
        guard let startTS = record.startTimestamp, startTS > 0 else { return }
        currentPlaybackDate = Date(timeIntervalSince1970: startTS + max(0, currentSeconds))
    }

    func advanceToNextSegment() {
        guard case .playback(let currentRecord, _) = playerMode else {
            return
        }

        let sorted = timelineSegments
            .filter { $0.record.channel == currentRecord.channel }
            .sorted { $0.startDate < $1.startDate }

        if let currentIndex = sorted.firstIndex(where: { $0.record.id == currentRecord.id }),
           currentIndex + 1 < sorted.count {
            let next = sorted[currentIndex + 1]
            liveChannel = next.record.channel
            playerMode = .playback(record: next.record, seekOffset: 0)
            currentPlaybackDate = next.startDate
        } else {
            switchToLive()
        }
    }

    func jumpToPreviousSegment() {
        let targetChannel: CameraChannel
        if case .playback(let currentRecord, _) = playerMode {
            targetChannel = currentRecord.channel
        } else {
            targetChannel = liveChannel
        }

        let sorted = timelineSegments
            .filter { $0.record.channel == targetChannel }
            .sorted { $0.startDate < $1.startDate }

        guard !sorted.isEmpty else {
            showToast("Aucun enregistrement précédent disponible.")
            return
        }

        switch playerMode {
        case .live:
            if let last = sorted.last {
                liveChannel = last.record.channel
                playerMode = .playback(record: last.record, seekOffset: 0)
                currentPlaybackDate = last.startDate
            }
        case .playback(let currentRecord, _):
            if let currentIndex = sorted.firstIndex(where: { $0.record.id == currentRecord.id }) {
                if currentIndex > 0 {
                    let prev = sorted[currentIndex - 1]
                    liveChannel = prev.record.channel
                    playerMode = .playback(record: prev.record, seekOffset: 0)
                    currentPlaybackDate = prev.startDate
                } else {
                    showToast("Début des enregistrements atteint.")
                }
            } else if let last = sorted.last {
                liveChannel = last.record.channel
                playerMode = .playback(record: last.record, seekOffset: 0)
                currentPlaybackDate = last.startDate
            }
        }
    }

    func jumpToNextSegment() {
        switch playerMode {
        case .playback:
            advanceToNextSegment()
        case .live:
            showToast("Déjà en direct.")
        }
    }

    func seekTimeline(to date: Date) {
        if let match = timelineSegments.first(where: { $0.startDate <= date && date <= $0.endDate }) {
            let offset = max(0, date.timeIntervalSince(match.startDate))
            liveChannel = match.record.channel
            playerMode = .playback(record: match.record, seekOffset: offset)
            currentPlaybackDate = date
            return
        }

        if let nearest = timelineSegments.min(by: { lhs, rhs in
            let lDist = max(0, max(lhs.startDate.timeIntervalSince(date), date.timeIntervalSince(lhs.endDate)))
            let rDist = max(0, max(rhs.startDate.timeIntervalSince(date), date.timeIntervalSince(rhs.endDate)))
            return lDist < rDist
        }) {
            liveChannel = nearest.record.channel
            playerMode = .playback(record: nearest.record, seekOffset: 0)
            currentPlaybackDate = nearest.startDate
            return
        }

        showToast("Aucun enregistrement disponible sur la timeline.")
    }

    func jumpToEvent(_ record: VideoRecord) {
        liveChannel = record.channel
        playerMode = .playback(record: record, seekOffset: 0)
        currentPlaybackDate = record.startTimestamp.map { Date(timeIntervalSince1970: $0) }
    }

    func toggleRecording() async {
        let target = !(cameraLiveState?.isRecording ?? true)
        errorMessage = nil
        do {
            _ = try await client.setRecording(enabled: target)
            if var state = cameraLiveState {
                state.isRecording = target
                cameraLiveState = state
            } else {
                cameraLiveState = await client.fetchCameraState()
            }
            showToast(target ? "Enregistrement démarré." : "Enregistrement arrêté.")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Erreur enregistrement : \(error.localizedDescription)")
        }
    }

    func toggleMic() async {
        let currentMic = cameraLiveState?.micEnabled ?? !isMuted
        let target = !currentMic
        errorMessage = nil
        do {
            _ = try await client.setMicEnabled(target)
            if var state = cameraLiveState {
                state.micEnabled = target
                cameraLiveState = state
            } else {
                cameraLiveState = await client.fetchCameraState()
            }
            showToast(target ? "Microphone activé." : "Microphone coupé.")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Erreur micro : \(error.localizedDescription)")
        }
    }

    func setSpeakerVolume(_ level: Int) async {
        errorMessage = nil
        do {
            _ = try await client.setSpeakerVolume(level)
            showToast("Volume réglé sur \(level).")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Erreur volume : \(error.localizedDescription)")
        }
    }

    func syncCameraTime() async {
        errorMessage = nil
        do {
            _ = try await client.syncDateTime(Date())
            showToast("Date et heure synchronisées.")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec synchronisation heure : \(error.localizedDescription)")
        }
    }

    func loadSettings() async {
        guard !isLoadingSettings else { return }
        isLoadingSettings = true
        errorMessage = nil
        defer { isLoadingSettings = false }

        do {
            generalSettings = try await client.fetchGeneralSettings()
        } catch {
            errorMessage = error.localizedDescription
            showToast("Impossible de charger les réglages : \(error.localizedDescription)")
        }
    }

    func saveSetting(_ item: GeneralSettingItem, newValue: String) async {
        errorMessage = nil
        do {
            _ = try await client.saveGeneralSetting(key: item.key, value: newValue)
            if let idx = generalSettings.firstIndex(where: { $0.id == item.id }) {
                generalSettings[idx].value = newValue
            }
            showToast("\(item.displayName) mis à jour.")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec sauvegarde (\(item.key)) : \(error.localizedDescription)")
        }
    }

    func loadGPSAndTracks() async {
        async let fetchedStatus = client.fetchGPSStatus()
        async let fetchedGPSFiles = try? client.fetchGPSFileList()
        async let fetchedGSensorFiles = try? client.fetchGSensorFileList()

        if let status = await fetchedStatus {
            gpsStatus = status
        }
        if let gpsList = await fetchedGPSFiles {
            gpsFiles = gpsList
        }
        if let gsensorList = await fetchedGSensorFiles {
            gsensorFiles = gsensorList
        }
    }

    func loadTrackPreview(for record: VideoRecord) async {
        errorMessage = nil
        do {
            let content = try await client.downloadTextFile(remotePath: record.name)
            let points = DDPAIResponseParser.parseGPSTrackContent(content)
            activeTrackPoints = points
            if points.isEmpty {
                showToast("Aucun point GPS exploitable dans \(record.filenameOnly).")
            } else {
                showToast("\(points.count) points GPS chargés.")
            }
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec chargement trace GPS : \(error.localizedDescription)")
        }
    }

    func deleteEvent(_ record: VideoRecord) async {
        errorMessage = nil
        do {
            _ = try await client.deleteEvent(filename: record.name)
            recordings.removeAll { $0.id == record.id }
            recentEvents.removeAll { $0.id == record.id }
            timelineSegments.removeAll { $0.record.id == record.id }
            showToast("\(record.filenameOnly) supprimé.")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec suppression : \(error.localizedDescription)")
        }
    }

    func formatSDCard() async {
        errorMessage = nil
        do {
            _ = try await client.formatSDCard()
            showToast("Formatage de la carte SD lancé.")
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec formatage SD : \(error.localizedDescription)")
        }
    }

    func formatInternalEMMC() async {
        errorMessage = nil
        do {
            _ = try await client.formatInternalEMMC()
            showToast("Formatage eMMC lancé.")
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec formatage eMMC : \(error.localizedDescription)")
        }
    }

    func restartCameraWiFi() async {
        errorMessage = nil
        do {
            authManager.stopHeartbeat()
            _ = try await client.restartWiFi()
            connectionStatus = .checking
            showToast("Redémarrage du Wi-Fi caméra demandé.")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec redémarrage Wi-Fi : \(error.localizedDescription)")
        }
    }

    func triggerADASCalibration() async {
        errorMessage = nil
        do {
            _ = try await client.triggerADASCalibration()
            showToast("Calibration ADAS déclenchée.")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec calibration ADAS : \(error.localizedDescription)")
        }
    }

    func loadRecordings() async {
        isLoadingVideos = true
        errorMessage = nil
        defer { isLoadingVideos = false }

        do {
            let list = try await client.fetchVideos(channel: selectedChannel, category: selectedCategory)
            recordings = list
            connectionStatus = .online
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func captureSnapshot() async {
        guard !isCapturingSnapshot else { return }
        isCapturingSnapshot = true
        errorMessage = nil
        defer { isCapturingSnapshot = false }

        do {
            let result = try await client.captureSnapshot()
            latestSnapshot = result
            showToast(result.imageData != nil ? "Photo capturée et chargée." : "Commande photo envoyée.")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec de la capture : \(error.localizedDescription)")
        }
    }

    func rebootDashcam() async {
        errorMessage = nil
        do {
            authManager.stopHeartbeat()
            _ = try await client.reboot()
            connectionStatus = .checking
            showToast("Redémarrage de la dashcam demandé.")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Échec du redémarrage : \(error.localizedDescription)")
        }
    }

    func sendRaw(cmd: String, paramsText: String) async {
        let trimmedCmd = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty else {
            showToast("Veuillez saisir une commande.")
            return
        }

        isSendingRaw = true
        errorMessage = nil
        defer { isSendingRaw = false }

        let parsedParams = parseParamsText(paramsText)
        do {
            let response = try await client.sendRawCommand(cmd: trimmedCmd, extraParams: parsedParams)
            rawHistory.insert(response, at: 0)
            showToast("\(trimmedCmd) · HTTP \(response.statusCode) (\(response.elapsedMs) ms)")
        } catch {
            errorMessage = error.localizedDescription
            showToast("Erreur : \(error.localizedDescription)")
        }
    }

    func showToast(_ message: String) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    func updateIP(_ newIP: String) {
        let cleaned = newIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = cleaned.isEmpty ? DDPAIClient.defaultIP : cleaned
        dashcamIP = target
        showToast("IP mise à jour : \(target)")
    }

    private func parseParamsText(_ text: String) -> [String: String] {
        var params: [String: String] = [:]
        let tokens = text
            .replacingOccurrences(of: "&", with: "\n")
            .components(separatedBy: .newlines)

        for rawToken in tokens {
            let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty, let eqIdx = token.firstIndex(of: "=") else { continue }
            let key = String(token[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(token[token.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                params[key] = value
            }
        }
        return params
    }
}
