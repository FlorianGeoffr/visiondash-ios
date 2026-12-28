import Foundation
import Network
import UIKit
import Combine

struct DiagnosticCommandProbe: Identifiable, Codable, Equatable {
    let id: UUID
    let command: String
    let url: String
    let httpStatus: Int?
    let elapsedMs: Int
    let setCookie: String?
    let ok: Bool
    let itemCount: Int?
    let bodyPreview: String
    let error: String?

    init(
        id: UUID = UUID(),
        command: String,
        url: String,
        httpStatus: Int?,
        elapsedMs: Int,
        setCookie: String?,
        ok: Bool,
        itemCount: Int?,
        bodyPreview: String,
        error: String?
    ) {
        self.id = id
        self.command = command
        self.url = url
        self.httpStatus = httpStatus
        self.elapsedMs = elapsedMs
        self.setCookie = setCookie
        self.ok = ok
        self.itemCount = itemCount
        self.bodyPreview = bodyPreview
        self.error = error
    }
}

struct DiagnosticRTSPProbe: Identifiable, Codable, Equatable {
    let id: UUID
    let path: String
    let url: String
    let optionsStatus: String?
    let describeStatus: String?
    let setupStatus: String?
    let playStatus: String?
    let rtpBytesReceived: Int?
    let sdpPreview: String?
    let error: String?

    init(
        id: UUID = UUID(),
        path: String,
        url: String,
        optionsStatus: String?,
        describeStatus: String?,
        setupStatus: String? = nil,
        playStatus: String? = nil,
        rtpBytesReceived: Int? = nil,
        sdpPreview: String?,
        error: String?
    ) {
        self.id = id
        self.path = path
        self.url = url
        self.optionsStatus = optionsStatus
        self.describeStatus = describeStatus
        self.setupStatus = setupStatus
        self.playStatus = playStatus
        self.rtpBytesReceived = rtpBytesReceived
        self.sdpPreview = sdpPreview
        self.error = error
    }
}

struct DiagnosticPortProbe: Identifiable, Codable, Equatable {
    let id: UUID
    let port: Int
    let open: Bool
    let elapsedMs: Int

    init(id: UUID = UUID(), port: Int, open: Bool, elapsedMs: Int) {
        self.id = id
        self.port = port
        self.open = open
        self.elapsedMs = elapsedMs
    }
}

struct DiagnosticReport: Identifiable, Codable, Equatable {
    let id: UUID
    let generatedAt: Date
    let appVersion: String
    let iosVersion: String
    let deviceModel: String
    let screenBounds: String
    let screenScale: Double
    let hasMobileVLCKit: Bool
    let dashcamIP: String
    let localWiFiIP: String?
    let localWiFiNetmask: String?
    let candidateIPs: [String]
    let authState: String
    let openPorts: [DiagnosticPortProbe]
    let commandProbes: [DiagnosticCommandProbe]
    let rtspProbes: [DiagnosticRTSPProbe]
    let appLogs: [AppLogEntry]
    let vlcLogs: [String]?

    init(
        id: UUID = UUID(),
        generatedAt: Date = Date(),
        appVersion: String,
        iosVersion: String,
        deviceModel: String,
        screenBounds: String,
        screenScale: Double,
        hasMobileVLCKit: Bool,
        dashcamIP: String,
        localWiFiIP: String?,
        localWiFiNetmask: String?,
        candidateIPs: [String],
        authState: String,
        openPorts: [DiagnosticPortProbe],
        commandProbes: [DiagnosticCommandProbe],
        rtspProbes: [DiagnosticRTSPProbe],
        appLogs: [AppLogEntry],
        vlcLogs: [String]? = nil
    ) {
        self.id = id
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.iosVersion = iosVersion
        self.deviceModel = deviceModel
        self.screenBounds = screenBounds
        self.screenScale = screenScale
        self.hasMobileVLCKit = hasMobileVLCKit
        self.dashcamIP = dashcamIP
        self.localWiFiIP = localWiFiIP
        self.localWiFiNetmask = localWiFiNetmask
        self.candidateIPs = candidateIPs
        self.authState = authState
        self.openPorts = openPorts
        self.commandProbes = commandProbes
        self.rtspProbes = rtspProbes
        self.appLogs = appLogs
        self.vlcLogs = vlcLogs
    }
}

