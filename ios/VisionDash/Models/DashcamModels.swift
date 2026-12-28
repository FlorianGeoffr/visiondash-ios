import Foundation
import CoreGraphics

struct KeyValueItem: Identifiable, Equatable, Hashable {
    let id: UUID
    let key: String
    let value: String

    init(id: UUID = UUID(), key: String, value: String) {
        self.id = id
        self.key = key
        self.value = value
    }
}

enum ConnectionStatus: Equatable {
    case checking
    case online
    case offline
}

enum CameraChannel: String, CaseIterable, Identifiable, Codable {
    case front
    case rear

    var id: String { rawValue }

    var label: String {
        switch self {
        case .front: return "Caméra Avant"
        case .rear: return "Caméra Arrière"
        }
    }

    var shortLabel: String {
        switch self {
        case .front: return "Avant"
        case .rear: return "Arrière"
        }
    }

    var rtspPath: String {
        switch self {
        case .front: return "/liveRTSP/av4"
        case .rear: return "/liveRTSP/av5"
        }
    }
}

enum RecordingCategory: String, CaseIterable, Identifiable, Codable {
    case normal
    case events
    case parking
    case emmc

    var id: String { rawValue }

    var label: String {
        switch self {
        case .normal: return "Enregistrements"
        case .events: return "Événements"
        case .parking: return "Parking"
        case .emmc: return "eMMC interne"
        }
    }
}

enum VideoSortField: String, CaseIterable, Identifiable {
    case date
    case name
    case duration

    var id: String { rawValue }

    var label: String {
        switch self {
        case .date: return "Date"
        case .name: return "Nom"
        case .duration: return "Durée"
        }
    }
}

enum SortDirection: Equatable {
    case ascending
    case descending
}

struct DeviceInfo: Equatable {
    var model: String
    var serialNumber: String
    var uuid: String
    var macAddress: String
    var firmwareVersion: String
    var appFunc: String
    var extraFields: [KeyValueItem]
}

struct StorageVolume: Identifiable, Equatable {
    let id: String
    let title: String
    let totalBytes: Int64
    let freeBytes: Int64

    var usedBytes: Int64 {
        max(0, totalBytes - freeBytes)
    }

    var usedRatio: Double {
        totalBytes > 0 ? min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes))) : 0
    }
}

struct StorageInfo: Equatable {
    var volumes: [StorageVolume]
    var sdBrand: String?
    var wearDegree: String?
    var remainingLifetime: String?
    var rawFields: [KeyValueItem]
    var warningMessage: String?
}

struct VideoRecord: Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let startTimestamp: TimeInterval?
    let endTimestamp: TimeInterval?
    let rawStart: String
    let channel: CameraChannel
    let category: RecordingCategory
    let fileSizeBytes: Int64?

    init(
        id: String,
        name: String,
        startTimestamp: TimeInterval?,
        endTimestamp: TimeInterval?,
        rawStart: String,
        channel: CameraChannel,
        category: RecordingCategory,
        fileSizeBytes: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.startTimestamp = startTimestamp
        self.endTimestamp = endTimestamp
        self.rawStart = rawStart
        self.channel = channel
        self.category = category
        self.fileSizeBytes = fileSizeBytes
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "dd/MM/yyyy HH:mm:ss"
        return formatter
    }()

    var formattedFileSize: String? {
        fileSizeBytes.map { ByteFormatter.formatBytes($0) }
    }

    var filenameOnly: String {
        let trimmed = name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let last = trimmed.split(separator: "/").last, !last.isEmpty {
            return String(last)
        }
        return name
    }

    var durationSeconds: Int? {
        guard let start = startTimestamp, let end = endTimestamp, end >= start else {
            return nil
        }
        return Int((end - start).rounded())
    }

    var formattedDate: String {
        if let start = startTimestamp, start > 0 {
            return Self.dateFormatter.string(from: Date(timeIntervalSince1970: start))
        }
        return rawStart.isEmpty ? "—" : rawStart
    }

    var formattedDuration: String {
        guard let duration = durationSeconds else {
            return "—"
        }
        return ByteFormatter.formatDuration(duration)
    }

    func directURL(ip: String) -> URL? {
        let cleanIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanIP.isEmpty else { return nil }
        let trimmedPath = name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedPath.isEmpty else { return nil }

        var components = URLComponents()
        components.scheme = "http"
        let hostParts = cleanIP.split(separator: ":", maxSplits: 1).map(String.init)
        components.host = hostParts[0]
        if hostParts.count == 2, let port = Int(hostParts[1]) {
            components.port = port
        }
        components.path = "/\(trimmedPath)"
        return components.url
    }
}

