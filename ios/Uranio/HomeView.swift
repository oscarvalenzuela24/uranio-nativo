import Charts
import SwiftUI

private enum HomeSheet: String, Identifiable {
    case task, exam, schedule, computer, alerts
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
        TimelineView(.periodic(from: .now, by: 20)) { context in
            page(NowState.find(school, agenda, at: context.date))
        }
    }

    private func page(_ now: NowState) -> some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Backdrop(tint: now.color)
                ScrollView {
                    VStack(spacing: 18) {
                        hero(now)
                        figures
                        urgent
                        SectionTitle(text: "Tu semana")
                        week
                        agendaOfDay
                        deliveries
                        if !school.data.blocks.isEmpty {
                            SectionTitle(text: "Carga de dos semanas")
                            chart
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 90)
                }
                .scrollIndicators(.hidden)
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
                case .alerts: AlertSettingsView()
                }
            }
            .sensoryFeedback(.success, trigger: burst)
        }
    }

    private func members(of group: Urgency) -> [TaskItem] {
        pending.filter { $0.urgency() == group }
    }

    // MARK: Ahora

    /// Lo que toca ahora ocupa casi toda la pantalla; al bajar se aparta.
    private func hero(_ now: NowState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button { sheet = .computer } label: {
                    Image(systemName: "desktopcomputer")
                        .overlay(alignment: .topTrailing) {
                            Circle().fill(pcColor).frame(width: 7, height: 7).offset(x: 4, y: -3)
                        }
                }
                .accessibilityLabel("PC: \(pc.isPaired ? pc.status : "sin vincular")")
                Button { sheet = .alerts } label: { Image(systemName: "bell") }
                    .accessibilityLabel("Avisos")
            }
            .buttonStyle(.plain)
            .font(.body.weight(.medium))
            Spacer(minLength: 20)
            NowDetails(now: now, large: true)
        }
        .padding(.top, 12)
        .padding(.bottom, 16)
        .containerRelativeFrame(.vertical) { height, _ in height * 0.68 }
        .scrollTransition(.interactive, axis: .vertical) { content, phase in
            content
                .opacity(phase.value < 0 ? 1 + phase.value : 1)
                .scaleEffect(phase.value < 0 ? 1 + phase.value * 0.08 : 1, anchor: .bottomLeading)
                .blur(radius: phase.value < 0 ? -phase.value * 10 : 0)
        }
    }

    private var pcColor: Color {
        if !pc.isPaired { return .gray }
        return pc.status.isEmpty || pc.status.hasPrefix("Sincroniz") || pc.status == "Vinculada" ? .green : .orange
    }

    // MARK: Cifras

    private var figures: some View {
        let soon = members(of: .now).count
        let grades: [Double] = school.data.grades.compactMap(\.average)
        return HStack(alignment: .top, spacing: 0) {
            figure("\(soon)", soon == 1 ? "urgente" : "urgentes", soon > 0 ? .red : .primary) { go(.tasks) }
            figure("\(members(of: .week).count)", "esta semana", .primary) { go(.tasks) }
            if let exam = school.data.upcomingExams.first {
                let days = exam.daysLeft(from: .now)
                figure(days == 0 ? "Hoy" : "\(days) d", "examen", days <= 3 ? .orange : .primary) { go(.school) }
            }
            if !grades.isEmpty {
                figure(String(format: "%.0f", grades.reduce(0, +) / Double(grades.count)), "promedio", .primary) { go(.school) }
            }
        }
    }

    private func figure(_ value: String, _ label: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(size: 28, weight: .semibold)).monospacedDigit().foregroundStyle(color)
                    .contentTransition(.numericText())
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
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

    // MARK: Semana

    private var week: some View {
        let today = Calendar.current.startOfDay(for: .now)
        let dates: [Date] = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
        return HStack(spacing: 4) {
            ForEach(dates, id: \.self) { date in
                dayButton(date)
            }
        }
        .sensoryFeedback(.selection, trigger: day)
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = date == day
        let busy = pending.contains { task in
            task.due.map { Calendar.current.isDate($0, inSameDayAs: date) } == true
        }
        return Button {
            withAnimation(.smooth(duration: 0.3)) { day = date }
        } label: {
            VStack(spacing: 4) {
                Text(date.formatted(.dateTime.weekday(.narrow))).font(.caption2.bold()).foregroundStyle(.secondary)
                Text(date.formatted(.dateTime.day())).font(.system(.title3, weight: .bold))
                Circle().fill(busy ? Color.orange : Color.clear).frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.13))
                        .matchedGeometryEffect(id: "day", in: strip)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var agendaOfDay: some View {
        let slots = school.data.blocks.merged(on: day)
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
                         slot.block.isBreak ? .gray : Theme.color(slot.block.subject), slot.block.room)
                        .opacity(slot.end < .now ? 0.4 : 1)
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

    private func line(_ time: String, _ title: String, _ color: Color, _ place: String = "") -> some View {
        HStack(spacing: 12) {
            Text(time)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .trailing)
            Capsule().fill(color).frame(width: 4, height: 24)
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Spacer(minLength: 0)
            if !place.isEmpty { Text(place).font(.caption).foregroundStyle(.secondary) }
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
        .card()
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
                BarMark(x: .value("Día", item.date, unit: .day), y: .value("Horas", item.hours), width: .ratio(0.5))
                    .cornerRadius(4)
                    .foregroundStyle(Color.white.opacity(picked?.date == item.date ? 0.55 : 0.2))
                if !item.due.isEmpty {
                    PointMark(x: .value("Día", item.date, unit: .day), y: .value("Horas", item.hours + 0.5))
                        .symbolSize(Double(30 + item.due.count * 20))
                        .foregroundStyle(Color.orange)
                }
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
            Capsule().fill(Theme.color(task.course)).frame(width: 5, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title).font(.subheadline.weight(.bold)).lineLimit(2)
                Text(task.course.isEmpty ? "Personal" : task.course)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let due = task.due { DuePill(due: due) }
        }
        .card()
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
                .glassEffect(.regular.interactive(), in: .circle)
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

