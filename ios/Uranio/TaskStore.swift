import Foundation
import Observation
import UserNotifications

@MainActor @Observable
final class TaskStore {
    private(set) var tasks: [TaskItem] = []
    private(set) var signedIn = false
    private(set) var busy = false
    var message: String?

    private let auth = GoogleAuth()
    private let file = URL.applicationSupportDirectory.appending(path: "tasks.json")
    /// Tareas de Classroom que marcaste a mano.
    private var marked = Set(UserDefaults.standard.stringArray(forKey: "tasks.done") ?? [])

    init() {
        signedIn = auth.isSignedIn
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([TaskItem].self, from: data) {
            tasks = saved
        }
    }

    func signIn() async {
        do {
            try await auth.signIn()
            signedIn = true
            message = nil
            await refresh()
        } catch {
            message = error.localizedDescription
        }
    }

    func signOut() {
        auth.signOut()
        signedIn = false
        tasks.removeAll { !$0.manual }
        save()
    }

    func refresh() async {
        guard signedIn, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let token = try await auth.accessToken()
            let remote = try await Classroom(token: token).tasks()
            tasks = tasks.filter(\.manual) + remote.map { item in
                var item = item
                if marked.contains(item.id) { item.done = true }
                return item
            }
            message = nil
            save()
        } catch {
            message = error.localizedDescription
            signedIn = auth.isSignedIn
        }
    }

    /// Tareas que vienen de la Uranio anterior.
    func adopt(_ manual: [TaskItem], done: [String]) {
        let known = Set(tasks.map(\.id))
        tasks += manual.filter { !known.contains($0.id) }
        marked.formUnion(done)
        UserDefaults.standard.set(Array(marked), forKey: "tasks.done")
        save()
    }

    func add(title: String, course: String, due: Date?) {
        tasks.append(TaskItem(id: UUID().uuidString, title: title, course: course, due: due, manual: true))
        save()
    }

    func toggle(_ task: TaskItem) {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        tasks[index].done.toggle()
        if !task.manual {
            if tasks[index].done { marked.insert(task.id) } else { marked.remove(task.id) }
            UserDefaults.standard.set(Array(marked), forKey: "tasks.done")
        }
        save()
    }

    func delete(_ task: TaskItem) {
        tasks.removeAll { $0.id == task.id && $0.manual }
        save()
    }

    private func save() {
        tasks.sort { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(tasks).write(to: file, options: .atomic)
        Alerts.schedule(tasks)
    }
}

struct PendingAlert {
    let id: String
    let date: Date
    let title: String
    let body: String
}

/// Avisos locales. Cada grupo (tareas, exámenes) sustituye solo los suyos.
enum Alerts {
    static func schedule(_ tasks: [TaskItem]) {
        var alerts: [PendingAlert] = []
        for task in tasks where !task.done {
            guard let due = task.due else { continue }
            for (before, label) in [(86400.0, "Falta 1 día"), (7200.0, "Faltan 2 horas")] {
                alerts.append(PendingAlert(id: "task-\(task.id)-\(Int(before))", date: due.addingTimeInterval(-before),
                                           title: label, body: task.title))
            }
        }
        // iOS solo guarda 64 avisos pendientes: 50 de tareas y 12 de exámenes.
        replace("task-", with: alerts, limit: 50)
    }

    static func replace(_ prefix: String, with alerts: [PendingAlert], limit: Int) {
        let future = alerts.filter { $0.date > Date.now.addingTimeInterval(5) }
        let next = Array(future.sorted { $0.date < $1.date }.prefix(limit))
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard !next.isEmpty else { return }
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard granted else { return }
                for alert in next {
                    let content = UNMutableNotificationContent()
                    content.title = alert.title
                    content.body = alert.body
                    content.sound = .default
                    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, alert.date.timeIntervalSinceNow), repeats: false)
                    center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger))
                }
            }
        }
    }
}
