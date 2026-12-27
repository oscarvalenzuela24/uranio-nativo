import SwiftUI
import WidgetKit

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
        .tabViewBottomAccessory { NowAccessory() }
        // El QR abre `uranio://pair`; siempre se pide confirmación antes de mandar nada.
        .onOpenURL { url in pc.pending = Pairing(url: url) }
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
                await tasks.refresh()
                await agenda.load(ask: false)
                await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data)
            }
        }
        .onChange(of: tasks.tasks) { publish() }
        .onChange(of: school.data, initial: true) { publish() }
    }

    /// Deja a los widgets lo último y les pide redibujarse.
    private func publish() {
        let due = tasks.tasks.filter { !$0.done }.prefix(12)
            .map { DueItem(id: $0.id, title: $0.title, course: $0.course, due: $0.due) }
        Snapshot(blocks: school.data.blocks, exams: school.data.upcomingExams, tasks: Array(due)).save()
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
                Aurora()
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
        .card(.cyan)
    }
}
