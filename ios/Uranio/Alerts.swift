import SwiftUI
import UserNotifications

enum AlertSettings {
    static var live: Bool { flag("alerts.live") }
    static var classes: Bool { flag("alerts.classes") }
    static var night: Bool { flag("alerts.night") }
    static var tasks: Bool { flag("alerts.tasks") }
    static var lead: Int { UserDefaults.standard.object(forKey: "alerts.lead") as? Int ?? 10 }

    private static func flag(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// Avisos locales. iOS guarda 64 pendientes: 24 de tareas, 10 de exámenes, 20 de clases y 7 de la noche.
@MainActor
enum Alerts {
    private static let delegate = AlertDelegate()

    /// Al arrancar, también cuando iOS abre la app en segundo plano por un botón.
    static func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        let done = UNNotificationAction(identifier: "done", title: "Hecha", options: [], icon: .init(systemImageName: "checkmark"))
        let later = UNNotificationAction(identifier: "later", title: "Recordar en 1 h", options: [], icon: .init(systemImageName: "clock"))
        let missed = UNNotificationAction(identifier: "missed", title: "No voy: sumar falta", options: [.destructive],
                                          icon: .init(systemImageName: "person.badge.minus"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "task", actions: [done, later], intentIdentifiers: []),
            UNNotificationCategory(identifier: "class", actions: [missed], intentIdentifiers: []),
        ])
    }

    static func refresh() {
        let school = SchoolStore.shared
        let pending = TaskStore.shared.tasks.filter { !$0.done }
        let due = pending.map { DueItem(id: $0.id, title: $0.title, course: $0.course, due: $0.due) }
        replace("task-", with: AlertSettings.tasks ? taskAlerts(pending) : [], limit: 24)
        replace("exam-", with: school.examReminders ? Plan.examAlerts(school.data.exams) : [], limit: 10)
        replace("class-", with: AlertSettings.classes ? Plan.classAlerts(school.data, from: .now, lead: AlertSettings.lead) : [], limit: 20)
        replace("night-", with: AlertSettings.night ? Plan.nightAlerts(school.data, due, from: .now) : [], limit: 7)
    }

    private static func taskAlerts(_ tasks: [TaskItem]) -> [PendingAlert] {
        tasks.flatMap { task -> [PendingAlert] in
            guard let due = task.due else { return [] }
            return [(86400.0, "Se entrega mañana"), (7200.0, "Faltan 2 horas")].map { before, label in
                PendingAlert(id: "task-\(task.id)-\(Int(before))", date: due.addingTimeInterval(-before), title: label,
                             body: task.course.isEmpty ? task.title : "\(task.title)\n\(task.course)",
                             category: "task", target: task.id)
            }
        }
    }

    static func cancelSnooze(_ task: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["snooze-\(task)"])
    }

    fileprivate static func handle(_ action: String, target: String, title: String, body: String) async {
        switch action {
        case "done":
            await AppActions.finishTask?(target)
        case "later":
            let content = UNMutableNotificationContent()
            content.title = "Sigue pendiente"
            content.body = body
            content.sound = .default
            content.categoryIdentifier = "task"
            content.userInfo = ["target": target]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false)
            try? await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: "snooze-\(target)", content: content, trigger: trigger))
        case "missed":
            SchoolStore.shared.update { data in
                if let index = data.absences.firstIndex(where: { $0.subject == target }) { data.absences[index].count += 1 }
            }
        default:
            break
        }
    }

    private static func replace(_ prefix: String, with alerts: [PendingAlert], limit: Int) {
        let future = alerts.filter { $0.date > Date.now.addingTimeInterval(5) }
        let next = Array(future.sorted { $0.date < $1.date }.prefix(limit))
        let requests = next.map { alert in
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = .default
            content.threadIdentifier = prefix
            content.categoryIdentifier = alert.category
            content.userInfo = ["target": alert.target]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, alert.date.timeIntervalSinceNow), repeats: false)
            return UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger)
        }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard !requests.isEmpty else { return }
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard granted else { return }
                for request in requests { center.add(request) }
            }
        }
    }
}

private final class AlertDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let content = response.notification.request.content
        let target = content.userInfo["target"] as? String ?? ""
        await Alerts.handle(action, target: target, title: content.title, body: content.body)
    }
}

struct AlertSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SchoolStore.self) private var school
    @AppStorage("alerts.live") private var live = true
    @AppStorage("alerts.classes") private var classes = true
    @AppStorage("alerts.lead") private var lead = 10
    @AppStorage("alerts.night") private var night = true
    @AppStorage("alerts.tasks") private var tasks = true

    var body: some View {
        @Bindable var school = school
        NavigationStack {
            Form {
                Section {
                    Toggle("Clase en pantalla bloqueada", isOn: $live)
                } footer: {
                    Text("Se programan las próximas 5 clases cada vez que abres Uranio.")
                }
                Section {
                    Toggle("Antes de clase", isOn: $classes)
                    if classes {
                        Picker("Anticipación", selection: $lead) {
                            ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
                        }
                    }
                } footer: {
                    Text("Con el salón y las faltas que te quedan. Entre clases seguidas solo avisa si cambias de salón.")
                }
                Section {
                    Toggle("Lo de mañana, a las 20:30", isOn: $night)
                    Toggle("Entregas: 1 día y 2 horas antes", isOn: $tasks)
                    Toggle("Exámenes: 7, 3 y 1 días antes", isOn: $school.examReminders)
                }
            }
            .backdropList()
            .navigationTitle("Avisos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { dismiss() } }
            .onChange(of: [live, classes, night, tasks]) { apply() }
            .onChange(of: lead) { apply() }
        }
    }

    private func apply() {
        Alerts.refresh()
        Task { await LiveClass.refresh() }
    }
}
