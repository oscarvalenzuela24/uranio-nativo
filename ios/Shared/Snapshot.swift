import Foundation
import SwiftUI

/// Color estable por materia, igual en la app, los widgets y la PC.
enum Theme {
    static let ink = Color(red: 0.067, green: 0.075, blue: 0.094)

    static let palette: [Color] = [
        Color(red: 0.04, green: 0.52, blue: 1.00), Color(red: 0.75, green: 0.35, blue: 0.95),
        Color(red: 1.00, green: 0.22, blue: 0.37), Color(red: 1.00, green: 0.62, blue: 0.04),
        Color(red: 0.19, green: 0.82, blue: 0.35), Color(red: 0.25, green: 0.78, blue: 0.88),
        Color(red: 0.37, green: 0.36, blue: 0.90), Color(red: 1.00, green: 0.84, blue: 0.04),
    ]

    static func color(_ name: String) -> Color {
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }
}

struct ClassSlot {
    let block: ClassBlock
    let start: Date
    let end: Date
}

extension Array where Element == ClassBlock {
    func slots(on day: Date) -> [ClassSlot] {
        let weekday = Calendar.current.component(.weekday, from: day) - 1
        func moment(_ time: String) -> Date {
            let minutes = ClassBlock.minutes(time)
            return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
        }
        return filter { $0.day == weekday }
            .sorted { $0.order < $1.order }
            .map { ClassSlot(block: $0, start: moment($0.start), end: moment($0.end)) }
    }

    func current(at now: Date) -> ClassSlot? {
        slots(on: now).first { $0.start <= now && now < $0.end }
    }

    /// La próxima clase (sin recesos) en los siguientes siete días.
    func next(after now: Date) -> ClassSlot? {
        for offset in 0..<8 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: now) else { continue }
            if let slot = slots(on: day).first(where: { !$0.block.isBreak && $0.start > now }) { return slot }
        }
        return nil
    }
}

extension Exam {
    /// Días que faltan contando desde `now`; 0 es hoy.
    func daysLeft(from now: Date) -> Int {
        guard let day else { return 0 }
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day ?? 0
    }
}

struct DueItem: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var course: String
    var due: Date?
}

struct EventBrief: Codable, Hashable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    /// Nombre del que sale el color.
    var tag: String
}

/// Lo que ven los widgets. La app lo escribe en el grupo compartido.
struct Snapshot: Codable {
    var blocks: [ClassBlock] = []
    var exams: [Exam] = []
    var tasks: [DueItem] = []
    var events: [EventBrief]?

    static let group = "group.com.uranio.uranio"

    /// SideStore y AltStore renombran el grupo y lo dejan escrito en `ALTAppGroups`.
    static var file: URL? {
        let renamed = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        for name in renamed.filter({ $0.hasPrefix(group) }) + [group] {
            if let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name) {
                return folder.appending(path: "widgets.json")
            }
        }
        return nil
    }

    static func load() -> Snapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    func save() {
        guard let file = Self.file, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: file, options: .atomic)
    }

    func upcomingExam(from now: Date) -> Exam? {
        exams.filter { $0.daysLeft(from: now) >= 0 }.min { ($0.date, $0.time) < ($1.date, $1.time) }
    }
}
