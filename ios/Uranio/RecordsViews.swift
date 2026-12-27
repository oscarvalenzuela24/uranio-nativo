import Charts
import SwiftUI

// MARK: - Calificaciones

struct GradesView: View {
    @Environment(SchoolStore.self) private var school
    @State private var adding = false
    @State private var name = ""

    var body: some View {
        ZStack {
            Aurora()
            ScrollView {
                comparison
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
                    ForEach(school.data.grades) { course in
                        NavigationLink {
                            CourseView(id: course.id)
                        } label: {
                            tile(course)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Borrar materia", role: .destructive) {
                                school.update { $0.grades.removeAll { $0.id == course.id } }
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
        .navigationTitle("Calificaciones")
        .toolbar { Button("Agregar materia", systemImage: "plus") { adding = true } }
        .alert("Nueva materia", isPresented: $adding) {
            TextField("Nombre", text: $name)
            Button("Agregar") {
                let subject = name.trimmingCharacters(in: .whitespaces)
                if !subject.isEmpty { school.update { $0.grades.append(CourseGrade(subject: subject)) } }
                name = ""
            }
            Button("Cancelar", role: .cancel) { name = "" }
        }
    }

    @ViewBuilder private var comparison: some View {
        let graded = school.data.grades.filter { $0.average != nil }
        if !graded.isEmpty {
            Chart(graded) { course in
                BarMark(x: .value("Promedio", course.average ?? 0), y: .value("Materia", course.subject))
                    .foregroundStyle(Theme.color(course.subject).gradient)
                    .cornerRadius(8)
                    .annotation(position: .trailing) {
                        Text(String(format: "%.0f", course.average ?? 0)).font(.caption.bold())
                    }
                RuleMark(x: .value("Meta", course.goal))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .chartXScale(domain: 0...110)
            .chartXAxis(.hidden)
            .frame(height: CGFloat(graded.count) * 44)
            .card()
            .padding([.horizontal, .bottom])
        }
    }

    private func tile(_ course: CourseGrade) -> some View {
        let color = Theme.color(course.subject)
        return VStack(spacing: 10) {
            Ring(progress: (course.average ?? 0) / 100, color: color) {
                Text(course.average.map { String(format: "%.0f", $0) } ?? "—").font(.title2.bold())
            }
            Text(course.subject).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity)
        .card(color, touch: true)
        .scrollPop()
    }
}

private struct CourseView: View {
    @Environment(SchoolStore.self) var school
    let id: String
    @State var editing: GradePart?

    var body: some View {
        if let course = school.data.grades.first(where: { $0.id == id }) {
            List {
                Section {
                    Stepper("Meta: \(Int(course.goal))", value: goal(course), in: 0...100)
                    Text(course.outlook)
                    if let average = course.average {
                        LabeledContent("Promedio actual", value: String(format: "%.1f", average))
                    }
                }
                if course.pending > 0 {
                    Section("Simulador") { Simulator(course: course) }
                }
                Section("Rubros (\(Int(course.defined)) %)") {
                    ForEach(course.parts) { part in
                        Button {
                            editing = part
                        } label: {
                            HStack {
                                Text("\(part.name) · \(Int(part.weight)) %")
                                Spacer()
                                Text(part.grade.map { String(format: "%.1f", $0) } ?? "Pendiente")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    .onDelete { offsets in change { $0.parts.remove(atOffsets: offsets) } }
                    Button("Agregar rubro", systemImage: "plus") {
                        editing = GradePart(name: "", weight: max(0, min(20, 100 - course.defined)))
                    }
                    .disabled(course.defined >= 100)
                }
            }
            .auroraList()
            .navigationTitle(course.subject)
            .sheet(item: $editing) { part in
                PartEditor(part: part, available: 100 - course.parts.filter { $0.id != part.id }.reduce(0) { $0 + $1.weight }) { saved in
                    change { course in
                        if let index = course.parts.firstIndex(where: { $0.id == saved.id }) {
                            course.parts[index] = saved
                        } else {
                            course.parts.append(saved)
                        }
                    }
                }
            }
        }
    }

    private func change(_ edit: (inout CourseGrade) -> Void) {
        school.update { data in
            if let index = data.grades.firstIndex(where: { $0.id == id }) { edit(&data.grades[index]) }
        }
    }

    private func goal(_ course: CourseGrade) -> Binding<Double> {
        Binding(get: { course.goal }, set: { value in change { $0.goal = value } })
    }
}

/// Mueve la nota de lo que falta y mira cómo queda la final.
private struct Simulator: View {
    let course: CourseGrade
    @State var expected = 80.0

    var body: some View {
        let total = (course.points + expected * course.pending) / 100
        let reached = total >= course.goal - 1e-9
        VStack(spacing: 14) {
            Ring(progress: total / 100, color: reached ? .green : .pink, size: 150) {
                VStack(spacing: 0) {
                    Text(String(format: "%.1f", total))
                        .font(.system(size: 36, weight: .heavy, design: .rounded))
                        .contentTransition(.numericText(value: total))
                    Text(reached ? "llegas" : "no llegas").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Si sacas \(Int(expected)) en lo que falta")
            Slider(value: $expected, in: 0...100, step: 1)
                .tint(reached ? .green : .pink)
        }
        .padding(.vertical, 8)
        .animation(.snappy, value: expected)
        .sensoryFeedback(.success, trigger: reached)
    }
}

private struct PartEditor: View {
    @Environment(\.dismiss) var dismiss
    @State var part: GradePart
    let available: Double
    let save: (GradePart) -> Void

    private var valid: Bool {
        !part.name.trimmingCharacters(in: .whitespaces).isEmpty
            && part.weight > 0 && part.weight <= available + 1e-9
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nombre (Examen, Tareas…)", text: $part.name)
                LabeledContent("Peso %") {
                    TextField("Peso", value: $part.weight, format: .number)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
                Toggle("Ya tengo nota", isOn: Binding(get: { part.grade != nil },
                                                      set: { part.grade = $0 ? 70 : nil }))
                if part.grade != nil {
                    LabeledContent("Nota") {
                        TextField("Nota", value: Binding(get: { part.grade ?? 0 },
                                                         set: { part.grade = min(100, max(0, $0)) }),
                                  format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                }
                if part.weight > available + 1e-9 {
                    Text("Solo queda \(Int(available)) % libre.").foregroundStyle(.red)
                }
            }
            .navigationTitle("Rubro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        save(part)
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
        }
    }
}

// MARK: - Asistencia

struct AbsencesView: View {
    @Environment(SchoolStore.self) private var school
    @State private var adding = false
    @State private var name = ""

    var body: some View {
        ZStack {
            Aurora()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(school.data.absences) { absence in
                        row(absence)
                    }
                }
                .padding(.horizontal)
            }
        }
        .navigationTitle("Asistencia")
        .toolbar { Button("Agregar materia", systemImage: "plus") { adding = true } }
        .sensoryFeedback(.impact, trigger: school.data.absences.reduce(0) { $0 + $1.count })
        .alert("Nueva materia", isPresented: $adding) {
            TextField("Nombre", text: $name)
            Button("Agregar") {
                let subject = name.trimmingCharacters(in: .whitespaces)
                if !subject.isEmpty { school.update { $0.absences.append(Absence(subject: subject)) } }
                name = ""
            }
            Button("Cancelar", role: .cancel) { name = "" }
        }
    }

    private func color(_ absence: Absence) -> Color {
        if absence.used >= 0.8 { return .red }
        if absence.used >= 0.5 { return .orange }
        return .green
    }

    private func row(_ absence: Absence) -> some View {
        HStack(spacing: 14) {
            Ring(progress: absence.used, color: color(absence), size: 62) {
                Text("\(absence.count)").font(.title3.bold()).contentTransition(.numericText())
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(absence.subject).font(.subheadline.weight(.semibold))
                Menu("Límite: \(absence.limit)") {
                    ForEach([4, 6, 8, 10, 12, 15, 18, 20, 25, 30], id: \.self) { value in
                        Button("\(value) faltas") { set(absence, \.limit, value) }
                    }
                    Button("Borrar materia", role: .destructive) {
                        school.update { $0.absences.removeAll { $0.id == absence.id } }
                    }
                }
                .font(.caption)
            }
            Spacer(minLength: 0)
            Button("Quitar falta", systemImage: "minus") { set(absence, \.count, max(0, absence.count - 1)) }
                .labelStyle(.iconOnly).buttonStyle(.glass)
            Button("Sumar falta", systemImage: "plus") { set(absence, \.count, absence.count + 1) }
                .labelStyle(.iconOnly).buttonStyle(.glassProminent).tint(color(absence))
        }
        .card(color(absence), touch: true)
        .scrollPop()
    }

    private func set(_ absence: Absence, _ key: WritableKeyPath<Absence, Int>, _ value: Int) {
        withAnimation(.spring) {
            school.update { data in
                if let index = data.absences.firstIndex(where: { $0.id == absence.id }) {
                    data.absences[index][keyPath: key] = value
                }
            }
        }
    }
}

// MARK: - Exámenes

struct ExamsView: View {
    @Environment(SchoolStore.self) private var school
    @State private var adding = false

    var body: some View {
        @Bindable var school = school
        List {
            Toggle("Avisar la víspera a las 20:30", isOn: $school.examReminders)
            ForEach(school.data.upcomingExams) { exam in
                VStack(alignment: .leading) {
                    Text(exam.subject)
                    Text("\(exam.day?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? exam.date) · \(exam.time)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button("Borrar", role: .destructive) {
                        school.update { $0.exams.removeAll { $0.id == exam.id } }
                    }
                }
            }
        }
        .auroraList()
        .navigationTitle("Exámenes")
        .toolbar { Button("Agregar examen", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) { AddExamView() }
    }
}

struct AddExamView: View {
    @Environment(SchoolStore.self) private var school
    @Environment(\.dismiss) private var dismiss
    @State private var subject = ""
    @State private var date = Date.now.addingTimeInterval(86400)

    var body: some View {
        NavigationStack {
            Form {
                TextField("Materia", text: $subject)
                if !school.data.subjects.isEmpty {
                    Menu("Elegir del horario") {
                        ForEach(school.data.subjects, id: \.self) { name in
                            Button(name) { subject = name }
                        }
                    }
                }
                DatePicker("Fecha y hora", selection: $date)
            }
            .navigationTitle("Nuevo examen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        add()
                        dismiss()
                    }
                    .disabled(subject.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func add() {
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        let exam = Exam(date: Exam.dayKey(date),
                        time: String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0),
                        subject: subject.trimmingCharacters(in: .whitespaces))
        school.update { $0.exams.append(exam) }
    }
}
