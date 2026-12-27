import SwiftUI
import WidgetKit

@main
struct UranioApp: App {
    @State private var tasks = TaskStore.shared
    @State private var agenda = AgendaStore.shared
    @State private var pc = PCClient()
    @State private var school = SchoolStore.shared

    /// Corre también cuando iOS abre la app en segundo plano por un botón de un widget o de un aviso.
    init() {
        AppActions.finishTask = { id in
            TaskStore.shared.finish(id)
            Publisher.publish()
        }
        AppActions.refreshClasses = { await LiveClass.refresh() }
        Alerts.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(tasks)
                .environment(agenda)
                .environment(pc)
                .environment(school)
                .preferredColorScheme(.dark)
        }
    }
}

enum AppTab: Hashable { case home, tasks, school, agenda, share }

struct RootView: View {
    @State private var tab = AppTab.home
    @Environment(TaskStore.self) private var tasks
    @Environment(AgendaStore.self) private var agenda
    @Environment(PCClient.self) private var pc
    @Environment(SchoolStore.self) private var school
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $tab) {
            Tab("Inicio", systemImage: "sparkles", value: AppTab.home) { HomeView { tab = $0 } }
            Tab("Tareas", systemImage: "checklist", value: AppTab.tasks) { TasksView() }
            Tab("Escuela", systemImage: "graduationcap", value: AppTab.school) { SchoolView() }
            Tab("Agenda", systemImage: "calendar", value: AppTab.agenda) { AgendaView() }
            Tab("Compartir", systemImage: "square.and.arrow.up.on.square", value: AppTab.share) { ShareView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory { NowAccessory(home: tab == .home) }
        // El QR abre `uranio://pair`; siempre se pide confirmación antes de mandar nada.
        .onOpenURL { url in
            let tabs: [String: AppTab] = ["inicio": .home, "tareas": .tasks, "escuela": .school, "agenda": .agenda]
            if let target = tabs[url.host() ?? ""] { tab = target } else { pc.pending = Pairing(url: url) }
        }
        .alert("Vincular con tu PC", isPresented: Binding(get: { pc.pending != nil }, set: { if !$0 { pc.pending = nil } }),
               presenting: pc.pending) { pairing in
            Button("Vincular") {
                pc.pair(pairing)
                Task {
                    await agenda.load(ask: true)
                    await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data)
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { pairing in
            Text("La app enviará tus datos a \(pairing.address). Acepta solo si es tu PC.")
        }
        // iOS limita el segundo plano: se sincroniza cada vez que abres la app.
        .onChange(of: phase, initial: true) { _, phase in
            guard phase == .active else { return }
            Task {
                Legacy.migrateIfNeeded(school: school, tasks: tasks)
                Alerts.refresh()
                await LiveClass.refresh()
                await tasks.refresh()
                await agenda.load(ask: false)
                await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data)
            }
        }
        .onChange(of: tasks.tasks) { Publisher.publish() }
        .onChange(of: agenda.events) { Publisher.publish() }
        .onChange(of: school.data, initial: true) { _, _ in
            Publisher.publish()
            Task { await LiveClass.refresh() }
        }
    }
}

/// Deja a los widgets lo último y les pide redibujarse.
@MainActor
enum Publisher {
    static func publish() {
        let school = SchoolStore.shared.data
        let due = TaskStore.shared.tasks.filter { !$0.done }
            .sorted { ($0.urgency() == .stale ? 1 : 0) < ($1.urgency() == .stale ? 1 : 0) }
            .prefix(20)
            .map { DueItem(id: $0.id, title: $0.title, course: $0.course, due: $0.due) }
        let limit = Date.now.addingTimeInterval(3 * 86400)
        let events = AgendaStore.shared.events.filter { $0.start < limit }.prefix(30)
            .map { EventBrief(title: $0.shortTitle, start: $0.start, end: $0.end, allDay: $0.allDay, tag: $0.calendar) }
        // La agenda tarda en leerse al abrir la app; mientras, vale la última.
        let known = AgendaStore.shared.canReadEvents && events.isEmpty ? Snapshot.load()?.events : Array(events)
        Snapshot(blocks: school.blocks, exams: school.upcomingExams, tasks: Array(due), events: known).save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Un solo sitio para mandar y recibir; vincular la PC queda en una hoja.
struct ShareView: View {
    @Environment(PCClient.self) private var pc
    @Environment(TaskStore.self) private var tasks
    @Environment(AgendaStore.self) private var agenda
    @Environment(SchoolStore.self) private var school
    @State private var linking = false
    @State private var refresh = 0

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    VStack(spacing: 14) {
                        computer
                        if pc.isPaired {
                            SectionTitle(text: "Enviar a la PC")
                            PhotosView()
                            FilesView(refresh: refresh)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 30)
                }
                .refreshable { refresh += 1 }
            }
            .navigationTitle("Compartir")
            .sheet(isPresented: $linking) { NavigationStack { PCView() } }
        }
    }

    private var computer: some View {
        HStack(spacing: 14) {
            Image(systemName: pc.isPaired ? "desktopcomputer" : "qrcode.viewfinder").font(.title2).foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 2) {
                Text(pc.isPaired ? "Tu PC" : "Vincula tu PC").font(.headline)
                Text(pc.isPaired ? (pc.status.isEmpty ? "Vinculada" : pc.status) : "Escanea el QR de Uranio en tu PC")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if pc.isPaired {
                Button("Sincronizar", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                Button("Vinculación", systemImage: "ellipsis") { linking = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
            } else {
                Button("Vincular") { linking = true }
                    .buttonStyle(.glassProminent)
            }
        }
        .card()
    }
}
