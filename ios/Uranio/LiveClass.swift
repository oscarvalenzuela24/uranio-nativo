import ActivityKit
import Foundation

/// Mantiene programadas las Live Activities de las próximas clases.
@MainActor
enum LiveClass {
    /// iOS cuenta también las programadas en su tope de actividades por app.
    private static let limit = 5
    private static let shownKey = "live.shown"
    private static var last: Task<Void, Never>?

    static func refresh() async {
        // En fila: dos a la vez programarían la misma clase dos veces.
        let previous = last
        let task = Task {
            await previous?.value
            await run()
        }
        last = task
        await task.value
    }

    private static func run() async {
        let now = Date.now
        let school = SchoolStore.shared.data
        let enabled = AlertSettings.live && ActivityAuthorizationInfo().areActivitiesEnabled
        var wanted: [Lesson] = []
        if enabled { wanted = Array(Plan.lessons(school.blocks, school.exams, from: now, days: 4).prefix(limit)) }

        for activity in Activity<ClassAttributes>.activities {
            let state = activity.content.state
            if let index = wanted.firstIndex(of: state), activity.activityState != .dismissed, activity.activityState != .ended {
                wanted.remove(at: index)
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }

        // La clase en curso que ya quitaste de la pantalla no vuelve a salir.
        var shown = Set(UserDefaults.standard.stringArray(forKey: shownKey) ?? [])
        if !enabled { shown = [] }
        for lesson in wanted {
            let content = ActivityContent(state: lesson, staleDate: lesson.end)
            do {
                if lesson.start <= now {
                    if shown.contains(key(lesson)) { continue }
                    _ = try Activity.request(attributes: ClassAttributes(), content: content, pushType: nil)
                } else {
                    let place = lesson.room.isEmpty ? Plan.clock(lesson.end) : "Salón \(lesson.room)"
                    let alert = AlertConfiguration(title: "\(lesson.subject)", body: "\(place)", sound: .default)
                    _ = try Activity.request(attributes: ClassAttributes(), content: content, pushType: nil,
                                             style: .standard, alertConfiguration: alert, start: lesson.start)
                }
                shown.insert(key(lesson))
            } catch {
                break
            }
        }
        UserDefaults.standard.set(shown.filter { recent($0, now) }, forKey: shownKey)
    }

    private static func key(_ lesson: Lesson) -> String {
        "\(Int(lesson.start.timeIntervalSince1970))|\(lesson.subject)|\(lesson.room)"
    }

    private static func recent(_ key: String, _ now: Date) -> Bool {
        let start = Double(key.split(separator: "|").first ?? "") ?? 0
        return start > now.timeIntervalSince1970 - 86400
    }
}
