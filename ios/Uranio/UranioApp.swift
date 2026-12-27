import SwiftUI

@main
struct UranioApp: App {
    @State private var tasks = TaskStore()
    @State private var agenda = AgendaStore()
    @State private var pc = PCClient()
    @State private var school = SchoolStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(tasks)
                .environment(agenda)
                .environment(pc)
                .environment(school)
        }
    }
}

struct RootView: View {
    @Environment(TaskStore.self) private var tasks
    @Environment(AgendaStore.self) private var agenda
    @Environment(PCClient.self) private var pc
    @Environment(SchoolStore.self) private var school
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView {
            TasksView().tabItem { Label("Tareas", systemImage: "checklist") }
            SchoolView().tabItem { Label("Escuela", systemImage: "graduationcap") }
            AgendaView().tabItem { Label("Agenda", systemImage: "calendar") }
            ShareView().tabItem { Label("Compartir", systemImage: "square.and.arrow.up.on.square") }
            PCView().tabItem { Label("PC", systemImage: "desktopcomputer") }
        }
        // iOS limita el segundo plano: se sincroniza cada vez que abres la app.
        .onChange(of: phase, initial: true) { _, phase in
            guard phase == .active else { return }
            Task {
                Legacy.migrateIfNeeded(school: school, tasks: tasks)
                await tasks.refresh()
                await agenda.load(ask: false)
                await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data)
            }
        }
    }
}

struct ShareView: View {
    var body: some View {
        NavigationStack {
            List {
                NavigationLink { PhotosView() } label: { Label("Fotos", systemImage: "photo.on.rectangle") }
                NavigationLink { FilesView() } label: { Label("Archivos", systemImage: "folder") }
            }
            .navigationTitle("Compartir")
        }
    }
}
