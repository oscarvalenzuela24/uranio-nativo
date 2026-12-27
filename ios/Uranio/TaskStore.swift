import Foundation
import Observation

@MainActor @Observable
final class TaskStore {
    static let shared = TaskStore()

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
        Alerts.cancelSnooze(task.id)
        if !task.manual {
            if tasks[index].done { marked.insert(task.id) } else { marked.remove(task.id) }
            UserDefaults.standard.set(Array(marked), forKey: "tasks.done")
        }
        save()
    }

    func finish(_ id: String) {
        if let task = tasks.first(where: { $0.id == id && !$0.done }) { toggle(task) }
    }

    func delete(_ task: TaskItem) {
        tasks.removeAll { $0.id == task.id && $0.manual }
        save()
    }

    private func save() {
        tasks.sort { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(tasks).write(to: file, options: .atomic)
        Alerts.refresh()
    }
}
