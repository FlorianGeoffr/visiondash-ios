import Foundation
import Darwin

struct LocalWiFiInterfaceInfo: Equatable {
    let interfaceName: String
    let ipAddress: String
    let netmask: String
    let gatewayCandidates: [String]
}

struct NetworkDiscovery {
    private static let knownDefaultIPs: [String] = [
        "193.168.0.1",
        "192.168.0.1",
        "192.168.1.1",
        "192.168.6.254",
        "192.168.42.1"
    ]

    static func currentWiFiInfo() -> LocalWiFiInterfaceInfo? {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return nil
        }
        defer { freeifaddrs(ifaddrPointer) }

        var fallbackInfo: LocalWiFiInterfaceInfo?
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr

        while let ptr = cursor {
            defer { cursor = ptr.pointee.ifa_next }

            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else {
                continue
            }

            guard let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            let name = String(cString: ptr.pointee.ifa_name)
            guard name == "en0" || name == "en1" else {
                continue
            }

            let sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            guard let ipAddress = ipv4String(from: sin.sin_addr) else {
                continue
            }

            var netmask = "255.255.255.0"
            if let maskAddr = ptr.pointee.ifa_netmask, maskAddr.pointee.sa_family == UInt8(AF_INET) {
                let maskSin = maskAddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                if let resolvedMask = ipv4String(from: maskSin.sin_addr) {
                    netmask = resolvedMask
                }
            }

            let candidates = gatewayCandidates(forIP: ipAddress, netmask: netmask)
            let info = LocalWiFiInterfaceInfo(
                interfaceName: name,
                ipAddress: ipAddress,
                netmask: netmask,
                gatewayCandidates: candidates
            )

            if name == "en0" {
                return info
            }
            if fallbackInfo == nil {
                fallbackInfo = info
            }
        }

        return fallbackInfo
    }

    static func gatewayCandidates(forIP ipAddress: String, netmask: String) -> [String] {
        guard let ipHost = ipv4ToUInt32(ipAddress) else {
            return []
        }

        let maskHost = ipv4ToUInt32(netmask) ?? 0xFFFFFF00
        var ordered: [String] = []

        func appendIfValid(_ hostValue: UInt32) {
            guard hostValue != ipHost else { return }
            let formatted = uint32ToIPv4(hostValue)
            if !ordered.contains(formatted) {
                ordered.append(formatted)
            }
        }

        // Masked network .1 and .254
        let maskedNetwork = ipHost & maskHost
        let broadcast = maskedNetwork | ~maskHost
        if broadcast > maskedNetwork + 1 {
            appendIfValid(maskedNetwork + 1)
            let candidate254 = maskedNetwork + 254
            if candidate254 < broadcast {
                appendIfValid(candidate254)
            } else if broadcast > maskedNetwork + 2 {
                appendIfValid(broadcast - 1)
            }
        }

        // Also ensure /24 subnet .1 and .254 are included if netmask is broader than /24
        let slash24Network = ipHost & 0xFFFFFF00
        appendIfValid(slash24Network | 1)
        appendIfValid(slash24Network | 254)

        return ordered
    }

    static func candidateDashcamIPs(
        preferredIP: String?,
        wifiInfo: LocalWiFiInterfaceInfo? = currentWiFiInfo()
    ) -> [String] {
        var result: [String] = []
        var seen = Set<String>()

        func appendUnique(_ raw: String?) {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else {
                return
            }
            if seen.insert(trimmed).inserted {
                result.append(trimmed)
            }
        }

        appendUnique(preferredIP)
        if let gateways = wifiInfo?.gatewayCandidates {
            for gw in gateways {
                appendUnique(gw)
            }
        }
        for known in knownDefaultIPs {
            appendUnique(known)
        }

        return result
    }

    static func discoverDashcam(
        preferredIP: String?,
        timeout: TimeInterval = 2.5
    ) async -> (ip: String, devType: [KeyValueItem])? {
        let candidates = candidateDashcamIPs(preferredIP: preferredIP)
        guard !candidates.isEmpty else { return nil }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        return await withTaskGroup(of: (ip: String, devType: [KeyValueItem])?.self) { group in
            for ip in candidates {
                group.addTask {
                    await probeCandidate(ip: ip, session: session, timeout: timeout)
                }
            }

            while let result = await group.next() {
                if let matched = result {
                    group.cancelAll()
                    return matched
                }
            }
            return nil
        }
    }

    private static func probeCandidate(
        ip: String,
        session: URLSession,
        timeout: TimeInterval
    ) async -> (ip: String, devType: [KeyValueItem])? {
        var components = URLComponents()
        components.scheme = "http"
        let parts = ip.split(separator: ":", maxSplits: 1).map(String.init)
        components.host = parts[0]
        if parts.count == 2, let port = Int(parts[1]) {
            components.port = port
        }
        components.path = "/vcam/cmd.cgi"
        components.queryItems = [URLQueryItem(name: "cmd", value: "G_DEV_TYPE")]

        guard let url = components.url else { return nil }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        for (key, value) in DDPAIClient.defaultHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                return nil
            }
            let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            guard obj is [String: Any] else {
                return nil
            }
            let items = DDPAIResponseParser.parseKeyValueFields(from: data)
            return (ip: ip, devType: items)
        } catch {
            return nil
        }
    }

    private static func ipv4String(from addr: in_addr) -> String? {
        var mutableAddr = addr
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &mutableAddr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
            return nil
        }
        return String(cString: buffer)
    }

    private static func ipv4ToUInt32(_ ip: String) -> UInt32? {
        var addr = in_addr()
        guard ip.withCString({ inet_pton(AF_INET, $0, &addr) }) == 1 else {
            return nil
        }
        return UInt32(bigEndian: addr.s_addr)
    }

    private static func uint32ToIPv4(_ value: UInt32) -> String {
        let b1 = (value >> 24) & 0xFF
        let b2 = (value >> 16) & 0xFF
        let b3 = (value >> 8) & 0xFF
        let b4 = value & 0xFF
        return "\(b1).\(b2).\(b3).\(b4)"
    }
}
