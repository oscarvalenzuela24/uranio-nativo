import SwiftUI

private enum TaskFilter: String, CaseIterable, Identifiable {
    case pending = "Pendientes"
    case today = "Hoy"
    case week = "Semana"
    case done = "Entregadas"
    var id: String { rawValue }

    func includes(_ task: TaskItem) -> Bool {
        switch self {
        case .pending: return !task.done
        case .today: return !task.done && task.due.map { Calendar.current.isDateInToday($0) } == true
        case .week: return !task.done && task.due.map { $0 < Date.now.addingTimeInterval(7 * 86400) } == true
        case .done: return task.done
        }
    }
}

struct TasksView: View {
    @Environment(TaskStore.self) private var store
    @State private var adding = false
    @State private var filter = TaskFilter.pending
    @State private var search = ""
    @State private var burst = 0

    private var visible: [TaskItem] {
        let found = store.tasks.filter { filter.includes($0) }
        if search.isEmpty { return found }
        return found.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.course.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                progress.plain()
                chips.plain()
                if let message = store.message {
                    Text(message).foregroundStyle(.red).card(.red).plain()
                }
                if !store.signedIn {
                    Button("Conectar Google Classroom", systemImage: "person.crop.circle.badge.plus") {
                        Task { await store.signIn() }
                    }
                    .buttonStyle(.glassProminent)
                    .plain()
                }
                ForEach(visible) { task in
                    row(task).plain()
                }
                if visible.isEmpty {
                    ContentUnavailableView("Nada por aquí", systemImage: "checkmark.seal", description: Text("Disfruta el respiro."))
                        .plain()
                }
            }
            .listStyle(.plain)
            .auroraList()
            .overlay { Confetti(burst: burst) }
            .navigationTitle("Tareas")
            .searchable(text: $search, prompt: "Buscar")
            .refreshable { await store.refresh() }
            .toolbar {
                if store.busy { ToolbarItem(placement: .topBarLeading) { ProgressView() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if store.signedIn {
                        Menu("Opciones", systemImage: "ellipsis") {
                            Button("Cerrar sesión de Google", role: .destructive) { store.signOut() }
                        }
                    }
                    Button("Nueva tarea", systemImage: "plus") { adding = true }
                }
            }
            .sheet(isPresented: $adding) { AddTaskView() }
            .sensoryFeedback(.success, trigger: burst)
        }
    }

    /// Cuánto llevas entregado de lo que tiene fecha cerca.
    private var progress: some View {
        let limit = Date.now.addingTimeInterval(7 * 86400)
        let from = Date.now.addingTimeInterval(-7 * 86400)
        let week = store.tasks.filter { task in task.due.map { $0 > from && $0 < limit } == true }
        let done = week.filter(\.done).count
        let ratio = week.isEmpty ? 0 : Double(done) / Double(week.count)
        return HStack(spacing: 18) {
            Ring(progress: ratio, color: .green, size: 86) {
                Text("\(Int(ratio * 100))%").font(.system(.headline, design: .rounded, weight: .heavy))
                    .contentTransition(.numericText())
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Esta semana").font(.title3.weight(.heavy)).fontWidth(.expanded)
                Text("\(done) de \(week.count) entregadas").font(.subheadline).foregroundStyle(.secondary)
                Text("Desliza una tarea a la derecha para completarla").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .card(.green, touch: true)
    }

    private func finish(_ task: TaskItem) {
        if !task.done { burst += 1 }
        withAnimation(.spring) { store.toggle(task) }
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(TaskFilter.allCases) { item in
                    Button(item.rawValue) { withAnimation(.spring) { filter = item } }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(filter == item ? Glass.regular.tint(.blue) : Glass.regular, in: .capsule)
                        .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func row(_ task: TaskItem) -> some View {
        let color = Theme.color(task.course)
        return HStack(spacing: 14) {
            Button {
                finish(task)
            } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(color)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) {
                if let link = task.link {
                    Link(destination: link) { Text(task.title).multilineTextAlignment(.leading) }
                        .foregroundStyle(.primary)
                        .font(.headline)
                } else {
                    Text(task.title).font(.headline)
                }
                Text(task.course.isEmpty ? "Personal" : task.course)
                    .font(.caption).foregroundStyle(.secondary)
                if let due = task.due {
                    HStack {
                        DuePill(due: due, done: task.done)
                        Text(due.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .card(color, touch: true)
        .scrollPop()
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(task.done ? "Reabrir" : "Hecha", systemImage: task.done ? "arrow.uturn.left" : "checkmark") { finish(task) }
                .tint(.green)
        }
        .swipeActions {
            if task.manual {
                Button("Borrar", role: .destructive) { store.delete(task) }
            }
        }
    }
}

private extension View {
    /// Fila de lista sin fondo ni separadores, para las tarjetas.
    func plain() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }
}

struct AddTaskView: View {
    @Environment(TaskStore.self) private var store
    @Environment(SchoolStore.self) private var school
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var course = ""
    @State private var hasDue = true
    @State private var due = Date.now.addingTimeInterval(86400)

    var body: some View {
        NavigationStack {
            Form {
                TextField("¿Qué hay que hacer?", text: $title, axis: .vertical)
                TextField("Materia", text: $course)
                if !school.data.subjects.isEmpty {
                    Menu("Elegir del horario") {
                        ForEach(school.data.subjects, id: \.self) { name in
                            Button(name) { course = name }
                        }
                    }
                }
                Toggle("Tiene fecha límite", isOn: $hasDue)
                if hasDue { DatePicker("Entrega", selection: $due) }
            }
            .navigationTitle("Nueva tarea")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        store.add(title: title, course: course, due: hasDue ? due : nil)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
