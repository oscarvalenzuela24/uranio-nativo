import SwiftUI

private struct TaskSection: Identifiable {
    let id: String
    let items: [TaskItem]
}

struct TasksView: View {
    @Environment(TaskStore.self) private var store
    @State private var adding = false
    @State private var showDone = false

    private var sections: [TaskSection] {
        let now = Date.now
        let pending = store.tasks.filter { !$0.done }
        let upcoming = pending.filter { ($0.due ?? .distantPast) >= now }
        var result = [
            TaskSection(id: "Atrasadas", items: pending.filter { ($0.due ?? .distantFuture) < now }),
            TaskSection(id: "Hoy", items: upcoming.filter { Calendar.current.isDateInToday($0.due ?? .distantPast) }),
            TaskSection(id: "Próximas", items: upcoming.filter { !Calendar.current.isDateInToday($0.due ?? .distantPast) }),
            TaskSection(id: "Sin fecha", items: pending.filter { $0.due == nil }),
        ]
        if showDone { result.append(TaskSection(id: "Entregadas", items: store.tasks.filter(\.done))) }
        return result.filter { !$0.items.isEmpty }
    }

    var body: some View {
        NavigationStack {
            List {
                if let message = store.message {
                    Text(message).foregroundStyle(.red)
                }
                if !store.signedIn {
                    Button("Conectar Google Classroom", systemImage: "person.crop.circle.badge.plus") {
                        Task { await store.signIn() }
                    }
                }
                ForEach(sections) { section in
                    Section(section.id) {
                        ForEach(section.items) { task in
                            row(task)
                        }
                    }
                }
            }
            .navigationTitle("Tareas")
            .refreshable { await store.refresh() }
            .toolbar {
                if store.busy { ToolbarItem(placement: .topBarLeading) { ProgressView() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu("Opciones", systemImage: "ellipsis.circle") {
                        Toggle("Ver entregadas", isOn: $showDone)
                        if store.signedIn {
                            Button("Cerrar sesión de Google", role: .destructive) { store.signOut() }
                        }
                    }
                    Button("Nueva tarea", systemImage: "plus") { adding = true }
                }
            }
            .sheet(isPresented: $adding) { AddTaskView() }
        }
    }

    private func row(_ task: TaskItem) -> some View {
        HStack(spacing: 12) {
            Button {
                store.toggle(task)
            } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle").font(.title3)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                if let link = task.link {
                    Link(task.title, destination: link).foregroundStyle(.primary)
                } else {
                    Text(task.title)
                }
                if !task.course.isEmpty {
                    Text(task.course).font(.caption).foregroundStyle(.secondary)
                }
                if let due = task.due {
                    Text(due.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(!task.done && due < .now ? Color.red : Color.secondary)
                }
            }
        }
        .swipeActions {
            if task.manual {
                Button("Borrar", role: .destructive) { store.delete(task) }
            }
        }
    }
}

private struct AddTaskView: View {
    @Environment(TaskStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var course = ""
    @State private var hasDue = true
    @State private var due = Date.now.addingTimeInterval(86400)

    var body: some View {
        NavigationStack {
            Form {
                TextField("Título", text: $title)
                TextField("Materia", text: $course)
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
    }
}
