import Charts
import SwiftUI

private enum HomeSheet: String, Identifiable {
    case task, exam, schedule, computer
    var id: String { rawValue }
}

private struct DayLoad: Identifiable {
    let date: Date
    let hours: Double
    let due: [String]
    var id: Date { date }
}

struct HomeView: View {
    let go: (AppTab) -> Void
    @Environment(TaskStore.self) private var tasks
    @Environment(SchoolStore.self) private var school
    @Environment(AgendaStore.self) private var agenda
    @Environment(PCClient.self) private var pc
    @State private var sheet: HomeSheet?
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var scrub: Date?
    @State private var burst = 0
    @Namespace private var strip

    init(go: @escaping (AppTab) -> Void) { self.go = go }

    private var pending: [TaskItem] { tasks.tasks.filter { !$0.done } }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        if hour < 12 { return "Buenos días" }
        if hour < 19 { return "Buenas tardes" }
        return "Buenas noches"
    }

    /// El color de la clase en curso tiñe el fondo.
    private var mood: Color? {
        school.data.blocks.current(at: .now).map { Theme.color($0.block.subject) }
    }

    private var load: [DayLoad] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<14).compactMap { offset -> DayLoad? in
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: today) else { return nil }
            let exams = school.data.exams(on: date)
            var due: [String] = exams.map { "Examen: \($0.subject)" }
            var seconds = 0.0
            if exams.isEmpty {
                for slot in school.data.blocks.slots(on: date) where !slot.block.isBreak {
                    seconds += slot.end.timeIntervalSince(slot.start)
                }
            }
            for task in pending {
                if let when = task.due, Calendar.current.isDate(when, inSameDayAs: date) { due.append(task.title) }
            }
            return DayLoad(date: date, hours: seconds / 3600, due: due)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Aurora(animated: true, tint: mood)
                ScrollView {
                    VStack(spacing: 16) {
                        header.appear(0)
                        sensors.appear(0.04)
                        NowCard().tilt().appear(0.08)
                        urgent.appear(0.12)
                        SectionTitle(text: "Tu semana")
                        week.appear(0.16)
                        agendaOfDay.scrollPop()
                        if hasSchool { stats.scrollPop() }
                        if !school.data.blocks.isEmpty {
                            SectionTitle(text: "Carga de dos semanas")
                            chart.scrollPop()
                        }
                        deliveries
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 90)
                }
                .refreshable {
                    await tasks.refresh()
                    await agenda.load(ask: false)
                    await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data)
                }
                QuickAdd { sheet = $0 }
                    .padding(20)
                Confetti(burst: burst)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $sheet) { which in
                switch which {
                case .task: AddTaskView()
                case .exam: AddExamView()
                case .schedule: PasteScheduleView()
                case .computer: NavigationStack { PCView() }
                }
            }
            .sensoryFeedback(.success, trigger: burst)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                .font(.caption.weight(.bold)).kerning(1.6).foregroundStyle(.secondary)
            Text(greeting)
                .font(.system(size: 38, weight: .heavy))
                .fontWidth(.expanded)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .foregroundStyle(LinearGradient(colors: [.white, .white.opacity(0.65)], startPoint: .top, endPoint: .bottom))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 14)
    }

    private func members(of group: Urgency) -> [TaskItem] {
        pending.filter { $0.urgency() == group }
    }

    private var hasSchool: Bool {
        !school.data.absences.isEmpty || school.data.grades.contains { $0.average != nil }
    }

    // MARK: Estado

    private var sensors: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            sensor("PC", pcText, pcColor) { sheet = .computer }
            sensor("Tareas", taskText, taskColor) { go(.tasks) }
            if let event = agenda.events.first(where: { $0.isWorkout && $0.end > .now }) {
                sensor("Peta", "\(event.shortTitle), \(moment(event.start))", .green) { go(.agenda) }
            }
            if let exam = school.data.upcomingExams.first {
                sensor("Escuela", examText(exam), .orange) { go(.school) }
            } else {
                let empty = school.data.blocks.isEmpty
                sensor("Escuela", empty ? "Sin horario" : "Sin exámenes", empty ? .gray : .green) { go(.school) }
            }
        }
    }

    private var pcText: String {
        if !pc.isPaired { return "Vincular" }
        return pc.status.isEmpty ? "Vinculada" : pc.status
    }

    private var pcColor: Color {
        if !pc.isPaired { return .gray }
        return pc.status.isEmpty || pc.status.hasPrefix("Sincroniz") || pc.status == "Vinculada" ? .green : .orange
    }

    private var taskText: String {
        if !tasks.signedIn && pending.isEmpty { return "Conectar Classroom" }
        let soon = members(of: .now).count
        if soon > 0 { return soon == 1 ? "1 urgente" : "\(soon) urgentes" }
        if pending.isEmpty { return "Al día" }
        return pending.count == 1 ? "1 pendiente" : "\(pending.count) pendientes"
    }

    private var taskColor: Color {
        if !members(of: .now).isEmpty { return .red }
        return pending.isEmpty ? .green : .blue
    }

    private func examText(_ exam: Exam) -> String {
        let days = exam.daysLeft(from: .now)
        if days == 0 { return "Examen hoy" }
        return days == 1 ? "Examen mañana" : "Examen en \(days) días"
    }

    private func moment(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return "hoy \(time)" }
        if Calendar.current.isDateInTomorrow(date) { return "mañana \(time)" }
        return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    private func sensor(_ name: String, _ value: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text(value).font(.footnote.weight(.bold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
    }

    // MARK: Urgente

    @ViewBuilder private var urgent: some View {
        let soon = members(of: .now)
        let stale = members(of: .stale).count
        if !soon.isEmpty {
            SectionTitle(text: "Urgente")
            Text("Desliza a la derecha para completar")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(soon.prefix(3))) { task in
                delivery(task)
            }
        }
        if soon.count > 3 || stale > 0 {
            Button {
                go(.tasks)
            } label: {
                HStack {
                    Text(moreText(soon.count - 3, stale)).font(.footnote.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private func moreText(_ more: Int, _ stale: Int) -> String {
        var parts: [String] = []
        if more > 0 { parts.append(more == 1 ? "1 urgente más" : "\(more) urgentes más") }
        if stale > 0 { parts.append(stale == 1 ? "1 atrasada de antes" : "\(stale) atrasadas de antes") }
        return parts.joined(separator: " · ")
    }

    private var stats: some View {
        let grades: [Double] = school.data.grades.compactMap(\.average)
        let average: Double = grades.isEmpty ? 0 : grades.reduce(0, +) / Double(grades.count)
        var missed = 0
        var worst = 0.0
        for absence in school.data.absences {
            missed += absence.count
            worst = max(worst, absence.used)
        }
        return HStack(spacing: 12) {
            if !grades.isEmpty { stat(String(format: "%.0f", average), "promedio", average / 100, .green) }
            if !school.data.absences.isEmpty { stat("\(missed)", "faltas", worst, worst >= 0.8 ? .red : .orange) }
        }
    }

    private func stat(_ value: String, _ label: String, _ progress: Double, _ color: Color) -> some View {
        VStack(spacing: 8) {
            Ring(progress: progress, color: color, size: 66) {
                Text(value).font(.system(size: 21, weight: .bold, design: .rounded)).contentTransition(.numericText())
            }
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .card(color, touch: true)
    }

    // MARK: Semana

    private var week: some View {
        let today = Calendar.current.startOfDay(for: .now)
        let dates: [Date] = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
        return HStack(spacing: 4) {
            ForEach(dates, id: \.self) { date in
                dayButton(date)
            }
        }
        .padding(6)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .sensoryFeedback(.selection, trigger: day)
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = date == day
        let busy = pending.contains { task in
            task.due.map { Calendar.current.isDate($0, inSameDayAs: date) } == true
        }
        return Button {
            withAnimation(.bouncy(duration: 0.45)) { day = date }
        } label: {
            VStack(spacing: 4) {
                Text(date.formatted(.dateTime.weekday(.narrow))).font(.caption2.bold()).foregroundStyle(.secondary)
                Text(date.formatted(.dateTime.day())).font(.system(.title3, design: .rounded, weight: .bold))
                Circle().fill(busy ? Color.orange : Color.clear).frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 22)
                        .fill(LinearGradient(colors: [.blue, .indigo], startPoint: .top, endPoint: .bottom))
                        .shadow(color: .blue.opacity(0.6), radius: 10)
                        .matchedGeometryEffect(id: "day", in: strip)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var agendaOfDay: some View {
        let slots = school.data.blocks.slots(on: day)
        let exams = school.data.exams(on: day)
        let due = pending.filter { task in
            task.due.map { Calendar.current.isDate($0, inSameDayAs: day) } == true
        }
        let events = agenda.events.filter { Calendar.current.isDate($0.start, inSameDayAs: day) }
        let empty = slots.isEmpty && exams.isEmpty && due.isEmpty && events.isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(exams) { exam in
                line(exam.time, "Examen: \(exam.subject)", .orange)
            }
            if exams.isEmpty {
                ForEach(slots, id: \.block.id) { slot in
                    line(slot.block.start, slot.block.isBreak ? "Receso" : slot.block.subject,
                         slot.block.isBreak ? .gray : Theme.color(slot.block.subject))
                }
            }
            ForEach(due) { task in
                line(task.due?.formatted(date: .omitted, time: .shortened) ?? "", "Entrega: \(task.title)", .pink)
            }
            ForEach(Array(events.prefix(4))) { event in
                line(event.allDay ? "Todo el día" : event.start.formatted(date: .omitted, time: .shortened),
                     event.title, event.color)
            }
            if empty {
                Label("Día libre", systemImage: "sparkles").foregroundStyle(.secondary)
            }
        }
        .card()
        .id(day)
        .transition(.blurReplace)
    }

    private func line(_ time: String, _ title: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Text(time)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .trailing)
            Capsule().fill(color.gradient).frame(width: 4, height: 24)
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
        }
    }

    // MARK: Gráfica

    private var chart: some View {
        let days = load
        var picked: DayLoad?
        if let scrub {
            picked = days.first { Calendar.current.isDate($0.date, inSameDayAs: scrub) }
        }
        return VStack(alignment: .leading, spacing: 10) {
            caption(picked)
            plot(days, picked)
        }
        .card(.blue)
        .sensoryFeedback(.selection, trigger: picked?.date)
    }

    private func caption(_ picked: DayLoad?) -> some View {
        var title = "Desliza sobre la gráfica"
        var detail = "Horas de clase por día. Los puntos son entregas y exámenes."
        if let picked {
            title = picked.date.formatted(.dateTime.weekday(.wide).day().month())
            let hours = String(format: "%.1f h de clase · ", picked.hours)
            detail = hours + (picked.due.isEmpty ? "sin entregas" : picked.due.joined(separator: ", "))
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
    }

    private func plot(_ days: [DayLoad], _ picked: DayLoad?) -> some View {
        Chart {
            ForEach(days) { item in
                AreaMark(x: .value("Día", item.date), y: .value("Horas", item.hours))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.blue.opacity(0.3).gradient)
                LineMark(x: .value("Día", item.date), y: .value("Horas", item.hours))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                    .foregroundStyle(Color.cyan)
                if !item.due.isEmpty {
                    PointMark(x: .value("Día", item.date), y: .value("Horas", item.hours))
                        .symbolSize(Double(60 + item.due.count * 40))
                        .foregroundStyle(Color.orange)
                }
            }
            if let picked {
                RuleMark(x: .value("Día", picked.date)).foregroundStyle(Color.white.opacity(0.5))
            }
        }
        .chartXSelection(value: $scrub)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
        .frame(height: 160)
    }

    // MARK: Entregas

    @ViewBuilder private var deliveries: some View {
        let later = [Urgency.week, .later, .undated].flatMap { members(of: $0) }
        if !later.isEmpty {
            SectionTitle(text: "Más adelante")
            ForEach(Array(later.prefix(4))) { task in
                delivery(task)
            }
        }
    }

    private func delivery(_ task: TaskItem) -> some View {
        HStack(spacing: 12) {
            Capsule().fill(Theme.color(task.course).gradient).frame(width: 5, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title).font(.subheadline.weight(.bold)).lineLimit(2)
                Text(task.course.isEmpty ? "Personal" : task.course)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let due = task.due { DuePill(due: due) }
        }
        .card(Theme.color(task.course), touch: true)
        .swipeToFinish {
            burst += 1
            withAnimation(.spring) { tasks.toggle(task) }
        }
        .scrollPop()
    }

}

/// Botón flotante que se abre en gotas de cristal.
private struct QuickAdd: View {
    let choose: (HomeSheet) -> Void
    @State var open = false
    @Namespace var drops

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(alignment: .trailing, spacing: 14) {
                if open {
                    option("Tarea", "checklist", .task)
                    option("Examen", "graduationcap.fill", .exam)
                    option("Horario", "doc.on.clipboard", .schedule)
                }
                Button {
                    withAnimation(.bouncy) { open.toggle() }
                } label: {
                    Image(systemName: "plus")
                        .font(.title2.bold())
                        .rotationEffect(.degrees(open ? 45 : 0))
                        .frame(width: 60, height: 60)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(.blue.opacity(0.7)).interactive(), in: .circle)
                .glassEffectID("main", in: drops)
            }
        }
        .sensoryFeedback(.impact, trigger: open)
    }

    private func option(_ title: String, _ symbol: String, _ sheet: HomeSheet) -> some View {
        Button {
            withAnimation(.bouncy) { open = false }
            choose(sheet)
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .frame(height: 46)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .glassEffectID(title, in: drops)
    }
}

/// Lo próximo con hora: una clase o un evento del calendario.
private struct NextUp {
    let title: String
    let start: Date
    let color: Color

    @MainActor static func find(_ school: SchoolStore, _ agenda: AgendaStore, after now: Date) -> NextUp? {
        let slot = school.data.blocks.next(after: now)
        let event = agenda.events.first { !$0.allDay && $0.start > now }
        if let event, slot == nil || event.start < slot!.start {
            return NextUp(title: event.title, start: event.start, color: event.color)
        }
        return slot.map { NextUp(title: $0.block.subject, start: $0.start, color: Theme.color($0.block.subject)) }
    }

    /// «45′», «3 h» o «2 d».
    func wait(from now: Date) -> String {
        let minutes = Int(start.timeIntervalSince(now) / 60) + 1
        if minutes < 100 { return "\(minutes)′" }
        return minutes < 24 * 60 ? "\(minutes / 60) h" : "\(minutes / 1440) d"
    }
}

/// Lo que toca ahora: examen, clase o evento; si no hay nada, lo siguiente.
struct NowCard: View {
    @Environment(SchoolStore.self) var school
    @Environment(AgendaStore.self) var agenda

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            content(context.date)
        }
    }

    @ViewBuilder private func content(_ now: Date) -> some View {
        let exams = school.data.exams(on: now)
        if let exam = exams.first {
            row(progress: 1, color: .orange, center: "📝", over: "HOY HAY EXAMEN", title: exam.subject, under: "A las \(exam.time)")
        } else if let slot = school.data.blocks.current(at: now) {
            current(slot, now)
        } else if let event = agenda.events.first(where: { !$0.allDay && $0.start <= now && now < $0.end }) {
            running(event, now)
        } else if let next = NextUp.find(school, agenda, after: now) {
            row(progress: 0, color: next.color, center: next.wait(from: now), over: "LO SIGUIENTE",
                title: next.title, under: next.start.formatted(.dateTime.weekday(.wide).hour().minute()))
        } else {
            row(progress: 1, color: .green, center: "✓", over: "HOY", title: "Nada en la agenda",
                under: "Buen momento para adelantar tareas")
        }
    }

    private func running(_ event: EventItem, _ now: Date) -> some View {
        let left = Int(event.end.timeIntervalSince(now) / 60) + 1
        let length = max(1, event.end.timeIntervalSince(event.start))
        return row(progress: now.timeIntervalSince(event.start) / length, color: event.color, center: "\(left)′",
                   over: "AHORA", title: event.title,
                   under: "Hasta las \(event.end.formatted(date: .omitted, time: .shortened))")
    }

    private func current(_ slot: ClassSlot, _ now: Date) -> some View {
        let name = slot.block.isBreak ? "Receso" : slot.block.subject
        let left = Int(slot.end.timeIntervalSince(now) / 60) + 1
        let length = slot.end.timeIntervalSince(slot.start)
        var under = "Hasta las \(slot.block.end)"
        if let next = school.data.blocks.next(after: now) {
            under = "Sigue: \(next.block.subject) · \(next.block.start)"
        }
        return row(progress: now.timeIntervalSince(slot.start) / length, color: Theme.color(name),
                   center: "\(left)′", over: "AHORA \(slot.block.room)", title: name, under: under)
    }

    private func row(progress: Double, color: Color, center: String, over: String, title: String, under: String) -> some View {
        HStack(spacing: 20) {
            Ring(progress: progress, color: color, size: 104) {
                Text(center).font(.system(size: 27, weight: .heavy, design: .rounded)).contentTransition(.numericText())
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(over).font(.caption.weight(.heavy)).kerning(1.2).foregroundStyle(color)
                Text(title).font(.title2.weight(.heavy)).fontWidth(.expanded).lineLimit(3).minimumScaleFactor(0.7)
                Text(under).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
        .card(color, touch: true)
    }
}

/// Barra sobre las pestañas, como el reproductor de música: qué toca ahora.
struct NowAccessory: View {
    @Environment(SchoolStore.self) var school
    @Environment(AgendaStore.self) var agenda

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(context.date)
        }
        .padding(.horizontal, 18)
    }

    @ViewBuilder private func content(_ now: Date) -> some View {
        if let slot = school.data.blocks.current(at: now) {
            running(slot)
        } else if let next = NextUp.find(school, agenda, after: now) {
            upcoming(next)
        } else {
            Label("Uranio", systemImage: "sparkles").font(.subheadline.weight(.semibold))
        }
    }

    private func running(_ slot: ClassSlot) -> some View {
        let name = slot.block.isBreak ? "Receso" : slot.block.subject
        return HStack {
            Circle().fill(Theme.color(name)).frame(width: 10, height: 10)
            Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Spacer()
            Text(timerInterval: slot.start...slot.end, countsDown: true)
                .font(.subheadline.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 70, alignment: .trailing)
        }
    }

    private func upcoming(_ next: NextUp) -> some View {
        HStack {
            Circle().fill(next.color).frame(width: 10, height: 10)
            Text("Sigue \(next.title)").font(.subheadline.weight(.semibold)).lineLimit(1)
            Spacer()
            Text(next.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
