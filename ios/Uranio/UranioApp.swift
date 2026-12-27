import SwiftUI

@main
struct UranioApp: App {
    @State private var tasks = TaskStore()
    @State private var agenda = AgendaStore()
    @State private var pc = PCClient()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(tasks)
                .environment(agenda)
                .environment(pc)
        }
    }
}

struct RootView: View {
    @Environment(TaskStore.self) private var tasks
    @Environment(AgendaStore.self) private var agenda
    @Environment(PCClient.self) private var pc
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView {
            TasksView().tabItem { Label("Tareas", systemImage: "checklist") }
            AgendaView().tabItem { Label("Agenda", systemImage: "calendar") }
            PhotosView().tabItem { Label("Fotos", systemImage: "photo.on.rectangle") }
            FilesView().tabItem { Label("Archivos", systemImage: "folder") }
            PCView().tabItem { Label("PC", systemImage: "desktopcomputer") }
        }
        // iOS limita el segundo plano: se sincroniza cada vez que abres la app.
        .onChange(of: phase, initial: true) { _, phase in
            guard phase == .active else { return }
            Task {
                await tasks.refresh()
                await agenda.load(ask: false)
                await pc.sync(tasks: tasks.tasks, agenda: agenda)
            }
        }
    }
}