enum DownloadState: Equatable {
    case queued
    case downloading(progress: Double, bytesWritten: Int64, totalBytes: Int64, speedBytesPerSec: Double)
    case completed(URL)
    case failed(String)
    case cancelled
}

struct DownloadTaskItem: Identifiable, Equatable {
    let id: String
    let remoteName: String
    let filenameOnly: String
    var state: DownloadState
}

struct LocalRecordingFile: Identifiable, Equatable {
    let id: String
    let url: URL
    let filename: String
    let fileSize: Int64
    let modifiedDate: Date
}

struct RawCommandResponse: Identifiable, Equatable {
    let id: UUID
    let command: String
    let params: [String: String]
    let statusCode: Int
    let elapsedMs: Int
    let prettyBody: String
    let timestamp: Date

    init(
        id: UUID = UUID(),
        command: String,
        params: [String: String],
        statusCode: Int,
        elapsedMs: Int,
        prettyBody: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.command = command
        self.params = params
        self.statusCode = statusCode
        self.elapsedMs = elapsedMs
        self.prettyBody = prettyBody
        self.timestamp = timestamp
    }
}

struct SnapshotResult: Identifiable, Equatable {
    let id: UUID
    let imageData: Data?
    let remotePath: String?
    let rawJSON: String
    let timestamp: Date

    init(
        id: UUID = UUID(),
        imageData: Data?,
        remotePath: String?,
        rawJSON: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.imageData = imageData
        self.remotePath = remotePath
        self.rawJSON = rawJSON
        self.timestamp = timestamp
    }
}

enum ByteFormatter {
    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        return f
    }()

    static func formatBytes(_ bytes: Int64) -> String {
        formatter.string(fromByteCount: max(0, bytes))
    }

    static func formatDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}

// MARK: - v2 Player, Timeline, GPS & Settings Models

enum PlayerMode: Equatable {
    case live
    case playback(record: VideoRecord, seekOffset: TimeInterval)
}

enum TimelineZoom: Double, CaseIterable, Identifiable {
    case minutes15 = 900
    case hour1 = 3600
    case hours4 = 14400

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .minutes15: return "15 min"
        case .hour1: return "1 h"
        case .hours4: return "4 h"
        }
    }

    var pixelsPerSecond: CGFloat {
        switch self {
        case .minutes15: return 0.35
        case .hour1: return 0.12
        case .hours4: return 0.04
        }
    }
}

struct TimelineSegment: Identifiable, Equatable {
    let id: String
    let record: VideoRecord
    let startDate: Date
    let endDate: Date
    let category: RecordingCategory
}

struct GPSCoordinatePoint: Identifiable, Equatable {
    let id: UUID
    let latitude: Double
    let longitude: Double
    let speedKmh: Double?
    let timestamp: Date?

    init(
        id: UUID = UUID(),
        latitude: Double,
        longitude: Double,
        speedKmh: Double? = nil,
        timestamp: Date? = nil
    ) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.speedKmh = speedKmh
        self.timestamp = timestamp
    }
}

struct GPSStatusInfo: Equatable {
    var isFixed: Bool
    var satelliteCount: Int?
    var latitude: Double?
    var longitude: Double?
    var speedKmh: Double?
    var rawFields: [KeyValueItem]
}

struct CameraLiveState: Equatable {
    var isRecording: Bool
    var micEnabled: Bool?
    var resolution: String?
    var bitRate: String?
    var radarState: String?
    var rearCamConnected: Bool?
    var sdHealthFields: [KeyValueItem]
}

struct GeneralSettingItem: Identifiable, Equatable {
    let id: String
    let key: String
    var value: String
    let displayName: String
    let isBoolean: Bool
}
