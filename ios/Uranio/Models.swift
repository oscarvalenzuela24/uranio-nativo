import Foundation

struct TaskItem: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var details = ""
    var course = ""
    var due: Date?
    var done = false
    var manual = false
    var link: URL?
    var updated = ""
}

struct EventItem: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var calendar: String
}

struct ReminderItem: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var due: Date?
    var list: String
}

struct AppError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
