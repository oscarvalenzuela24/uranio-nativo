import SwiftUI
import UniformTypeIdentifiers

struct SchoolView: View {
    @Environment(SchoolStore.self) private var school
    @Environment(TaskStore.self) private var tasks
    @State private var confirming = false
    @State private var importing = false
    @State private var pasting = false
    @State private var message = ""
    @Namespace private var zoom

    private var absences: Int { school.data.absences.reduce(0) { $0 + $1.count } }

    var body: some View {
        NavigationStack {
            ZStack {
                Aurora()
                ScrollView {
                    VStack(spacing: 14) {
                        if school.data.blocks.isEmpty {
                            start.appear(0)
                        } else {
                            NowCard().tilt().appear(0)
                        }
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
                            NavigationLink { ScheduleView().navigationTransition(.zoom(sourceID: "horario", in: zoom)) } label: {
                                tile("Horario", "\(school.data.subjects.count) materias", "calendar.day.timeline.left", .blue)
                                    .matchedTransitionSource(id: "horario", in: zoom)
                            }
                            NavigationLink { GradesView().navigationTransition(.zoom(sourceID: "notas", in: zoom)) } label: {
                                tile("Notas", "\(school.data.grades.filter { !$0.parts.isEmpty }.count) con rubros", "chart.bar.fill", .green)
                                    .matchedTransitionSource(id: "notas", in: zoom)
                            }
                            NavigationLink { AbsencesView().navigationTransition(.zoom(sourceID: "faltas", in: zoom)) } label: {
                                tile("Asistencia", "\(absences) faltas", "person.badge.clock", .orange)
                                    .matchedTransitionSource(id: "faltas", in: zoom)
                            }
                            NavigationLink { ExamsView().navigationTransition(.zoom(sourceID: "examenes", in: zoom)) } label: {
                                tile("Exámenes", "\(school.data.upcomingExams.count) próximos", "graduationcap.fill", .pink)
                                    .matchedTransitionSource(id: "examenes", in: zoom)
                            }
                        }
                        .buttonStyle(.plain)

                        if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
                    }
                    .padding(.horizontal)
                }
            }
            .navigationTitle("Escuela")
            .toolbar {
                Menu("Opciones", systemImage: "ellipsis") {
                    Button("Pegar horario", systemImage: "doc.on.clipboard") { pasting = true }
                    Button("Importar respaldo de la Uranio anterior", systemImage: "square.and.arrow.down") {
                        confirming = true
                    }
                }
            }
            .sheet(isPresented: $pasting) { PasteScheduleView() }
            .confirmationDialog("Sustituye el horario, las notas, las faltas y los exámenes de esta app.",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Elegir archivo JSON") { importing = true }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result { restore(url) }
            }
        }
    }

    private var start: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Carga tu horario").font(.headline)
                Text("Pégalo como texto y salen tus clases, faltas y avisos.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Pegar") { pasting = true }.buttonStyle(.glassProminent)
        }
        .card(.blue)
    }

    private func tile(_ title: String, _ detail: String, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.title).foregroundStyle(color.gradient)
            Spacer(minLength: 8)
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .frame(minHeight: 100)
        .card(color, touch: true)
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

// MARK: - Horario

private struct ScheduleView: View {
    @Environment(SchoolStore.self) private var school
    @State private var day = max(1, min(5, Calendar.current.component(.weekday, from: .now) - 1))
    @State private var pasting = false
    @State private var editing: ClassBlock?
    @State private var room = ""

    private static let dayNames: [String] = ["Lun", "Mar", "Mié", "Jue", "Vie"]

    /// La próxima fecha (hoy incluido) que cae en el día elegido.
    private var date: Date {
        let today = Calendar.current.component(.weekday, from: .now) - 1
        return Calendar.current.date(byAdding: .day, value: (day - today + 7) % 7, to: .now) ?? .now
    }

    var body: some View {
        ZStack {
            Aurora()
            ScrollView {
                VStack(spacing: 10) {
                    days
                    let exams = school.data.exams(on: date)
                    if exams.isEmpty {
                        ForEach(school.data.blocks(on: day)) { block in
                            row(block)
                        }
                    } else {
                        ForEach(exams) { exam in
                            Text("Examen \(exam.time) · \(exam.subject)").font(.headline).card(.orange)
                        }
                    }
                }
                .padding(.horizontal)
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

    private var days: some View {
        HStack(spacing: 8) {
            ForEach(1...5, id: \.self) { number in
                Button(Self.dayNames[number - 1]) {
                    withAnimation(.spring) { day = number }
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .glassEffect(day == number ? Glass.regular.tint(.blue) : Glass.regular, in: .capsule)
                .buttonStyle(.plain)
            }
        }
    }

    private func row(_ block: ClassBlock) -> some View {
        let color = block.isBreak ? Color.gray : Theme.color(block.subject)
        let slot = school.data.blocks.current(at: .now)
        let detail = [block.teacher, block.room].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button {
            guard !block.isBreak else { return }
            room = block.room
            editing = block
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .trailing) {
                    Text(block.start).font(.subheadline.weight(.bold))
                    Text(block.end).font(.caption2).foregroundStyle(.secondary)
                }
                .monospacedDigit()
                .frame(width: 46, alignment: .trailing)
                Capsule().fill(color.gradient).frame(width: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(block.isBreak ? "Receso" : block.subject).font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.leading)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if slot?.block.id == block.id { Pill(text: "Ahora", color: .green) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .card(block.isBreak ? nil : color)
        }
        .buttonStyle(.plain)
    }

    private func saveRoom() {
        guard let id = editing?.id else { return }
        let value = room.trimmingCharacters(in: .whitespaces)
        school.update { data in
            if let index = data.blocks.firstIndex(where: { $0.id == id }) { data.blocks[index].room = value }
        }
    }
}

struct PasteScheduleView: View {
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
