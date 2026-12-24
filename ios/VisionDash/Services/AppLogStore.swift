import Foundation
import Combine

struct AppLogEntry: Identifiable, Equatable, Codable {
    let id: UUID
    let timestamp: Date
    let level: String
    let category: String
    let message: String

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: String,
        category: String,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
    }
}

@MainActor
final class AppLogStore: ObservableObject {
    static let shared = AppLogStore()
    private static let maxEntries = 400

    @Published private(set) var entries: [AppLogEntry] = []

    private init() {}

    func log(_ message: String, level: String = "INFO", category: String = "App") {
        let entry = AppLogEntry(level: level, category: category, message: message)
        entries.append(entry)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }

    nonisolated static func record(_ message: String, level: String = "INFO", category: String = "App") {
        Task { @MainActor in
            AppLogStore.shared.log(message, level: level, category: category)
        }
    }

    func clear() {
        entries.removeAll()
    }
}
