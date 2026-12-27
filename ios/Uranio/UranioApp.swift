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

struct RootView: View {
    @Environment(TaskStore.self) private var tasks
    @Environment(AgendaStore.self) private var agenda
    @Environment(PCClient.self) private var pc
    @Environment(SchoolStore.self) private var school
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView {
            Tab("Inicio", systemImage: "sparkles") { HomeView() }
            Tab("Tareas", systemImage: "checklist") { TasksView() }
            Tab("Escuela", systemImage: "graduationcap") { SchoolView() }
            Tab("Agenda", systemImage: "calendar") { AgendaView() }
            Tab("Compartir", systemImage: "square.and.arrow.up.on.square") { ShareView() }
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

struct ShareView: View {
    @Namespace private var zoom

    var body: some View {
        NavigationStack {
            ZStack {
                Aurora()
                ScrollView {
                    VStack(spacing: 14) {
                        NavigationLink { PhotosView().navigationTransition(.zoom(sourceID: "fotos", in: zoom)) } label: {
                            tile("Fotos", "Manda fotos y videos a tu PC", "photo.stack.fill", .pink)
                                .matchedTransitionSource(id: "fotos", in: zoom)
                                .appear(0)
                        }
                        NavigationLink { FilesView().navigationTransition(.zoom(sourceID: "archivos", in: zoom)) } label: {
                            tile("Archivos", "Enviar y recibir", "folder.fill", .blue)
                                .matchedTransitionSource(id: "archivos", in: zoom)
                                .appear(0.08)
                        }
                        NavigationLink { PCView().navigationTransition(.zoom(sourceID: "pc", in: zoom)) } label: {
                            tile("Tu PC", "Vincular con QR", "desktopcomputer", .cyan)
                                .matchedTransitionSource(id: "pc", in: zoom)
                                .appear(0.16)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                }
            }
            .navigationTitle("Compartir")
        }
    }

    private func tile(_ title: String, _ detail: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 18) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(color.gradient).frame(width: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.bold())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }
        .frame(minHeight: 110)
        .card(color, touch: true)
    }
}
