import SwiftUI
import UniformTypeIdentifiers

struct SchoolView: View {
    @Environment(SchoolStore.self) private var school
    @Environment(TaskStore.self) private var tasks
    @State private var confirming = false
    @State private var importing = false
    @State private var message = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        LiveClassView(now: context.date)
                    }
                }
                Section {
                    NavigationLink { ScheduleView() } label: { Label("Horario", systemImage: "calendar.day.timeline.left") }
                    NavigationLink { GradesView() } label: { Label("Calificaciones", systemImage: "percent") }
                    NavigationLink { AbsencesView() } label: { Label("Asistencia", systemImage: "person.badge.clock") }
                    NavigationLink { ExamsView() } label: { Label("Exámenes", systemImage: "graduationcap") }
                }
                Section {
                    Button("Importar respaldo de la Uranio anterior", systemImage: "square.and.arrow.down") {
                        confirming = true
                    }
                } footer: {
                    Text(message)
                }
            }
            .navigationTitle("Escuela")
            .confirmationDialog("Sustituye el horario, las notas, las faltas y los exámenes de esta app.",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Elegir archivo JSON") { importing = true }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result { restore(url) }
            }
        }
    }

    private func restore(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let legacy = try Legacy.read(backup: Data(contentsOf: url))
            school.update { $0 = legacy.school }
            tasks.adopt(legacy.manualTasks, done: legacy.doneIDs)
            message = "Respaldo importado."
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct LiveClassView: View {
    @Environment(SchoolStore.self) var school
    let now: Date

    var body: some View {
        let exams = school.data.exams(on: now)
        let parts = Calendar.current.dateComponents([.weekday, .hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let today = school.data.blocks(on: (parts.weekday ?? 1) - 1)
        let current = today.first { ClassBlock.minutes($0.start) <= minute && minute < ClassBlock.minutes($0.end) }
        let next = today.first { !$0.isBreak && ClassBlock.minutes($0.start) > minute }

        VStack(alignment: .leading, spacing: 4) {
            if !exams.isEmpty {
                Text("Hoy hay examen").font(.headline)
                ForEach(exams) { exam in
                    Text("\(exam.time) · \(exam.subject)")
                }
            } else if let current {
                Text(current.isBreak ? "Receso" : current.subject).font(.headline)
                Text("Quedan \(ClassBlock.minutes(current.end) - minute) min \(current.room)")
                    .foregroundStyle(.secondary)
            } else {
                Text("Sin clase ahora").font(.headline)
            }
            if exams.isEmpty, let next {
                Text("Sigue: \(next.subject) a las \(next.start)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Horario

private struct ScheduleView: View {
    @Environment(SchoolStore.self) private var school
    @State private var day = max(1, min(5, Calendar.current.component(.weekday, from: .now) - 1))
    @State private var pasting = false
    @State private var editing: ClassBlock?
    @State private var room = ""

    /// La próxima fecha (hoy incluido) que cae en el día elegido.
    private var date: Date {
        let today = Calendar.current.component(.weekday, from: .now) - 1
        return Calendar.current.date(byAdding: .day, value: (day - today + 7) % 7, to: .now) ?? .now
    }

    var body: some View {
        List {
            Picker("Día", selection: $day) {
                ForEach(Array(["Lun", "Mar", "Mié", "Jue", "Vie"].enumerated()), id: \.offset) { index, name in
                    Text(name).tag(index + 1)
                }
            }
            .pickerStyle(.segmented)

            if school.data.exams(on: date).isEmpty {
                ForEach(school.data.blocks(on: day)) { block in
                    row(block)
                }
            } else {
                Section("Día de examen: no hay horario regular") {
                    ForEach(school.data.exams(on: date)) { exam in
                        Text("\(exam.time) · \(exam.subject)")
                    }
                }
            }
        }
        .navigationTitle("Horario")
        .toolbar {
            Button("Pegar horario", systemImage: "doc.on.clipboard") { pasting = true }
        }
        .sheet(isPresented: $pasting) { PasteScheduleView() }
        .alert("Salón", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("A-101", text: $room)
            Button("Guardar") { saveRoom() }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private func row(_ block: ClassBlock) -> some View {
        Button {
            guard !block.isBreak else { return }
            room = block.room
            editing = block
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Text("\(block.start)\n\(block.end)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                VStack(alignment: .leading) {
                    Text(block.isBreak ? "Receso" : block.subject)
                        .foregroundStyle(block.isBreak ? Color.secondary : Color.primary)
                    let detail = [block.teacher, block.room].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func saveRoom() {
        guard let id = editing?.id else { return }
        let value = room.trimmingCharacters(in: .whitespaces)
        school.update { data in
            if let index = data.blocks.firstIndex(where: { $0.id == id }) { data.blocks[index].room = value }
        }
    }
}

private struct PasteScheduleView: View {
    @Environment(SchoolStore.self) private var school
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        let parsed = ScheduleParser.parse(text)
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text).frame(minHeight: 220).font(.callout.monospaced())
                } footer: {
                    Text("Un día por línea y debajo sus clases:\nLunes\n7:00 - 7:50 Matemáticas - Prof. Pérez\n9:30 - 10:00 RECESO")
                }
                if !text.isEmpty {
                    Section("\(parsed.blocks.count) bloques reconocidos") {
                        ForEach(Array(parsed.warnings.prefix(8).enumerated()), id: \.offset) { _, warning in
                            Text(warning).foregroundStyle(.orange)
                        }
                    }
                }
            }
            .navigationTitle("Pegar horario")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Reemplazar") {
                        school.update {
                            $0.blocks = parsed.blocks
                            $0.addSubjectsFromSchedule()
                        }
                        dismiss()
                    }
                    .disabled(parsed.blocks.isEmpty)
                }
            }
        }
    }
}
