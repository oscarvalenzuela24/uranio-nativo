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

/// Grupos de la lista de tareas; los mismos que en la PC.
enum Urgency: String, CaseIterable {
    case now = "Urgente"
    case week = "Esta semana"
    case later = "Más adelante"
    case undated = "Sin fecha"
    /// Más de una semana vencida: suele ser de otro corte.
    case stale = "Atrasadas de antes"
}

extension TaskItem {
    func urgency(at now: Date = .now) -> Urgency {
        guard let due else { return .undated }
        let days = due.timeIntervalSince(now) / 86400
        if days < -7 { return .stale }
        if days < 2 { return .now }
        return days < 7 ? .week : .later
    }
}

extension EventItem {
    /// Calendario donde Peta apunta los entrenos.
    static let peta = "Peta"
    var isWorkout: Bool { calendar == Self.peta }
    var shortTitle: String { title.hasPrefix("Peta: ") ? String(title.dropFirst(6)) : title }
}

extension Array where Element == EventItem {
    /// En orden y sin repetidos. Si Peta mueve una sesión ya empezada deja la hora vieja
    /// en el calendario: de cada sesión del día vale la última.
    func withoutRepeats() -> [EventItem] {
        let ordered = sorted { $0.start < $1.start }
        var kept: [EventItem] = []
        for (index, event) in ordered.enumerated() {
            let replaced = ordered[(index + 1)...].contains { other in
                guard other.title == event.title, other.calendar == event.calendar else { return false }
                if other.start == event.start { return true }
                return event.isWorkout && Calendar.current.isDate(other.start, inSameDayAs: event.start)
            }
            if !replaced { kept.append(event) }
        }
        return kept
    }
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
