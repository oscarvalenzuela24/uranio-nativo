import Foundation
import Observation
import UserNotifications

@MainActor @Observable
final class SchoolStore {
    private(set) var data = SchoolData()

    var examReminders = UserDefaults.standard.object(forKey: "exams.reminder") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(examReminders, forKey: "exams.reminder")
            scheduleReminders()
        }
    }

    private let file = URL.applicationSupportDirectory.appending(path: "school.json")

    init() {
        if let raw = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode(SchoolData.self, from: raw) {
            data = saved
        }
    }

    func update(_ change: (inout SchoolData) -> Void) {
        change(&data)
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(data).write(to: file, options: .atomic)
        scheduleReminders()
    }

    /// Víspera de cada examen a las 20:30.
    private func scheduleReminders() {
        var alerts: [PendingAlert] = []
        if examReminders {
            for exam in data.exams {
                guard let day = exam.day,
                      let eve = Calendar.current.date(byAdding: .day, value: -1, to: day),
                      let when = Calendar.current.date(bySettingHour: 20, minute: 30, second: 0, of: eve) else { continue }
                alerts.append(PendingAlert(id: "exam-\(exam.id)", date: when,
                                           title: "📚 Mañana: examen de \(exam.subject)",
                                           body: "Es a las \(exam.time). Prepara tus cosas desde hoy."))
            }
        }
        Alerts.replace("exam-", with: alerts, limit: 12)
    }
}

extension Legacy {
    @MainActor
    static func migrateIfNeeded(school: SchoolStore, tasks: TaskStore) {
        guard !UserDefaults.standard.bool(forKey: "legacy.imported") else { return }
        // Los avisos programados por la app anterior ya no tienen dueño.
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        let file = URL.documentsDirectory.appending(path: "student_tasks.db")
        if FileManager.default.fileExists(atPath: file.path) {
            guard let legacy = read(database: file) else { return }
            if school.data.isEmpty { school.update { $0 = legacy.school } }
            tasks.adopt(legacy.manualTasks, done: legacy.doneIDs)
        }
        UserDefaults.standard.set(true, forKey: "legacy.imported")
    }
}
