import Foundation
import Observation
import UserNotifications

@MainActor @Observable
final class SchoolStore {
    static let shared = SchoolStore()

    private(set) var data = SchoolData()

    var examReminders = UserDefaults.standard.object(forKey: "exams.reminder") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(examReminders, forKey: "exams.reminder")
            Alerts.refresh()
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
        Alerts.refresh()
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
