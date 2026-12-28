import Foundation

enum DDPAIError: LocalizedError, Equatable {
    case invalidURL
    case httpError(Int)
    case networkError(String)
    case invalidJSON(String)
    case noStorageInfo

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "URL invalide pour la dashcam."
        case .httpError(let code):
            return "Erreur HTTP \(code) renvoyée par la dashcam."
        case .networkError(let message):
            return "Erreur réseau : \(message)"
        case .invalidJSON(let message):
            return "Réponse JSON invalide : \(message)"
        case .noStorageInfo:
            return "Impossible de récupérer les informations de stockage."
        }
    }
}

struct DDPAIResponseParser {
    // MARK: - Helpers

    private static func parseJSONObject(from data: Data) throws -> Any {
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw DDPAIError.invalidJSON(error.localizedDescription)
        }
    }

    private static func parseJSONStringIfNeeded(_ value: Any) -> Any? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else { return nil }
        guard let innerData = trimmed.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: innerData, options: [.fragmentsAllowed])
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let value = value else { return nil }
        if value is NSNull { return nil }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let num = value as? NSNumber {
            return num.stringValue
        }
        return nil
    }

    private static func int64Value(_ value: Any?) -> Int64? {
        guard let value = value else { return nil }
        if let i = value as? Int64 { return i }
        if let i = value as? Int { return Int64(i) }
        if let d = value as? Double { return Int64(d) }
        if let n = value as? NSNumber { return n.int64Value }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = Int64(trimmed) { return i }
            if let d = Double(trimmed) { return Int64(d) }
        }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        guard let value = value else { return nil }
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let i = value as? Int64 { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(trimmed)
        }
        return nil
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        guard let value = value else { return nil }
        if value is NSNull { return nil }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue
            }
            return num.intValue != 0
        }
        if let str = value as? String {
            switch str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes", "on", "a", "fix", "fixed", "valid", "ok", "enable", "enabled", "recording", "connected":
                return true
            case "0", "false", "no", "off", "v", "unfix", "nofix", "none", "invalid", "disable", "disabled", "idle", "stopped", "disconnected":
                return false
            default:
                if let intVal = Int(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    return intVal != 0
                }
                return nil
            }
        }
        return nil
    }

    private static func lookupValue(in dict: [String: Any], keys: [String]) -> Any? {
        for key in keys {
            if let direct = dict[key] {
                return direct
            }
        }
        let lowercased = Dictionary(
            dict.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        for key in keys {
            if let matched = lowercased[key.lowercased()] {
                return matched
            }
        }
        return nil
    }

    private static func lookupString(in dict: [String: Any], keys: [String]) -> String? {
        stringValue(lookupValue(in: dict, keys: keys))
    }

    private static func lookupInt64(in dict: [String: Any], keys: [String]) -> Int64? {
        int64Value(lookupValue(in: dict, keys: keys))
    }

    private static func formatAnyValue(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let str = value as? String { return str }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            return num.stringValue
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(describing: value)
    }

    // MARK: - Public Parsers

    static func unwrapDictionary(from data: Data) throws -> [String: Any] {
        let obj = try parseJSONObject(from: data)
        guard let topDict = obj as? [String: Any] else {
            throw DDPAIError.invalidJSON("Objet JSON attendu à la racine.")
        }

        if let innerDict = topDict["data"] as? [String: Any] {
            return innerDict
        }
        if let dataField = topDict["data"],
           let parsedInner = parseJSONStringIfNeeded(dataField) as? [String: Any] {
            return parsedInner
        }
        return topDict
    }

    static func parseDeviceInfo(baseInfoData: Data, devTypeData: Data?) throws -> DeviceInfo {
        let topBase = (try? parseJSONObject(from: baseInfoData)) as? [String: Any] ?? [:]
        let baseDict = try unwrapDictionary(from: baseInfoData)

        var merged = topBase
        for (k, v) in baseDict where k != "data" {
            merged[k] = v
        }
        if let devTypeData = devTypeData,
           let devDict = try? unwrapDictionary(from: devTypeData) {
            for (k, v) in devDict where merged[k] == nil {
                merged[k] = v
            }
            if let topDev = (try? parseJSONObject(from: devTypeData)) as? [String: Any] {
                for (k, v) in topDev where k != "data" && merged[k] == nil {
                    merged[k] = v
                }
            }
        }

        let modelKeys = ["model", "devtype", "dev_type", "product", "camera_model", "devname"]
        let snKeys = ["sn", "serial", "serialnumber", "chipsn", "devsn"]
        let uuidKeys = ["uuid", "uid", "devuuid"]
        let macKeys = ["macaddr", "mac", "wifi_mac", "wifimac"]
        let fwKeys = ["version", "firmware", "fwver", "swversion", "softversion", "appversion"]
        let funcKeys = ["appfunc", "app_func", "func"]

        let knownLowerKeys = Set(
            (modelKeys + snKeys + uuidKeys + macKeys + fwKeys + funcKeys + ["data", "errcode", "errmsg"])
                .map { $0.lowercased() }
        )

        let extraFields: [KeyValueItem] = merged
            .filter { !knownLowerKeys.contains($0.key.lowercased()) }
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { KeyValueItem(key: $0.key, value: formatAnyValue($0.value)) }

        return DeviceInfo(
            model: lookupString(in: merged, keys: modelKeys) ?? "DDPAI",
            serialNumber: lookupString(in: merged, keys: snKeys) ?? "—",
            uuid: lookupString(in: merged, keys: uuidKeys) ?? "—",
            macAddress: lookupString(in: merged, keys: macKeys) ?? "—",
            firmwareVersion: lookupString(in: merged, keys: fwKeys) ?? "—",
            appFunc: lookupString(in: merged, keys: funcKeys) ?? "—",
            extraFields: extraFields
        )
    }

    static func parseStorageFromJSON(_ data: Data, treatAsKB: Bool) -> StorageInfo? {
        guard let dict = try? unwrapDictionary(from: data) else {
            return nil
        }

        let multiplier: Int64 = treatAsKB ? 1024 : 1
        func scaledBytes(_ raw: Int64) -> Int64 {
            let (result, overflow) = raw.multipliedReportingOverflow(by: multiplier)
            return overflow ? Int64.max : max(0, result)
        }

        var volumes: [StorageVolume] = []
        var warningMessage: String?

        let sdCapacity = lookupInt64(in: dict, keys: ["sdcapacity"])
        let sdSpare = lookupInt64(in: dict, keys: ["sdspare"])

        if let sdCapacity = sdCapacity {
            if sdCapacity <= 0 {
                warningMessage = "Carte SD absente ou capacité nulle."
            } else {
                volumes.append(
                    StorageVolume(
                        id: "sd",
                        title: "Carte SD",
                        totalBytes: scaledBytes(sdCapacity),
                        freeBytes: scaledBytes(sdSpare ?? 0)
                    )
                )
            }
        } else if let cap = lookupInt64(in: dict, keys: ["capacity"]), cap > 0 {
            let spare = lookupInt64(in: dict, keys: ["surplus", "spare", "free"]) ?? 0
            volumes.append(
                StorageVolume(
                    id: "sd",
                    title: "Carte SD",
                    totalBytes: scaledBytes(cap),
                    freeBytes: scaledBytes(spare)
                )
            )
        } else if let total = lookupInt64(in: dict, keys: ["total"]), total > 0 {
            let free = lookupInt64(in: dict, keys: ["free", "surplus", "spare"]) ?? 0
            volumes.append(
                StorageVolume(
                    id: "sd",
                    title: "Carte SD",
                    totalBytes: scaledBytes(total),
                    freeBytes: scaledBytes(free)
                )
            )
        }

        if let extCap = lookupInt64(in: dict, keys: ["ext_sdcapacity"]), extCap > 0 {
            let extSpare = lookupInt64(in: dict, keys: ["ext_sdspare"]) ?? 0
            volumes.append(
                StorageVolume(
                    id: "ext_sd",
                    title: "Carte SD externe",
                    totalBytes: scaledBytes(extCap),
                    freeBytes: scaledBytes(extSpare)
                )
            )
        }

        if let emmcCap = lookupInt64(in: dict, keys: ["ext_emmccapacity", "emmccapacity"]), emmcCap > 0 {
            let emmcSpare = lookupInt64(in: dict, keys: ["ext_emmcspare", "emmcspare"]) ?? 0
            volumes.append(
                StorageVolume(
                    id: "emmc",
                    title: "Stockage interne (eMMC)",
                    totalBytes: scaledBytes(emmcCap),
                    freeBytes: scaledBytes(emmcSpare)
                )
            )
        }

        let sdBrand = lookupString(in: dict, keys: ["sdbrand"])
        let wearDegree = lookupString(in: dict, keys: ["degreeofwear"])
        let remainingLifetime = lookupString(in: dict, keys: ["remainlifetimedegree"])

        if let sdCapacity = sdCapacity,
           sdCapacity <= 0,
           volumes.contains(where: { $0.id == "emmc" && $0.totalBytes > 0 }) {
            warningMessage = "Stockage actif sur eMMC interne (aucune carte microSD insérée)."
        }

        let storageKeys = Set([
            "sdcapacity", "sdspare", "ext_sdcapacity", "ext_sdspare",
            "ext_emmccapacity", "ext_emmcspare", "emmccapacity", "emmcspare",
            "capacity", "surplus", "total", "free", "spare",
            "sdbrand", "totalweartime", "degreeofwear", "remainlifetimedegree",
            "sdstatus", "sdstate", "mmcstatus"
        ])

        let rawFields: [KeyValueItem] = dict
            .filter { storageKeys.contains($0.key.lowercased()) }
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { KeyValueItem(key: $0.key, value: formatAnyValue($0.value)) }

        if volumes.isEmpty && warningMessage == nil && sdBrand == nil && wearDegree == nil && remainingLifetime == nil && rawFields.isEmpty {
            return nil
        }

        return StorageInfo(
            volumes: volumes,
            sdBrand: sdBrand,
            wearDegree: wearDegree,
            remainingLifetime: remainingLifetime,
            rawFields: rawFields,
            warningMessage: warningMessage
        )
    }

    static func parseStorageFromConfigCGI(_ text: String) -> StorageInfo? {
        var kv: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let eqIndex = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eqIndex]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: eqIndex)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                kv[key] = value
            }
        }

        guard !kv.isEmpty else { return nil }

        func findSuffix(_ suffixes: [String]) -> String? {
            for (k, v) in kv {
                let lower = k.lowercased()
                if suffixes.contains(where: { lower.hasSuffix(".\($0)") || lower == $0 }) {
                    return v
                }
            }
            return nil
        }

        let totalVal = findSuffix(["total", "capacity"]).flatMap { Int64($0) }
        let freeVal = findSuffix(["free", "spare", "surplus"]).flatMap { Int64($0) }

        var volumes: [StorageVolume] = []
        var warningMessage: String?

        if let total = totalVal {
            if total <= 0 {
                warningMessage = "Carte SD absente ou capacité nulle."
            } else {
                volumes.append(
                    StorageVolume(
                        id: "sd0",
                        title: "Carte SD (SD0)",
                        totalBytes: total,
                        freeBytes: max(0, freeVal ?? 0)
                    )
                )
            }
        }

        let brand = findSuffix(["brand", "sdbrand"])
        let rawFields = kv
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { KeyValueItem(key: $0.key, value: $0.value) }

        if volumes.isEmpty && warningMessage == nil && brand == nil && rawFields.isEmpty {
            return nil
        }
        if volumes.isEmpty && warningMessage == nil {
            return nil
        }

        return StorageInfo(
            volumes: volumes,
            sdBrand: brand,
            wearDegree: nil,
            remainingLifetime: nil,
            rawFields: rawFields,
            warningMessage: warningMessage
        )
    }

    static func parseVideoList(
        _ data: Data,
        channel: CameraChannel,
        category: RecordingCategory
    ) -> [VideoRecord] {
        guard let root = try? parseJSONObject(from: data) else {
            return []
        }

        func extractArray(from node: Any?) -> [[String: Any]] {
            guard let node = node else { return [] }
            if let arr = node as? [[String: Any]] {
                return arr
            }
            if let parsed = parseJSONStringIfNeeded(node) {
                return extractArray(from: parsed)
            }
            if let dict = node as? [String: Any] {
                for key in ["event", "events", "file", "list", "files", "videos", "data"] {
                    if let sub = lookupValue(in: dict, keys: [key]) {
                        let extracted = extractArray(from: sub)
                        if !extracted.isEmpty {
                            return extracted
                        }
                    }
                }
            }
            return []
        }

        let items: [[String: Any]]
        if let unwrapped = try? unwrapDictionary(from: data) {
            let fromUnwrapped = extractArray(from: unwrapped)
            items = fromUnwrapped.isEmpty ? extractArray(from: root) : fromUnwrapped
        } else {
            items = extractArray(from: root)
        }

        return items.compactMap { item in
            guard let name = lookupString(
                in: item,
                keys: ["name", "bvideoname", "videoname", "filename", "svideoname", "path", "file"]
            ) else {
                return nil
            }

            let rawStartValue = lookupValue(in: item, keys: ["starttime", "bstarttime", "start_time", "start", "time"])
            let rawStart = stringValue(rawStartValue) ?? ""

            func normalizeTimestamp(_ value: Any?) -> TimeInterval? {
                guard let ts = doubleValue(value), ts > 0 else { return nil }
                // Convert millisecond timestamps (e.g., 1.7e12) to seconds
                if ts > 1_000_000_000_000 && ts < 10_000_000_000_000 {
                    return ts / 1000.0
                }
                return ts
            }

            let startTS = normalizeTimestamp(rawStartValue)
            let endRaw = lookupValue(in: item, keys: ["endtime", "bendtime", "end_time", "end"])
            var endTS = normalizeTimestamp(endRaw)

            if endTS == nil, let start = startTS,
               let duration = doubleValue(lookupValue(in: item, keys: ["duration", "time_len", "length"])),
               duration >= 0 {
                endTS = start + duration
            }

            let fileSizeBytes = lookupInt64(in: item, keys: ["size", "bvideosize", "filesize"])

            let uniqueId = "\(channel.rawValue)-\(category.rawValue)-\(name)-\(rawStart)"
            return VideoRecord(
                id: uniqueId,
                name: name,
                startTimestamp: startTS,
                endTimestamp: endTS,
                rawStart: rawStart,
                channel: channel,
                category: category,
                fileSizeBytes: fileSizeBytes
            )
        }
    }

    static func extractSnapshotPath(from data: Data) -> String? {
        guard let root = try? parseJSONObject(from: data) as? [String: Any] else {
            return nil
        }
        let pathKeys = ["path", "file", "pic", "img", "url", "filename"]
        if let direct = lookupString(in: root, keys: pathKeys) {
            return direct
        }
        if let unwrapped = try? unwrapDictionary(from: data),
           let nested = lookupString(in: unwrapped, keys: pathKeys) {
            return nested
        }
        return nil
    }

    // MARK: - v2 Parsers

    static func parseKeyValueFields(from data: Data) -> [KeyValueItem] {
        var dict: [String: Any] = [:]
        if let unwrapped = try? unwrapDictionary(from: data), !unwrapped.isEmpty {
            dict = unwrapped
        } else if let top = (try? parseJSONObject(from: data)) as? [String: Any] {
            dict = top
        }

        return dict
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { KeyValueItem(key: $0.key, value: formatAnyValue($0.value)) }
    }

    static func parseGPSStatus(from data: Data) -> GPSStatusInfo {
        let dict = (try? unwrapDictionary(from: data)) ?? [:]
        let rawFields = parseKeyValueFields(from: data)

        let fixRaw = lookupValue(in: dict, keys: [
            "fix", "isfix", "gpsfix", "is_fixed", "gpsstatus", "gps_status", "gpsstate", "gps_state", "state", "status", "valid", "location"
        ])
        var isFixed = boolValue(fixRaw) ?? false
        if let str = stringValue(fixRaw)?.lowercased(),
           ["2d", "3d", "2", "3", "locate", "located"].contains(str) {
            isFixed = true
        }

        let satCount = lookupInt64(in: dict, keys: [
            "satellites", "sat_num", "satnum", "satcount", "sat_count", "sats", "starnum", "star_num", "gpsnum", "usedsat", "view_sat"
        ]).map { Int($0) }

        let rawLat = doubleValue(lookupValue(in: dict, keys: ["lat", "latitude", "gpslat", "gps_lat"]))
        let rawLon = doubleValue(lookupValue(in: dict, keys: ["lon", "lng", "long", "longitude", "gpslon", "gps_lon", "gpslng"]))
        let speed = doubleValue(lookupValue(in: dict, keys: ["speed", "speedkmh", "speed_kmh", "vel", "velocity"]))

        var lat = rawLat
        var lon = rawLon
        if let la = lat, let lo = lon {
            if abs(la) < 0.0001 && abs(lo) < 0.0001 && !isFixed {
                lat = nil
                lon = nil
            } else if fixRaw == nil && (abs(la) > 0.0001 || abs(lo) > 0.0001) {
                isFixed = true
            }
        }

        return GPSStatusInfo(
            isFixed: isFixed,
            satelliteCount: satCount,
            latitude: lat,
            longitude: lon,
            speedKmh: speed,
            rawFields: rawFields
        )
    }

    private static let settingDisplayNames: [String: String] = [
        "speaker": "Volume haut-parleur",
        "spkvol": "Volume haut-parleur",
        "volume": "Volume haut-parleur",
        "mic": "Microphone",
        "audio": "Enregistrement audio",
        "recordaudio": "Enregistrement audio",
        "voice": "Microphone",
        "osd": "Filigrane date/heure",
        "watermask": "Filigrane",
        "watermark": "Filigrane",
        "timewatermark": "Filigrane date/heure",
        "speedwatermark": "Filigrane vitesse",
        "speedunit": "Unité de vitesse",
        "gsensor": "Sensibilité G-Sensor",
        "collision": "Sensibilité collision",
        "collision_sensitivity": "Sensibilité collision",
        "parking": "Mode Parking",
        "parkingmode": "Mode Parking",
        "parkmode": "Mode Parking",
        "timelapse": "Time-lapse",
        "resolution": "Résolution vidéo",
        "videoresolution": "Résolution vidéo",
        "video_res": "Résolution vidéo",
        "bitrate": "Débit vidéo",
        "videobitrate": "Débit vidéo",
        "encode": "Codec vidéo",
        "codec": "Codec vidéo",
        "h265": "Encodage H.265",
        "freq": "Fréquence anti-scintillement",
        "flicker": "Fréquence anti-scintillement",
        "lightfreq": "Fréquence lumineuse",
        "adas": "Assistance ADAS",
        "ldws": "Alerte franchissement (LDWS)",
        "fcws": "Alerte collision (FCWS)",
        "mirror": "Miroir caméra arrière",
        "flip": "Retournement image",
        "rearmirror": "Miroir caméra arrière",
        "wifiband": "Bande Wi-Fi",
        "wifi5g": "Wi-Fi 5 GHz",
        "bootvoice": "Son de démarrage",
        "promptvoice": "Annonces vocales",
        "rec_split": "Durée des segments",
        "loop": "Enregistrement en boucle",
        "loopduration": "Durée des segments",
        "hdr": "HDR",
        "wdr": "WDR",
        "nightvision": "Vision nocturne",
        "radar": "Radar"
    ]

    private static let booleanSettingKeyHints: [String] = [
        "enable", "switch", "mic", "audio", "osd", "watermark", "watermask",
        "adas", "ldws", "fcws", "parking", "parkmode", "mirror", "flip",
        "hdr", "wdr", "h265", "radar", "bootvoice", "promptvoice", "timelapse",
        "wifi5g", "record", "nightvision", "loop"
    ]

    static func parseGeneralSettings(from data: Data) -> [GeneralSettingItem] {
        guard let dict = try? unwrapDictionary(from: data) else {
            return []
        }

        let excludedKeys = Set(["errcode", "errmsg", "ret", "cmd"])

        return dict.keys
            .filter { !excludedKeys.contains($0.lowercased()) }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .compactMap { key -> GeneralSettingItem? in
                guard let rawVal = dict[key] else { return nil }
                let valueStr = formatAnyValue(rawVal)
                let lowerKey = key.lowercased()
                let lowerVal = valueStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

                let isJSONBool: Bool
                if let num = rawVal as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                    isJSONBool = true
                } else {
                    isJSONBool = false
                }

                let isBoolString = ["true", "false", "on", "off", "enable", "disable", "enabled", "disabled"].contains(lowerVal)
                let isZeroOneHint = ["0", "1"].contains(lowerVal) && booleanSettingKeyHints.contains(where: { lowerKey.contains($0) })
                let isBoolean = isJSONBool || isBoolString || isZeroOneHint

                let displayName: String
                if let mapped = settingDisplayNames[lowerKey] {
                    displayName = mapped
                } else {
                    let words = key
                        .replacingOccurrences(of: "_", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    displayName = words.isEmpty ? key : words.prefix(1).uppercased() + words.dropFirst()
                }

                return GeneralSettingItem(
                    id: key,
                    key: key,
                    value: valueStr,
                    displayName: displayName,
                    isBoolean: isBoolean
                )
            }
    }

    static func parseGPSTrackContent(_ text: String) -> [GPSCoordinatePoint] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // 1. Try parsing whole payload as a single JSON array or wrapper object
        if (trimmed.hasPrefix("[") || trimmed.hasPrefix("{")),
           let data = trimmed.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            let objects = extractJSONObjects(from: root)
            if !objects.isEmpty {
                let points = objects.compactMap { parseGPSPoint(from: $0) }
                if !points.isEmpty {
                    return points
                }
            }
        }

        // 2. Parse line by line (supports NMEA $GPRMC/$GNRMC/$GPGGA/$GNGGA and NDJSON)
        var points: [GPSCoordinatePoint] = []
        for rawLine in trimmed.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("$") {
                if let point = parseNMEALine(line) {
                    points.append(point)
                }
            } else if line.hasPrefix("{"),
                      let lineData = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData, options: [.fragmentsAllowed]) as? [String: Any],
                      let point = parseGPSPoint(from: obj) {
                points.append(point)
            }
        }

        return points
    }

    private static func extractJSONObjects(from root: Any) -> [[String: Any]] {
        if let arr = root as? [[String: Any]] {
            return arr
        }
        if let dict = root as? [String: Any] {
            for key in ["points", "track", "gps", "list", "data", "file", "items"] {
                if let arr = dict[key] as? [[String: Any]] {
                    return arr
                }
                if let subDict = dict[key] as? [String: Any] {
                    let nested = extractJSONObjects(from: subDict)
                    if !nested.isEmpty {
                        return nested
                    }
                }
            }
            if dict["lat"] != nil || dict["latitude"] != nil {
                return [dict]
            }
        }
        return []
    }

    private static func parseGPSPoint(from dict: [String: Any]) -> GPSCoordinatePoint? {
        guard let lat = doubleValue(lookupValue(in: dict, keys: ["lat", "latitude", "gpslat", "gps_lat"])),
              let lon = doubleValue(lookupValue(in: dict, keys: ["lon", "lng", "long", "longitude", "gpslon", "gps_lon", "gpslng"])),
              (-90.0...90.0).contains(lat),
              (-180.0...180.0).contains(lon),
              abs(lat) > 0.00001 || abs(lon) > 0.00001 else {
            return nil
        }

        let speed = doubleValue(lookupValue(in: dict, keys: ["speed", "speedkmh", "speed_kmh", "vel", "velocity"]))
        var timestamp: Date?
        if let tsRaw = doubleValue(lookupValue(in: dict, keys: ["timestamp", "time", "ts", "utc", "date"])), tsRaw > 0 {
            let normalized = (tsRaw > 1_000_000_000_000 && tsRaw < 10_000_000_000_000) ? tsRaw / 1000.0 : tsRaw
            timestamp = Date(timeIntervalSince1970: normalized)
        }

        return GPSCoordinatePoint(
            latitude: lat,
            longitude: lon,
            speedKmh: speed,
            timestamp: timestamp
        )
    }

    private static func parseNMEALine(_ line: String) -> GPSCoordinatePoint? {
        let sentence = line.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? line
        let fields = sentence.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard !fields.isEmpty else { return nil }

        let header = fields[0].uppercased()
        if header == "$GPRMC" || header == "$GNRMC" {
            guard fields.count >= 7 else { return nil }
            guard fields[2].uppercased() == "A" else { return nil }
            guard let lat = parseNMEACoordinate(fields[3], hemisphere: fields[4]),
                  let lon = parseNMEACoordinate(fields[5], hemisphere: fields[6]) else {
                return nil
            }
            let speedKmh: Double?
            if fields.count > 7, let knots = Double(fields[7]) {
                speedKmh = knots * 1.852
            } else {
                speedKmh = nil
            }
            let dateStr = fields.count > 9 ? fields[9] : nil
            let timestamp = parseNMEATimestamp(timeStr: fields[1], dateStr: dateStr)
            return GPSCoordinatePoint(
                latitude: lat,
                longitude: lon,
                speedKmh: speedKmh,
                timestamp: timestamp
            )
        }

        if header == "$GPGGA" || header == "$GNGGA" {
            guard fields.count >= 7 else { return nil }
            let fixQuality = Int(fields[6]) ?? 0
            guard fixQuality > 0 else { return nil }
            guard let lat = parseNMEACoordinate(fields[2], hemisphere: fields[3]),
                  let lon = parseNMEACoordinate(fields[4], hemisphere: fields[5]) else {
                return nil
            }
            return GPSCoordinatePoint(
                latitude: lat,
                longitude: lon,
                speedKmh: nil,
                timestamp: parseNMEATimestamp(timeStr: fields[1], dateStr: nil)
            )
        }

        return nil
    }

    private static func parseNMEACoordinate(_ raw: String, hemisphere: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let dotIndex = trimmed.firstIndex(of: ".") else { return nil }

        let integerLength = trimmed.distance(from: trimmed.startIndex, to: dotIndex)
        guard integerLength >= 3 else { return nil }

        let degEndIndex = trimmed.index(dotIndex, offsetBy: -2)
        let degStr = String(trimmed[..<degEndIndex])
        let minStr = String(trimmed[degEndIndex...])

        guard let degrees = Double(degStr), let minutes = Double(minStr) else {
            return nil
        }

        var decimal = degrees + (minutes / 60.0)
        let hemi = hemisphere.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if hemi == "S" || hemi == "W" {
            decimal = -decimal
        } else if hemi != "N" && hemi != "E" {
            return nil
        }

        if (hemi == "N" || hemi == "S"), !(-90.0...90.0).contains(decimal) { return nil }
        if (hemi == "E" || hemi == "W"), !(-180.0...180.0).contains(decimal) { return nil }
        return decimal
    }

    private static func parseNMEATimestamp(timeStr: String, dateStr: String?) -> Date? {
        let cleanTime = timeStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanTime.count >= 6 else { return nil }
        let hhStr = String(cleanTime.prefix(2))
        let mmStr = String(cleanTime.dropFirst(2).prefix(2))
        let ssStr = String(cleanTime.dropFirst(4).prefix(2))
        guard let hh = Int(hhStr), let mm = Int(mmStr), let ss = Int(ssStr) else { return nil }

        var comps = DateComponents()
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        comps.hour = hh
        comps.minute = mm
        comps.second = ss

        if let cleanDate = dateStr?.trimmingCharacters(in: .whitespacesAndNewlines), cleanDate.count == 6,
           let dd = Int(cleanDate.prefix(2)),
           let mo = Int(cleanDate.dropFirst(2).prefix(2)),
           let yy = Int(cleanDate.dropFirst(4).prefix(2)) {
            comps.day = dd
            comps.month = mo
            comps.year = 2000 + yy
        } else {
            let today = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: Date())
            comps.year = today.year
            comps.month = today.month
            comps.day = today.day
        }

        return Calendar(identifier: .gregorian).date(from: comps)
    }

    private static func parseLedStateTokens(from data: Data?) -> [String: Int] {
        guard let data,
              let dict = try? unwrapDictionary(from: data),
              let info = lookupString(in: dict, keys: ["info", "state", "ledstate"]) else {
            return [:]
        }
        guard let regex = try? NSRegularExpression(pattern: #"([A-Za-z0-9_]+)\s*:\s*(-?\d+)"#) else {
            return [:]
        }
        let range = NSRange(info.startIndex..<info.endIndex, in: info)
        var tokens: [String: Int] = [:]
        for match in regex.matches(in: info, options: [], range: range) {
            guard match.numberOfRanges >= 3,
                  let keyRange = Range(match.range(at: 1), in: info),
                  let valRange = Range(match.range(at: 2), in: info),
                  let intVal = Int(info[valRange]) else {
                continue
            }
            tokens[info[keyRange].lowercased()] = intVal
        }
        return tokens
    }

    static func parseCameraLiveState(
        moduleData: Data?,
        rearData: Data?,
        avCapData: Data?,
        storageData: Data?,
        ledStateData: Data? = nil,
        radarData: Data? = nil
    ) -> CameraLiveState {
        let moduleDict = moduleData.flatMap { try? unwrapDictionary(from: $0) } ?? [:]
        let rearDict = rearData.flatMap { try? unwrapDictionary(from: $0) } ?? [:]
        let avCapDict = avCapData.flatMap { try? unwrapDictionary(from: $0) } ?? [:]
        let radarDict = radarData.flatMap { try? unwrapDictionary(from: $0) } ?? [:]
        let ledTokens = parseLedStateTokens(from: ledStateData)

        let ledRecording: Bool?
        if ledTokens["normal"] != nil || ledTokens["parking"] != nil {
            ledRecording = (ledTokens["normal"] == 1) || (ledTokens["parking"] == 1)
        } else {
            ledRecording = nil
        }

        let moduleRecording = boolValue(
            lookupValue(in: moduleDict, keys: ["record", "recstate", "rec_state", "recording", "isrecording", "state"])
        )
        let isRecording = ledRecording ?? moduleRecording ?? false

        let ledMicEnabled = ledTokens["mute"].map { $0 == 0 }
        let micEnabled = ledMicEnabled
            ?? boolValue(lookupValue(in: moduleDict, keys: ["mic", "audio", "micstate", "mic_state", "recordaudio", "voice"]))
            ?? boolValue(lookupValue(in: avCapDict, keys: ["mic", "audio", "recordaudio"]))

        let baseResolution = lookupString(in: avCapDict, keys: ["resolution", "videoresolution", "video_res", "res", "bs_pixel"])
            ?? {
                if let w = lookupString(in: avCapDict, keys: ["width"]),
                   let h = lookupString(in: avCapDict, keys: ["height"]) {
                    return "\(w)x\(h)"
                }
                return nil
            }()

        let frameRate = lookupString(in: avCapDict, keys: ["bs_frmrate", "frmrate", "fps", "framerate"])
        let resolution: String?
        if let baseResolution, let frameRate, !baseResolution.lowercased().contains("fps") {
            resolution = "\(baseResolution) @\(frameRate)fps"
        } else {
            resolution = baseResolution
        }

        let rawBitRate = lookupString(in: avCapDict, keys: ["bitrate", "bit_rate", "videobitrate", "bs_bitrat", "bps", "kbps"])
        let bitRate: String?
        if let rawBitRate {
            let lower = rawBitRate.lowercased()
            if lower.contains("bps") || lower.contains("kb") || lower.contains("mb") {
                bitRate = rawBitRate
            } else if Int64(rawBitRate) != nil {
                bitRate = "\(rawBitRate) kbps"
            } else {
                bitRate = rawBitRate
            }
        } else {
            bitRate = nil
        }

        let radarState: String?
        if let radarNumeric = lookupInt64(in: radarDict, keys: ["radar_state", "radarstate", "state"])
            ?? lookupInt64(in: moduleDict, keys: ["radar_state", "radarstate", "radar"]) {
            switch radarNumeric {
            case 0:
                radarState = "Non connecté"
            case 1:
                radarState = "Actif"
            default:
                radarState = "\(radarNumeric)"
            }
        } else {
            radarState = lookupString(in: radarDict, keys: ["radar_state", "radarstate", "radar"])
                ?? lookupString(in: moduleDict, keys: ["radar", "radarstate", "radar_state", "mmwave"])
        }

        let rearFromRearAPI = boolValue(
            lookupValue(in: rearDict, keys: ["connect", "connected", "rearconnect", "rear_connect", "state", "status"])
        )
        let rearFromLed = ledTokens["scam_con"].map { $0 != 0 }
        let rearConnected = rearFromRearAPI ?? rearFromLed

        let sdHealthFields = storageData
            .flatMap { parseStorageFromJSON($0, treatAsKB: false)?.rawFields } ?? []

        return CameraLiveState(
            isRecording: isRecording,
            micEnabled: micEnabled,
            resolution: resolution,
            bitRate: bitRate,
            radarState: radarState,
            rearCamConnected: rearConnected,
            sdHealthFields: sdHealthFields
        )
    }

    static func extractCookiePair(from setCookieHeader: String?) -> String? {
        guard let setCookieHeader = setCookieHeader, !setCookieHeader.isEmpty else {
            return nil
        }
        let pattern = #"(?:^|[;,\s])((?:SessionID|JSESSIONID|PHPSESSID)\s*=\s*\"?[^\s;,\"]+\"?)"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
            let range = NSRange(setCookieHeader.startIndex..<setCookieHeader.endIndex, in: setCookieHeader)
            if let match = regex.firstMatch(in: setCookieHeader, options: [], range: range),
               match.numberOfRanges > 1,
               let pairRange = Range(match.range(at: 1), in: setCookieHeader) {
                let rawPair = String(setCookieHeader[pairRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                let cleaned = rawPair.replacingOccurrences(of: "\"", with: "")
                if !cleaned.isEmpty {
                    return cleaned
                }
            }
        }
        if let firstSegment = setCookieHeader.split(separator: ";", maxSplits: 1).first {
            let trimmed = String(firstSegment).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.contains("=") {
                return trimmed
            }
        }
        return nil
    }

    static func extractSessionID(from data: Data, setCookieHeader: String?) -> String? {
        let sessionKeys = ["acSessionId", "sessionid", "sessionId", "session_id", "jsessionid"]

        if let topDict = (try? parseJSONObject(from: data)) as? [String: Any] {
            if let direct = lookupString(in: topDict, keys: sessionKeys) {
                return direct
            }
            if let unwrapped = try? unwrapDictionary(from: data),
               let nested = lookupString(in: unwrapped, keys: sessionKeys) {
                return nested
            }
        }

        if let setCookieHeader = setCookieHeader, !setCookieHeader.isEmpty {
            let pattern = #"(?:^|[;,\s])(?:JSESSIONID|SessionID|PHPSESSID)\s*=\s*\"?([^\s;,\"]+)\"?"#
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(setCookieHeader.startIndex..<setCookieHeader.endIndex, in: setCookieHeader)
                if let match = regex.firstMatch(in: setCookieHeader, options: [], range: range),
                   match.numberOfRanges > 1,
                   let valueRange = Range(match.range(at: 1), in: setCookieHeader) {
                    let value = String(setCookieHeader[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty {
                        return value
                    }
                }
            }
        }

        return nil
    }
}

final class DDPAIClient {
    static let defaultIP = "193.168.0.1"
    static let defaultHeaders: [String: String] = [
        "doi-lel": "1",
        "User-Agent": "Dalvik/2.1.0 (Linux; U; Android 15; Pixel 7 Build/AD1A.230905.020)",
        "Accept-Encoding": "gzip"
    ]

    var dashcamIP: String
    var rtspUseTCP: Bool = true
    var customFrontRTSPPath: String = "/liveRTSP/av4"
    var customRearRTSPPath: String = "/liveRTSP/av5"
    var sessionCookie: String?
    var sessionIDValue: String?
    var basicAuthHeader: String?
    private let session: URLSession

    init(dashcamIP: String = DDPAIClient.defaultIP, session: URLSession = .shared) {
        self.dashcamIP = dashcamIP
        self.session = session
    }

    // MARK: - URL & Request Builders

    private func baseComponents() -> URLComponents? {
        let trimmed = dashcamIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
        components.host = parts[0]
        if parts.count == 2, let port = Int(parts[1]) {
            components.port = port
        }
        return components
    }

    private func commandURL(cmd: String, extraParams: [String: String] = [:]) -> URL? {
        guard var components = baseComponents() else { return nil }
        components.path = "/vcam/cmd.cgi"
        var items = [URLQueryItem(name: "cmd", value: cmd)]
        for key in extraParams.keys.sorted() {
            items.append(URLQueryItem(name: key, value: extraParams[key]))
        }
        components.queryItems = items
        return components.url
    }

    func directFileURL(for filename: String) -> URL? {
        guard var components = baseComponents() else { return nil }
        let trimmedPath = filename.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedPath.isEmpty else { return nil }
        components.path = "/\(trimmedPath)"
        return components.url
    }

    func rtspURL(for channel: CameraChannel) -> URL? {
        let trimmed = dashcamIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "rtsp"
        let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
        components.host = parts[0]
        if parts.count == 2, let port = Int(parts[1]) {
            components.port = port
        } else {
            components.port = 554
        }
        let rawPath = channel == .front ? customFrontRTSPPath : customRearRTSPPath
        let cleanPath = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPath = cleanPath.isEmpty ? channel.rtspPath : cleanPath
        components.path = resolvedPath.hasPrefix("/") ? resolvedPath : "/\(resolvedPath)"
        return components.url
    }

    func makeAuthorizedURLRequest(
        url: URL,
        method: String = "GET",
        timeout: TimeInterval = 10
    ) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        for (key, value) in Self.defaultHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let sessionCookie, !sessionCookie.isEmpty {
            request.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        }
        if let sessionIDValue, !sessionIDValue.isEmpty {
            request.setValue(sessionIDValue, forHTTPHeaderField: "SessionID")
        }
        if let basicAuthHeader, !basicAuthHeader.isEmpty {
            request.setValue(basicAuthHeader, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: - Transport Helpers

    private func performRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            AppLogStore.record(
                "Erreur réseau \(request.url?.path ?? "") : \(error.localizedDescription)",
                level: "ERROR",
                category: "API"
            )
            throw DDPAIError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            AppLogStore.record("Réponse HTTP invalide pour \(request.url?.path ?? "")", level: "ERROR", category: "API")
            throw DDPAIError.networkError("Réponse HTTP invalide.")
        }
        guard (200..<300).contains(http.statusCode) else {
            AppLogStore.record(
                "HTTP \(http.statusCode) sur \(request.url?.absoluteString ?? "")",
                level: "WARN",
                category: "API"
            )
            throw DDPAIError.httpError(http.statusCode)
        }
        return (data, http)
    }

    private func sendCommandData(
        cmd: String,
        extraParams: [String: String] = [:],
        timeout: TimeInterval = 10
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = commandURL(cmd: cmd, extraParams: extraParams) else {
            throw DDPAIError.invalidURL
        }
        let request = makeAuthorizedURLRequest(url: url, method: "GET", timeout: timeout)
        return try await performRequest(request)
    }

    private func prettyJSONString(from data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           JSONSerialization.isValidJSONObject(obj),
           let prettyData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: prettyData, encoding: .utf8) {
            return str
        }
        return String(data: data, encoding: .utf8) ?? "<données binaires (\(data.count) octets)>"
    }

    // MARK: - API Methods

    func checkStatus() async -> (ConnectionStatus, [KeyValueItem]) {
        do {
            let (data, _) = try await sendCommandData(cmd: "G_DEV_TYPE", timeout: 3)
            let dict = (try? DDPAIResponseParser.unwrapDictionary(from: data)) ?? [:]
            let items = dict
                .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
                .map { KeyValueItem(key: $0.key, value: "\($0.value)") }
            AppLogStore.record("Dashcam en ligne sur \(dashcamIP)", category: "API")
            return (.online, items)
        } catch {
            AppLogStore.record("Dashcam hors ligne sur \(dashcamIP)", level: "WARN", category: "API")
            return (.offline, [])
        }
    }

    func fetchDeviceInfo() async throws -> DeviceInfo {
        let (baseData, _) = try await sendCommandData(cmd: "API_GetBaseInfo", timeout: 8)
        let devTypeData = try? await sendCommandData(cmd: "G_DEV_TYPE", timeout: 5).0
        return try DDPAIResponseParser.parseDeviceInfo(baseInfoData: baseData, devTypeData: devTypeData)
    }

    func fetchStorageInfo() async throws -> StorageInfo {
        var fallbackCandidate: StorageInfo?

        // Strategy 1: API_GetStorageInfo
        if let (data, _) = try? await sendCommandData(cmd: "API_GetStorageInfo", timeout: 8),
           let parsed = DDPAIResponseParser.parseStorageFromJSON(data, treatAsKB: false) {
            if !parsed.volumes.isEmpty { return parsed }
            fallbackCandidate = fallbackCandidate ?? parsed
        }

        // Strategy 2: API_GeneralQuery
        if let (data, _) = try? await sendCommandData(cmd: "API_GeneralQuery", timeout: 8),
           let parsed = DDPAIResponseParser.parseStorageFromJSON(data, treatAsKB: false) {
            if !parsed.volumes.isEmpty { return parsed }
            fallbackCandidate = fallbackCandidate ?? parsed
        }

        // Strategy 3: API_GetBaseInfo (KB)
        if let (data, _) = try? await sendCommandData(cmd: "API_GetBaseInfo", timeout: 8),
           let parsed = DDPAIResponseParser.parseStorageFromJSON(data, treatAsKB: true) {
            if !parsed.volumes.isEmpty { return parsed }
            fallbackCandidate = fallbackCandidate ?? parsed
        }

        // Strategy 4: /vcam/Config.cgi?action=get&property=Camera.Menu.SD0.*
        if var components = baseComponents() {
            components.path = "/vcam/Config.cgi"
            components.queryItems = [
                URLQueryItem(name: "action", value: "get"),
                URLQueryItem(name: "property", value: "Camera.Menu.SD0.*")
            ]
            if let url = components.url {
                let req = makeAuthorizedURLRequest(url: url, method: "GET", timeout: 8)
                if let (data, _) = try? await performRequest(req),
                   let text = String(data: data, encoding: .utf8),
                   let parsed = DDPAIResponseParser.parseStorageFromConfigCGI(text) {
                    if !parsed.volumes.isEmpty { return parsed }
                    fallbackCandidate = fallbackCandidate ?? parsed
                }
            }
        }

        if let candidate = fallbackCandidate {
            return candidate
        }
        throw DDPAIError.noStorageInfo
    }

    func fetchDiagnostics() async -> [KeyValueItem] {
        let commands = [
            ("Module", "API_GetModuleState"),
            ("Caméra arrière", "API_GetRearCamConnectInfo"),
            ("GPS", "API_GetGpsState")
        ]

        var results: [KeyValueItem] = []
        for (prefix, cmd) in commands {
            guard let (data, _) = try? await sendCommandData(cmd: cmd, timeout: 6) else {
                continue
            }
            if let dict = try? DDPAIResponseParser.unwrapDictionary(from: data), !dict.isEmpty {
                for key in dict.keys.sorted() {
                    if let val = dict[key] {
                        results.append(KeyValueItem(key: "\(prefix) · \(key)", value: "\(val)"))
                    }
                }
            } else if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty {
                results.append(KeyValueItem(key: prefix, value: text))
            }
        }
        return results
    }

    func fetchVideos(channel: CameraChannel, category: RecordingCategory) async throws -> [VideoRecord] {
        let cmd: String
        switch (channel, category) {
        case (.front, .normal):
            cmd = "APP_PlaybackListReq"
        case (.rear, .normal):
            cmd = "APP_PlaybackListReq_RearCam"
        case (.front, .events):
            cmd = "APP_EventListReq"
        case (.rear, .events):
            cmd = "APP_EventListReq_RearCam"
        case (.front, .parking), (.rear, .parking):
            cmd = "APP_ParkingEventListReq"
        case (.front, .emmc), (.rear, .emmc):
            cmd = "APP_FirstStorageFileListReq"
        }

        let (data, _) = try await sendCommandData(cmd: cmd, timeout: 12)
        return DDPAIResponseParser.parseVideoList(data, channel: channel, category: category)
    }

    func captureSnapshot() async throws -> SnapshotResult {
        let (data, http) = try await sendCommandData(cmd: "API_TakePhoto", timeout: 12)
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let isJPEGHeader = data.count >= 2 && data[0] == 0xFF && data[1] == 0xD8

        if contentType.hasPrefix("image/") || isJPEGHeader {
            return SnapshotResult(
                imageData: data,
                remotePath: nil,
                rawJSON: "Image directe (\(data.count) octets)"
            )
        }

        let rawJSON = prettyJSONString(from: data)
        let remotePath = DDPAIResponseParser.extractSnapshotPath(from: data)
        var downloadedImageData: Data?

        if let path = remotePath, let imageURL = directFileURL(for: path) {
            let req = makeAuthorizedURLRequest(url: imageURL, method: "GET", timeout: 12)
            if let (imgData, _) = try? await performRequest(req), !imgData.isEmpty {
                downloadedImageData = imgData
            }
        }

        return SnapshotResult(
            imageData: downloadedImageData,
            remotePath: remotePath,
            rawJSON: rawJSON
        )
    }

    func reboot() async throws -> String {
        let (data, _) = try await sendCommandData(cmd: "API_Reboot", timeout: 10)
        return prettyJSONString(from: data)
    }

    func sendRawCommand(
        cmd: String,
        extraParams: [String: String]
    ) async throws -> RawCommandResponse {
        let trimmedCmd = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty,
              let url = commandURL(cmd: trimmedCmd, extraParams: extraParams) else {
            throw DDPAIError.invalidURL
        }

        let request = makeAuthorizedURLRequest(url: url, method: "GET", timeout: 12)
        let started = Date()
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw DDPAIError.networkError(error.localizedDescription)
        }
        let elapsedMs = max(0, Int((Date().timeIntervalSince(started) * 1000.0).rounded()))
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        return RawCommandResponse(
            command: trimmedCmd,
            params: extraParams,
            statusCode: statusCode,
            elapsedMs: elapsedMs,
            prettyBody: prettyJSONString(from: data)
        )
    }

    func fetchRemoteFileSize(filename: String) async -> Int64? {
        guard let url = directFileURL(for: filename) else { return nil }
        var request = makeAuthorizedURLRequest(url: url, method: "GET", timeout: 6)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
           let slashIndex = contentRange.lastIndex(of: "/") {
            let totalPart = String(contentRange[contentRange.index(after: slashIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let total = Int64(totalPart), total > 0 {
                return total
            }
        }
        if http.expectedContentLength > 0 {
            return http.expectedContentLength
        }
        if let lengthStr = http.value(forHTTPHeaderField: "Content-Length"),
           let length = Int64(lengthStr), length > 0 {
            return length
        }
        return nil
    }

    // MARK: - v2 Camera State, GPS, Settings & Control

    func fetchCameraState() async -> CameraLiveState {
        async let moduleData = try? sendCommandData(cmd: "API_GetModuleState", timeout: 6).0
        async let rearData = try? sendCommandData(cmd: "API_GetRearCamConnectInfo", timeout: 6).0
        async let avCapData = try? sendCommandData(cmd: "APP_AvCapReq", timeout: 6).0
        async let storageData = try? sendCommandData(cmd: "API_GetStorageInfo", timeout: 6).0
        async let ledStateData = try? sendCommandData(cmd: "API_GetLedState", timeout: 6).0
        async let radarData = try? sendCommandData(cmd: "API_GetRadarInfo", timeout: 6).0

        return DDPAIResponseParser.parseCameraLiveState(
            moduleData: await moduleData,
            rearData: await rearData,
            avCapData: await avCapData,
            storageData: await storageData,
            ledStateData: await ledStateData,
            radarData: await radarData
        )
    }

    func fetchGPSStatus() async -> GPSStatusInfo? {
        guard let (data, _) = try? await sendCommandData(cmd: "API_GetGpsState", timeout: 6) else {
            return nil
        }
        return DDPAIResponseParser.parseGPSStatus(from: data)
    }

    func fetchGPSFileList() async throws -> [VideoRecord] {
        let (data, _) = try await sendCommandData(cmd: "API_GpsFileListReq", timeout: 12)
        return DDPAIResponseParser.parseVideoList(data, channel: .front, category: .normal)
    }

    func fetchGSensorFileList() async throws -> [VideoRecord] {
        let (data, _) = try await sendCommandData(cmd: "API_GsensorFileListReq", timeout: 12)
        return DDPAIResponseParser.parseVideoList(data, channel: .front, category: .events)
    }

    func downloadTextFile(remotePath: String) async throws -> String {
        let url: URL?
        if remotePath.lowercased().hasPrefix("http://") || remotePath.lowercased().hasPrefix("https://") {
            url = URL(string: remotePath)
        } else {
            url = directFileURL(for: remotePath)
        }
        guard let resolvedURL = url else {
            throw DDPAIError.invalidURL
        }
        let request = makeAuthorizedURLRequest(url: resolvedURL, method: "GET", timeout: 15)
        let (data, _) = try await performRequest(request)
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        if let latin = String(data: data, encoding: .isoLatin1) {
            return latin
        }
        throw DDPAIError.invalidJSON("Impossible de décoder le fichier texte.")
    }

    func fetchGeneralSettings() async throws -> [GeneralSettingItem] {
        let (data, _) = try await sendCommandData(cmd: "API_GeneralQuery", timeout: 8)
        return DDPAIResponseParser.parseGeneralSettings(from: data)
    }

    func saveGeneralSetting(key: String, value: String) async throws -> String {
        let (data, _) = try await sendCommandData(
            cmd: "API_GeneralSave",
            extraParams: [key: value],
            timeout: 10
        )
        return prettyJSONString(from: data)
    }

    func setRecording(enabled: Bool) async throws -> String {
        let (data, _) = try await sendCommandData(
            cmd: "API_SetRecord",
            extraParams: ["record": enabled ? "1" : "0"],
            timeout: 10
        )
        return prettyJSONString(from: data)
    }

    func setMicEnabled(_ enabled: Bool) async throws -> String {
        let (data, _) = try await sendCommandData(
            cmd: "API_GeneralSave",
            extraParams: ["mic": enabled ? "1" : "0"],
            timeout: 10
        )
        return prettyJSONString(from: data)
    }

    func setSpeakerVolume(_ level: Int) async throws -> String {
        let clamped = max(0, min(100, level))
        let (data, _) = try await sendCommandData(
            cmd: "API_GeneralSave",
            extraParams: ["speaker": "\(clamped)"],
            timeout: 10
        )
        return prettyJSONString(from: data)
    }

    func setVideoResolution(params: [String: String]) async throws -> String {
        let (data, _) = try await sendCommandData(
            cmd: "API_SetAvCap",
            extraParams: params,
            timeout: 10
        )
        return prettyJSONString(from: data)
    }

    func syncDateTime(_ date: Date = Date()) async throws -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let (data, _) = try await sendCommandData(
            cmd: "API_SyncTime",
            extraParams: ["time": formatter.string(from: date)],
            timeout: 10
        )
        return prettyJSONString(from: data)
    }

    func triggerADASCalibration() async throws -> String {
        let (data, _) = try await sendCommandData(cmd: "API_AdasCalibrate", timeout: 10)
        return prettyJSONString(from: data)
    }

    func deleteEvent(filename: String) async throws -> String {
        let (data, _) = try await sendCommandData(
            cmd: "APP_DelFileReq",
            extraParams: ["name": filename],
            timeout: 10
        )
        return prettyJSONString(from: data)
    }

    func formatSDCard() async throws -> String {
        let (data, _) = try await sendCommandData(cmd: "API_FormatSD", timeout: 20)
        return prettyJSONString(from: data)
    }

    func formatInternalEMMC() async throws -> String {
        let (data, _) = try await sendCommandData(cmd: "API_FormatEmmc", timeout: 20)
        return prettyJSONString(from: data)
    }

    func restartWiFi() async throws -> String {
        let (data, _) = try await sendCommandData(cmd: "API_RestartWifi", timeout: 10)
        return prettyJSONString(from: data)
    }

    func notifyLiveState(active: Bool) async {
        // N5 Dual v8.0.0.42 n'utilise pas APP_LiveStart / APP_LiveStop : le serveur RTSP est actif nativement.
        _ = active
    }

    func sendHeartbeat() async {
        _ = try? await sendCommandData(cmd: "API_HeartBeat", timeout: 4)
    }

    // MARK: - v2.1 Auth Session & Diagnostic Probe

    static func buildCertificatePayload(
        username: String,
        password: String,
        uid: String,
        level: Int = 0
    ) -> Data? {
        let payload: [String: Any] = [
            "user": username,
            "password": password,
            "uid": uid,
            "level": level
        ]
        return try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    func requestSessionID() async throws -> (sessionId: String?, setCookie: String?, rawBody: String) {
        let (data, http) = try await sendCommandData(cmd: "API_RequestSessionID", timeout: 6)
        let setCookie = http.value(forHTTPHeaderField: "Set-Cookie")
            ?? http.allHeaderFields.first { ($0.key as? String)?.lowercased() == "set-cookie" }?.value as? String
        if let cookiePair = DDPAIResponseParser.extractCookiePair(from: setCookie) {
            self.sessionCookie = cookiePair
        }
        let sessionId = DDPAIResponseParser.extractSessionID(from: data, setCookieHeader: setCookie)
        if let sessionId, !sessionId.isEmpty {
            self.sessionIDValue = sessionId
            if self.sessionCookie == nil {
                self.sessionCookie = "SessionID=\(sessionId)"
            }
        }
        let rawBody = prettyJSONString(from: data)
        AppLogStore.record(
            "API_RequestSessionID → HTTP \(http.statusCode), sessionId=\(sessionId != nil ? "présent" : "absent")",
            category: "API"
        )
        return (sessionId: sessionId, setCookie: setCookie, rawBody: rawBody)
    }

    func requestCertificate(
        username: String,
        password: String,
        uid: String,
        level: Int = 0
    ) async throws -> (statusCode: Int, rawBody: String) {
        guard let url = commandURL(cmd: "API_RequestCertificate") else {
            throw DDPAIError.invalidURL
        }
        var request = makeAuthorizedURLRequest(url: url, method: "POST", timeout: 6)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.buildCertificatePayload(
            username: username,
            password: password,
            uid: uid,
            level: level
        )
        let (data, http) = try await performRequest(request)
        let rawBody = prettyJSONString(from: data)
        AppLogStore.record("API_RequestCertificate → HTTP \(http.statusCode)", category: "API")
        return (statusCode: http.statusCode, rawBody: rawBody)
    }

    func logoutSession() async {
        _ = try? await sendCommandData(cmd: "API_Logout", timeout: 4)
        AppLogStore.record("API_Logout envoyé", category: "API")
    }

    func probeEndpoint(
        url: URL,
        method: String = "GET",
        timeout: TimeInterval = 5,
        extraHeaders: [String: String] = [:]
    ) async -> (statusCode: Int?, headers: [String: String], body: Data?, elapsedMs: Int, error: String?) {
        var request = makeAuthorizedURLRequest(url: url, method: method, timeout: timeout)
        for (headerKey, headerValue) in extraHeaders {
            request.setValue(headerValue, forHTTPHeaderField: headerKey)
        }
        let started = Date()
        do {
            let (data, response) = try await session.data(for: request)
            let elapsedMs = max(0, Int((Date().timeIntervalSince(started) * 1000.0).rounded()))
            guard let http = response as? HTTPURLResponse else {
                return (statusCode: nil, headers: [:], body: data, elapsedMs: elapsedMs, error: "Réponse non-HTTP")
            }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                headers[String(describing: k)] = String(describing: v)
            }
            return (statusCode: http.statusCode, headers: headers, body: data, elapsedMs: elapsedMs, error: nil)
        } catch {
            let elapsedMs = max(0, Int((Date().timeIntervalSince(started) * 1000.0).rounded()))
            return (statusCode: nil, headers: [:], body: nil, elapsedMs: elapsedMs, error: error.localizedDescription)
        }
    }
}