struct SavedDiagnosticFile: Identifiable, Equatable {
    let id: String
    let url: URL
    let filename: String
    let fileSize: Int64
    let createdAt: Date
}

enum DiagnosticSecretRedactor {
    private static let sensitiveKeys = "password|pwd|sn|uuid|uid|macaddr|btmacaddr|mac|chipsn|cid|default_user|nickname|ssid|imei|iccid|imsi|phone|token|acSessionId|sessionid|ordernum|lat|latitude|lon|lng|longitude"

    private static let regularJSONStringRegex = try? NSRegularExpression(
        pattern: "(\"(\(sensitiveKeys))\"\\s*:\\s*)\"((?:[^\"\\\\]|\\\\.)*)\"",
        options: [.caseInsensitive]
    )

    private static let regularJSONScalarRegex = try? NSRegularExpression(
        pattern: "(\"(\(sensitiveKeys))\"\\s*:\\s*)(-?\\d+(?:\\.\\d+)?(?:[eE][+-]?\\d+)?)",
        options: [.caseInsensitive]
    )

    private static let escapedJSONStringRegex = try? NSRegularExpression(
        pattern: "(\\\\\"(\(sensitiveKeys))\\\\\"\\s*:\\s*)\\\\\"([^\\\\\"]*)\\\\\"",
        options: [.caseInsensitive]
    )

    private static let escapedJSONScalarRegex = try? NSRegularExpression(
        pattern: "(\\\\\"(\(sensitiveKeys))\\\\\"\\s*:\\s*)(-?\\d+(?:\\.\\d+)?(?:[eE][+-]?\\d+)?)",
        options: [.caseInsensitive]
    )

    private static let doubleEscapedJSONStringRegex = try? NSRegularExpression(
        pattern: #"(\\{3}"("# + sensitiveKeys + #")\\{3}"\s*:\s*)\\{3}"(.*?)\\{3}""#,
        options: [.caseInsensitive]
    )

    private static let doubleEscapedJSONScalarRegex = try? NSRegularExpression(
        pattern: #"(\\{3}"("# + sensitiveKeys + #")\\{3}"\s*:\s*)(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)"#,
        options: [.caseInsensitive]
    )

    private static let basicAuthHeaderRegex = try? NSRegularExpression(
        pattern: "(Authorization\\s*:\\s*Basic\\s+)[A-Za-z0-9+/=]+",
        options: [.caseInsensitive]
    )

    private static let setCookieSessionRegex = try? NSRegularExpression(
        pattern: #"((?:Set-Cookie\s*:\s*)?(?:SessionID|JSESSIONID)=)[^;\s,]+"#,
        options: [.caseInsensitive]
    )

    static func redact(_ text: String) -> String {
        var result = text

        if let regex = doubleEscapedJSONStringRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: #"$1\\\\\\"[REDACTED]\\\\\\""#)
        }

        if let regex = doubleEscapedJSONScalarRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: #"$1\\\\\\"[REDACTED]\\\\\\""#)
        }

        if let regex = escapedJSONStringRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1\\\\\"[REDACTED]\\\\\"")
        }

        if let regex = escapedJSONScalarRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1\\\\\"[REDACTED]\\\\\"")
        }

        if let regex = regularJSONStringRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1\"[REDACTED]\"")
        }

        if let regex = regularJSONScalarRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1\"[REDACTED]\"")
        }

        if let regex = basicAuthHeaderRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1[REDACTED]")
        }

        if let regex = setCookieSessionRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1***")
        }

        return result
    }
}

private final class ResumeOnceBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }
}

