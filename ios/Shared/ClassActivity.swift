import ActivityKit
import AppIntents
import Foundation

/// La Live Activity de la clase: cada una lleva todo lo suyo, porque sin servidor no se puede cambiar desde fuera.
struct ClassAttributes: ActivityAttributes {
    typealias ContentState = Lesson
}

/// Los botones de widgets y Live Activity se ejecutan en el proceso de la app, que pone aquí qué hacer.
@MainActor
enum AppActions {
    static var finishTask: (@MainActor (String) async -> Void)?
    static var refreshClasses: (@MainActor () async -> Void)?
}

struct FinishTaskIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Marcar tarea como hecha"
    static let isDiscoverable = false

    @Parameter(title: "Tarea") var task: String

    init() {}
    init(task: String) { self.task = task }

    @MainActor func perform() async throws -> some IntentResult {
        await AppActions.finishTask?(task)
        return .result()
    }
}

struct NextClassIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pasar a la siguiente clase"
    static let isDiscoverable = false

    init() {}

    @MainActor func perform() async throws -> some IntentResult {
        await AppActions.refreshClasses?()
        return .result()
    }
}