@MainActor
final class DiagnosticService: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var progress: Double = 0
    @Published var currentStepLabel: String = ""
    @Published var redactSecrets: Bool = true
    @Published var latestReport: DiagnosticReport?
    @Published var latestFileURL: URL?
    @Published var savedFiles: [SavedDiagnosticFile] = []

    let diagnosticsDirectory: URL

    private static let readOnlyCommands: [String] = [
        "G_DEV_TYPE",
        "API_GetBaseInfo",
        "API_QueryBaseInfo",
        "API_HwinfoQuery",
        "API_QueryAbility",
        "API_QueryCameraAbility",
        "API_GetStorageInfo",
        "API_GetTFCardSmartInfo",
        "API_GeneralQuery",
        "API_GetModuleState",
        "API_GetCameraState",
        "API_GetMicHardwareState",
        "APP_AvCapReq",
        "API_GetBitRate",
        "API_GetRearCamConnectInfo",
        "API_GetRearCamBaseInfo",
        "API_GetGPSInfo",
        "API_GetGpsState",
        "API_GetRadarInfo",
        "API_GetLedState",
        "API_GetCamWifiCapacity",
        "API_QueryWifiSsidPwd",
        "APP_PlaybackListReq",
        "APP_PlaybackListReq_RearCam",
        "APP_EventListReq",
        "APP_EventListReq_RearCam",
        "APP_ParkingEventListReq",
        "APP_FirstStorageFileListReq",
        "API_GpsFileListReq",
        "API_GsnFileListReq",
        "API_RequestSessionID"
    ]

    private static let scanPorts: [Int] = [80, 443, 554, 1123, 6100, 6200, 8000, 8080]
    private static let allRTSPPaths: [String] = [
        "/liveRTSP/av4",
        "/liveRTSP/av5",
        "/liveRTSP/av0",
        "/liveRTSP/av1",
        "/liveRTSP/av2"
    ]

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.diagnosticsDirectory = docs.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: diagnosticsDirectory, withIntermediateDirectories: true)
        refreshSavedFiles()
    }

    func refreshSavedFiles() {
        try? FileManager.default.createDirectory(at: diagnosticsDirectory, withIntermediateDirectories: true)
        let keys: [URLResourceKey] = [.fileSizeKey, .creationDateKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: diagnosticsDirectory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            savedFiles = []
            return
        }

        savedFiles = urls
            .filter { $0.pathExtension.lowercased() == "json" }
            .compactMap { url -> SavedDiagnosticFile? in
                let values = try? url.resourceValues(forKeys: Set(keys))
                let size = Int64(values?.fileSize ?? 0)
                let created = values?.creationDate ?? values?.contentModificationDate ?? Date.distantPast
                return SavedDiagnosticFile(
                    id: url.path,
                    url: url,
                    filename: url.lastPathComponent,
                    fileSize: size,
                    createdAt: created
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func deleteFile(_ file: SavedDiagnosticFile) {
        try? FileManager.default.removeItem(at: file.url)
        if latestFileURL == file.url {
            latestFileURL = nil
        }
        refreshSavedFiles()
    }

    func runFullDiagnostic(
        client: DDPAIClient,
        authManager: AuthSessionManager,
        wifiInfo: LocalWiFiInterfaceInfo?,
        candidates: [String]
    ) async -> URL? {
        guard !isRunning else { return nil }
        isRunning = true
        progress = 0
        currentStepLabel = "Initialisation du diagnostic…"
        defer { isRunning = false }

        let shouldRedact = redactSecrets
        let host = Self.extractHost(from: client.dashcamIP)
        let httpPort = Self.extractPort(from: client.dashcamIP)

        let totalSteps = Double(Self.scanPorts.count + Self.readOnlyCommands.count + 3 + Self.allRTSPPaths.count + 1)
        var completedSteps = 0.0

        func advanceProgress(_ label: String) {
            completedSteps += 1
            currentStepLabel = label
            progress = min(1.0, completedSteps / totalSteps)
        }

        AppLogStore.record("Démarrage du diagnostic complet sur \(client.dashcamIP)", category: "Diag")

        // 1. TCP Port Scan
        var portProbes: [DiagnosticPortProbe] = []
        for port in Self.scanPorts {
            currentStepLabel = "Scan port TCP \(port)…"
            let probe = await Self.probeTCPPort(host: host, port: port, timeout: 1.5)
            portProbes.append(probe)
            advanceProgress("Port \(port) : \(probe.open ? "ouvert" : "fermé")")
        }

        // 2. Read-only HTTP API Probes
        var commandProbes: [DiagnosticCommandProbe] = []
        var firstPlaybackRecord: VideoRecord?
        var firstEventRecord: VideoRecord?

        for cmd in Self.readOnlyCommands {
            currentStepLabel = "Sonde \(cmd)…"
            if let url = Self.commandURL(host: host, port: httpPort, cmd: cmd) {
                let (probe, rawBody) = await probeHTTPCommandWithBody(client: client, label: cmd, url: url, redact: shouldRedact)
                commandProbes.append(probe)

                if cmd == "APP_PlaybackListReq", let body = rawBody {
                    firstPlaybackRecord = DDPAIResponseParser.parseVideoList(body, channel: .front, category: .normal).first
                } else if cmd == "APP_EventListReq", let body = rawBody {
                    firstEventRecord = DDPAIResponseParser.parseVideoList(body, channel: .front, category: .events).first
                }
            }
            advanceProgress("Sonde \(cmd)")
        }

        // GET Range probes on first playback and event items (camera drops HTTP HEAD)
        currentStepLabel = "Sonde GET Range (Playback[0])…"
        if let playbackItem = firstPlaybackRecord,
           let fileURL = client.directFileURL(for: playbackItem.name) {
            let rangeProbe = await probeRangeEndpoint(client: client, label: "GET Range (Playback[0])", url: fileURL, redact: shouldRedact)
            commandProbes.append(rangeProbe)
        }
        advanceProgress("GET Range (Playback[0])")

        currentStepLabel = "Sonde GET Range (Event[0])…"
        if let eventItem = firstEventRecord,
           let fileURL = client.directFileURL(for: eventItem.name) {
            let rangeProbe = await probeRangeEndpoint(client: client, label: "GET Range (Event[0])", url: fileURL, redact: shouldRedact)
            commandProbes.append(rangeProbe)
        }
        advanceProgress("GET Range (Event[0])")

        // Config.cgi SD0 probe
        currentStepLabel = "Sonde Config.cgi SD0…"
        if let configURL = Self.configCGIURL(host: host, port: httpPort) {
            let configProbe = await probeHTTPCommand(client: client, label: "Config.cgi (SD0)", url: configURL, redact: shouldRedact)
            commandProbes.append(configProbe)
        }
        advanceProgress("Config.cgi SD0")

        // 3. RTSP Probe
        let port554Open = portProbes.first(where: { $0.port == 554 })?.open ?? false
        let rtspPaths = port554Open ? Self.allRTSPPaths : ["/liveRTSP/av4", "/liveRTSP/av5"]
        var rtspProbes: [DiagnosticRTSPProbe] = []
        for path in rtspPaths {
            currentStepLabel = "Sonde RTSP \(path)…"
            let rtspProbe = await Self.probeRTSP(host: host, path: path, redact: shouldRedact)
            rtspProbes.append(rtspProbe)
            advanceProgress("RTSP \(path)")
        }

        // 4. Assemble & save report
        currentStepLabel = "Génération du rapport JSON…"
        let bundleVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.5.0"
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "7"
        let bounds = UIScreen.main.bounds
        let screenBoundsStr = "\(Int(bounds.width))x\(Int(bounds.height))"

        #if canImport(MobileVLCKit)
        let hasVLC = true
        #else
        let hasVLC = false
        #endif

        let capturedLogs = AppLogStore.shared.entries.map { entry in
            AppLogEntry(
                id: entry.id,
                timestamp: entry.timestamp,
                level: entry.level,
                category: entry.category,
                message: shouldRedact ? DiagnosticSecretRedactor.redact(entry.message) : entry.message
            )
        }

        let rawVLCLogs = VLCPlayerController.readRecentVLCLogs(maxLines: 80)
        let capturedVLCLogs: [String]? = rawVLCLogs.isEmpty ? nil : rawVLCLogs.map { line in
            shouldRedact ? DiagnosticSecretRedactor.redact(line) : line
        }

        let report = DiagnosticReport(
            appVersion: "\(bundleVersion) (\(buildNumber))",
            iosVersion: UIDevice.current.systemVersion,
            deviceModel: UIDevice.current.model,
            screenBounds: screenBoundsStr,
            screenScale: Double(UIScreen.main.scale),
            hasMobileVLCKit: hasVLC,
            dashcamIP: client.dashcamIP,
            localWiFiIP: wifiInfo?.ipAddress,
            localWiFiNetmask: wifiInfo?.netmask,
            candidateIPs: candidates,
            authState: authManager.state.label,
            openPorts: portProbes,
            commandProbes: commandProbes,
            rtspProbes: rtspProbes,
            appLogs: capturedLogs,
            vlcLogs: capturedVLCLogs
        )

        latestReport = report

        let fileURL = saveReportToDisk(report)
        latestFileURL = fileURL
        refreshSavedFiles()
        advanceProgress("Diagnostic terminé")

        if let fileURL {
            AppLogStore.record("Rapport diagnostic enregistré : \(fileURL.lastPathComponent)", category: "Diag")
        }
        return fileURL
    }

    // MARK: - Private Helpers

    private func probeHTTPCommand(
        client: DDPAIClient,
        label: String,
        url: URL,
        redact: Bool
    ) async -> DiagnosticCommandProbe {
        await probeHTTPCommandWithBody(client: client, label: label, url: url, redact: redact).probe
    }

    private func probeHTTPCommandWithBody(
        client: DDPAIClient,
        label: String,
        url: URL,
        redact: Bool
    ) async -> (probe: DiagnosticCommandProbe, body: Data?) {
        let result = await client.probeEndpoint(url: url, timeout: 4)
        let rawSetCookie = result.headers.first { $0.key.lowercased() == "set-cookie" }?.value
        let setCookie = rawSetCookie.map { redact ? DiagnosticSecretRedactor.redact($0) : $0 }

        let itemCount = result.body.flatMap { Self.countArrayItems(in: $0) }
        var preview = result.body.map { Self.smartTruncatedBody($0) } ?? ""
        if redact {
            preview = DiagnosticSecretRedactor.redact(preview)
        }

        let isHTTP2xx = result.statusCode.map { (200..<300).contains($0) } ?? false
        let probe = DiagnosticCommandProbe(
            command: label,
            url: url.absoluteString,
            httpStatus: result.statusCode,
            elapsedMs: result.elapsedMs,
            setCookie: setCookie,
            ok: isHTTP2xx && result.error == nil,
            itemCount: itemCount,
            bodyPreview: preview,
            error: result.error
        )
        return (probe: probe, body: result.body)
    }

    private func probeRangeEndpoint(
        client: DDPAIClient,
        label: String,
        url: URL,
        redact: Bool
    ) async -> DiagnosticCommandProbe {
        let result = await client.probeEndpoint(
            url: url,
            method: "GET",
            timeout: 4,
            extraHeaders: ["Range": "bytes=0-1023"]
        )
        let contentRange = result.headers.first { $0.key.lowercased() == "content-range" }?.value
        let contentLength = result.headers.first { $0.key.lowercased() == "content-length" }?.value
        let contentType = result.headers.first { $0.key.lowercased() == "content-type" }?.value
        let acceptRanges = result.headers.first { $0.key.lowercased() == "accept-ranges" }?.value

        var previewParts: [String] = []
        if let contentRange {
            previewParts.append("Content-Range: \(contentRange)")
        }
        previewParts.append("Content-Length: \(contentLength ?? "—")")
        if let contentType {
            previewParts.append("Content-Type: \(contentType)")
        }
        if let acceptRanges {
            previewParts.append("Accept-Ranges: \(acceptRanges)")
        }
        previewParts.append("Reçu: \(result.body?.count ?? 0) o")
        var preview = previewParts.joined(separator: ", ")
        if redact {
            preview = DiagnosticSecretRedactor.redact(preview)
        }

        let isHTTP2xx = result.statusCode.map { (200..<300).contains($0) } ?? false
        return DiagnosticCommandProbe(
            command: label,
            url: url.absoluteString,
            httpStatus: result.statusCode,
            elapsedMs: result.elapsedMs,
            setCookie: nil,
            ok: isHTTP2xx && result.error == nil,
            itemCount: nil,
            bodyPreview: preview,
            error: result.error
        )
    }

    private func saveReportToDisk(_ report: DiagnosticReport) -> URL? {
        try? FileManager.default.createDirectory(at: diagnosticsDirectory, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "visiondash-diag-\(formatter.string(from: report.generatedAt)).json"
        let targetURL = diagnosticsDirectory.appendingPathComponent(filename)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        guard let data = try? encoder.encode(report) else {
            return nil
        }

        do {
            try data.write(to: targetURL, options: [.atomic])
            return targetURL
        } catch {
            AppLogStore.record("Erreur écriture rapport diagnostic : \(error.localizedDescription)", level: "ERROR", category: "Diag")
            return nil
        }
    }

    private static func extractHost(from address: String) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
        return parts.first ?? DDPAIClient.defaultIP
    }

    private static func extractPort(from address: String) -> Int? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return Int(parts[1])
    }

    private static func commandURL(host: String, port: Int?, cmd: String) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = "/vcam/cmd.cgi"
        components.queryItems = [URLQueryItem(name: "cmd", value: cmd)]
        return components.url
    }

    private static func configCGIURL(host: String, port: Int?) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = "/vcam/Config.cgi"
        components.queryItems = [
            URLQueryItem(name: "action", value: "get"),
            URLQueryItem(name: "property", value: "Camera.Menu.SD0.*")
        ]
        return components.url
    }

    private static func countArrayItems(in data: Data) -> Int? {
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return findFirstArrayCount(in: obj)
    }

    private static func findFirstArrayCount(in node: Any) -> Int? {
        if let arr = node as? [Any] {
            return arr.count
        }
        if let str = node as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if (trimmed.hasPrefix("[") || trimmed.hasPrefix("{")),
               let innerData = trimmed.data(using: .utf8),
               let innerObj = try? JSONSerialization.jsonObject(with: innerData, options: [.fragmentsAllowed]) {
                return findFirstArrayCount(in: innerObj)
            }
            return nil
        }
        if let dict = node as? [String: Any] {
            for key in ["event", "events", "file", "list", "files", "videos", "data"] {
                if let val = dict[key], let count = findFirstArrayCount(in: val) {
                    return count
                }
            }
        }
        return nil
    }

    private static func smartTruncatedBody(_ data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            let truncated = truncateArrays(in: obj, maxItems: 3)
            if JSONSerialization.isValidJSONObject(truncated),
               let prettyData = try? JSONSerialization.data(withJSONObject: truncated, options: [.prettyPrinted, .sortedKeys]),
               let pretty = String(data: prettyData, encoding: .utf8) {
                return capLength(pretty, maxChars: 4000)
            }
        }
        let text = String(data: data, encoding: .utf8) ?? "<binaire \(data.count) octets>"
        return capLength(text, maxChars: 4000)
    }

    private static func truncateArrays(in node: Any, maxItems: Int) -> Any {
        if let arr = node as? [Any] {
            if arr.count > maxItems {
                var slice = Array(arr.prefix(maxItems)).map { truncateArrays(in: $0, maxItems: maxItems) }
                slice.append("... (+\(arr.count - maxItems) éléments tronqués, total \(arr.count))")
                return slice
            }
            return arr.map { truncateArrays(in: $0, maxItems: maxItems) }
        }
        if let str = node as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if (trimmed.hasPrefix("[") || trimmed.hasPrefix("{")),
               let innerData = trimmed.data(using: .utf8),
               let innerObj = try? JSONSerialization.jsonObject(with: innerData, options: [.fragmentsAllowed]) {
                let truncatedInner = truncateArrays(in: innerObj, maxItems: maxItems)
                if JSONSerialization.isValidJSONObject(truncatedInner),
                   let reencoded = try? JSONSerialization.data(withJSONObject: truncatedInner, options: [.sortedKeys]),
                   let innerStr = String(data: reencoded, encoding: .utf8) {
                    return innerStr
                }
            }
            return str
        }
        if let dict = node as? [String: Any] {
            var copy: [String: Any] = [:]
            for (k, v) in dict {
                copy[k] = truncateArrays(in: v, maxItems: maxItems)
            }
            return copy
        }
        return node
    }

    private static func capLength(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        return String(text.prefix(maxChars)) + "\n… [tronqué]"
    }

    // MARK: - Network Probes

    private static func probeTCPPort(host: String, port: Int, timeout: TimeInterval) async -> DiagnosticPortProbe {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            return DiagnosticPortProbe(port: port, open: false, elapsedMs: 0)
        }
        let started = Date()
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "org.visiondash.diag.port.\(port)")

        let isOpen: Bool = await withCheckedContinuation { continuation in
            let box = ResumeOnceBox(continuation)

            let timeoutTask = DispatchWorkItem {
                connection.cancel()
                box.resume(returning: false)
            }
            queue.asyncAfter(deadline: .now() + timeout, execute: timeoutTask)

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    timeoutTask.cancel()
                    connection.cancel()
                    box.resume(returning: true)
                case .failed, .cancelled:
                    timeoutTask.cancel()
                    box.resume(returning: false)
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }

        let elapsed = max(0, Int((Date().timeIntervalSince(started) * 1000.0).rounded()))
        return DiagnosticPortProbe(port: port, open: isOpen, elapsedMs: elapsed)
    }

    private static func probeRTSP(host: String, path: String, redact: Bool) async -> DiagnosticRTSPProbe {
        let rtspURL = "rtsp://\(host):554\(path)"
        guard let nwPort = NWEndpoint.Port(rawValue: 554) else {
            return DiagnosticRTSPProbe(path: path, url: rtspURL, optionsStatus: nil, describeStatus: nil, sdpPreview: nil, error: "Port 554 invalide")
        }

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "org.visiondash.diag.rtsp.\(path)")

        let connected = await connectWithTimeout(connection: connection, queue: queue, timeout: 2.0)
        guard connected else {
            connection.cancel()
            return DiagnosticRTSPProbe(
                path: path,
                url: rtspURL,
                optionsStatus: nil,
                describeStatus: nil,
                sdpPreview: nil,
                error: "Connexion TCP 554 impossible ou expirée"
            )
        }
        defer { connection.cancel() }

        let optionsReq = "OPTIONS \(rtspURL) RTSP/1.0\r\nCSeq: 1\r\nUser-Agent: Lavf58.76.100\r\n\r\n"
        let optionsRaw = await sendAndReceive(connection: connection, queue: queue, payload: optionsReq, timeout: 2.0)
        let optionsStatus = optionsRaw.flatMap { firstLine(of: $0) }

        let describeReq = "DESCRIBE \(rtspURL) RTSP/1.0\r\nCSeq: 2\r\nAccept: application/sdp\r\nUser-Agent: Lavf58.76.100\r\n\r\n"
        let describeRaw = await sendAndReceive(connection: connection, queue: queue, payload: describeReq, timeout: 2.5)
        let describeStatus = describeRaw.flatMap { firstLine(of: $0) }

        var sdpBody = ""
        var sdpPreview: String?
        if let describeRaw, let separatorRange = describeRaw.range(of: "\r\n\r\n") {
            let body = String(describeRaw[separatorRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                sdpBody = body
                let capped = capLength(body, maxChars: 2000)
                sdpPreview = redact ? DiagnosticSecretRedactor.redact(capped) : capped
            }
        }

        var setupStatus: String?
        var playStatus: String?
        var rtpBytesReceived: Int?

        if path == "/liveRTSP/av4",
           let describeStatus,
           describeStatus.contains("200") {
            let trackURL = Self.resolveRTSPControlURL(baseURL: rtspURL, host: host, sdpBody: sdpBody)
            let setupReq = "SETUP \(trackURL) RTSP/1.0\r\nCSeq: 3\r\nTransport: RTP/AVP/TCP;unicast;interleaved=0-1\r\nUser-Agent: Lavf58.76.100\r\n\r\n"
            let setupRaw = await sendAndReceive(connection: connection, queue: queue, payload: setupReq, timeout: 2.5)
            setupStatus = setupRaw.flatMap { firstLine(of: $0) }

            if let setupRaw, let sessionID = Self.extractRTSPSessionID(from: setupRaw) {
                let playReq = "PLAY \(rtspURL) RTSP/1.0\r\nCSeq: 4\r\nSession: \(sessionID)\r\nRange: npt=0.000-\r\nUser-Agent: Lavf58.76.100\r\n\r\n"
                let playResult = await sendPlayAndCountRTPBytes(connection: connection, queue: queue, payload: playReq, windowSeconds: 1.5)
                playStatus = playResult.playStatus
                rtpBytesReceived = playResult.rtpBytes

                let teardownReq = "TEARDOWN \(rtspURL) RTSP/1.0\r\nCSeq: 5\r\nSession: \(sessionID)\r\nUser-Agent: Lavf58.76.100\r\n\r\n"
                _ = await sendAndReceive(connection: connection, queue: queue, payload: teardownReq, timeout: 0.8)
            }
        }

        return DiagnosticRTSPProbe(
            path: path,
            url: rtspURL,
            optionsStatus: optionsStatus,
            describeStatus: describeStatus,
            setupStatus: setupStatus,
            playStatus: playStatus,
            rtpBytesReceived: rtpBytesReceived,
            sdpPreview: sdpPreview,
            error: (optionsStatus == nil && describeStatus == nil) ? "Aucune réponse RTSP reçue" : nil
        )
    }

    private static func resolveRTSPControlURL(baseURL: String, host: String, sdpBody: String) -> String {
        var inVideoSection = false
        for rawLine in sdpBody.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("m=video") {
                inVideoSection = true
            } else if line.hasPrefix("m=") && inVideoSection {
                break
            } else if inVideoSection, line.hasPrefix("a=control:") {
                let control = String(line.dropFirst("a=control:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if control.isEmpty || control == "*" {
                    break
                }
                if control.lowercased().hasPrefix("rtsp://") {
                    return control
                }
                if control.hasPrefix("/") {
                    return "rtsp://\(host):554\(control)"
                }
                return "\(baseURL)/\(control)"
            }
        }
        return "\(baseURL)/track0"
    }

    private static func extractRTSPSessionID(from response: String) -> String? {
        for rawLine in response.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.lowercased().hasPrefix("session:") {
                let value = String(line.dropFirst("session:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                let sessionOnly = value.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let sessionOnly, !sessionOnly.isEmpty {
                    return sessionOnly
                }
            }
        }
        return nil
    }

    private static func sendPlayAndCountRTPBytes(
        connection: NWConnection,
        queue: DispatchQueue,
        payload: String,
        windowSeconds: TimeInterval
    ) async -> (playStatus: String?, rtpBytes: Int) {
        let data = Data(payload.utf8)
        let sentOK: Bool = await withCheckedContinuation { continuation in
            let box = ResumeOnceBox(continuation)
            connection.send(content: data, completion: .contentProcessed { error in
                box.resume(returning: error == nil)
            })
        }
        guard sentOK else { return (nil, 0) }

        final class PlayAccumulator: @unchecked Sendable {
            var buffer = Data()
            var finished = false
        }

        let acc = PlayAccumulator()
        let collected: Data = await withCheckedContinuation { continuation in
            let box = ResumeOnceBox<Data>(continuation)

            let finish: () -> Void = {
                guard !acc.finished else { return }
                acc.finished = true
                box.resume(returning: acc.buffer)
            }

            let timeoutItem = DispatchWorkItem {
                finish()
            }
            queue.asyncAfter(deadline: .now() + windowSeconds, execute: timeoutItem)

            func receiveNext() {
                guard !acc.finished else { return }
                connection.receive(minimumIncompleteLength: 1, maximumLength: 32768) { content, _, isComplete, error in
                    guard !acc.finished else { return }
                    if let content, !content.isEmpty {
                        acc.buffer.append(content)
                    }
                    if isComplete || error != nil || acc.buffer.count >= 65536 {
                        timeoutItem.cancel()
                        finish()
                        return
                    }
                    receiveNext()
                }
            }

            receiveNext()
        }

        guard !collected.isEmpty else { return (nil, 0) }
        let separator = Data("\r\n\r\n".utf8)
        if let range = collected.range(of: separator) {
            let headerText = String(decoding: collected[..<range.lowerBound], as: UTF8.self)
            let statusLine = firstLine(of: headerText)
            let rtpBytes = max(0, collected.count - range.upperBound)
            return (statusLine, rtpBytes)
        } else {
            let preview = String(decoding: collected.prefix(256), as: UTF8.self)
            return (firstLine(of: preview), 0)
        }
    }

    private static func connectWithTimeout(connection: NWConnection, queue: DispatchQueue, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            let box = ResumeOnceBox(continuation)
            let timeoutItem = DispatchWorkItem {
                connection.cancel()
                box.resume(returning: false)
            }
            queue.asyncAfter(deadline: .now() + timeout, execute: timeoutItem)

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    timeoutItem.cancel()
                    box.resume(returning: true)
                case .failed, .cancelled:
                    timeoutItem.cancel()
                    box.resume(returning: false)
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    private static func sendAndReceive(
        connection: NWConnection,
        queue: DispatchQueue,
        payload: String,
        timeout: TimeInterval
    ) async -> String? {
        let data = Data(payload.utf8)
        let sentOK: Bool = await withCheckedContinuation { continuation in
            let box = ResumeOnceBox(continuation)
            connection.send(content: data, completion: .contentProcessed { error in
                box.resume(returning: error == nil)
            })
        }
        guard sentOK else { return nil }

        return await withCheckedContinuation { continuation in
            let box = ResumeOnceBox<String?>(continuation)
            let timeoutItem = DispatchWorkItem {
                box.resume(returning: nil)
            }
            queue.asyncAfter(deadline: .now() + timeout, execute: timeoutItem)

            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { content, _, _, _ in
                timeoutItem.cancel()
                if let content, let text = String(data: content, encoding: .utf8) {
                    box.resume(returning: text)
                } else {
                    box.resume(returning: nil)
                }
            }
        }
    }

    private static func firstLine(of text: String) -> String? {
        text.components(separatedBy: .newlines)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
