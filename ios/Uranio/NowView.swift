import SwiftUI

/// Lo que toca en este momento: clase, receso, examen o evento; si no hay nada, lo siguiente.
struct NowState: Equatable {
    var over: String
    var title: String
    var under = ""
    var color: Color?
    /// Con principio y fin mientras está en curso.
    var span: ClosedRange<Date>?
    /// Cuándo empieza lo siguiente.
    var target: Date?

    @MainActor static func find(_ school: SchoolStore, _ agenda: AgendaStore, at now: Date) -> NowState {
        let data = school.data
        let lessons = Plan.lessons(data.blocks, data.exams, from: now)
        if let lesson = lessons.first(where: { $0.start <= now }) {
            let over = lesson.isExam ? "Examen en" : ["Ahora", lesson.room].filter { !$0.isEmpty }.joined(separator: " · ")
            let end = lesson.isExam ? "Empieza a las \(Plan.clock(lesson.end))" : "Hasta las \(Plan.clock(lesson.end))"
            return NowState(over: over, title: lesson.subject,
                            under: lesson.next.isEmpty ? end : "\(end)\nSigue \(lesson.next)",
                            color: lesson.isExam ? .orange : Theme.color(lesson.subject), span: lesson.start...lesson.end)
        }
        let upcoming = lessons.first
        if data.exams(on: now).isEmpty, let rest = data.blocks.merged(on: now).first(where: { $0.block.isBreak && $0.start <= now && now < $0.end }) {
            return NowState(over: "Ahora", title: "Receso", under: following(upcoming), color: .teal, span: rest.start...rest.end)
        }
        if let event = agenda.events.first(where: { !$0.allDay && $0.start <= now && now < $0.end }) {
            return NowState(over: "Ahora", title: event.shortTitle, under: following(upcoming), color: event.color,
                            span: event.start...event.end)
        }
        let event = agenda.events.first { !$0.allDay && $0.start > now }
        if let event, upcoming == nil || event.start < upcoming!.start {
            return NowState(over: "Lo siguiente", title: event.shortTitle, under: moment(event.start), color: event.color, target: event.start)
        }
        guard let upcoming else {
            return NowState(over: "Hoy", title: "Nada en la agenda", under: "Buen momento para adelantar tareas")
        }
        let start = upcoming.isExam ? upcoming.end : upcoming.start
        return NowState(over: upcoming.isExam ? "Examen" : "Lo siguiente", title: upcoming.subject,
                        under: [moment(start), upcoming.room].filter { !$0.isEmpty }.joined(separator: " · "),
                        color: upcoming.isExam ? .orange : Theme.color(upcoming.subject), target: start)
    }

    private static func following(_ lesson: Lesson?) -> String {
        guard let lesson, Calendar.current.isDateInToday(lesson.start) else { return "" }
        return "Sigue " + [lesson.subject, Plan.clock(lesson.start), lesson.room].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func moment(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Hoy a las \(Plan.clock(date))" }
        if Calendar.current.isDateInTomorrow(date) { return "Mañana a las \(Plan.clock(date))" }
        return "\(date.formatted(.dateTime.weekday(.wide)).capitalized) a las \(Plan.clock(date))"
    }
}

struct NowDetails: View {
    let now: NowState
    var large = false

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 10 : 6) {
            Text(now.over).font(large ? .headline : .subheadline.weight(.semibold)).foregroundStyle(now.color ?? .secondary)
            Text(now.title)
                .font(.system(size: large ? 46 : 26, weight: .bold))
                .lineLimit(3)
                .minimumScaleFactor(0.5)
            countdown
                .font(.system(size: large ? 68 : 34, weight: .light))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let span = now.span {
                ProgressView(timerInterval: span, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(now.color)
            }
            if !now.under.isEmpty { Text(now.under).font(large ? .body : .footnote).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.smooth, value: now)
    }

    @ViewBuilder private var countdown: some View {
        if let span = now.span {
            Text(timerInterval: span, countsDown: true)
        } else if let target = now.target {
            if target.timeIntervalSinceNow < 86400 {
                Text(timerInterval: target.addingTimeInterval(-86400)...target, countsDown: true)
            } else {
                Text("\(Int(target.timeIntervalSinceNow / 86400)) d")
            }
        }
    }
}

/// La versión pequeña, para Escuela.
struct NowCard: View {
    @Environment(SchoolStore.self) var school
    @Environment(AgendaStore.self) var agenda

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            NowDetails(now: NowState.find(school, agenda, at: context.date)).card()
        }
    }
}

/// Barra sobre las pestañas. En Inicio, que ya dice qué toca, enseña la próxima entrega.
struct NowAccessory: View {
    let home: Bool
    @Environment(SchoolStore.self) var school
    @Environment(AgendaStore.self) var agenda
    @Environment(TaskStore.self) var tasks

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(context.date)
        }
        .padding(.horizontal, 18)
    }

    @ViewBuilder private func content(_ date: Date) -> some View {
        if home {
            if let task = tasks.tasks.first(where: { !$0.done && ($0.due ?? .distantPast) > date }), let due = task.due {
                row(Theme.color(task.course), "Entrega: \(task.title)") {
                    Text(due, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                }
            } else {
                row(.green, "Sin entregas próximas") { EmptyView() }
            }
        } else {
            let now = NowState.find(school, agenda, at: date)
            row(now.color ?? .gray, now.title) {
                if let span = now.span {
                    Text(timerInterval: span, countsDown: true).monospacedDigit()
                        .multilineTextAlignment(.trailing).frame(width: 70, alignment: .trailing)
                } else if let target = now.target {
                    Text(target.formatted(.dateTime.weekday(.abbreviated).hour().minute())).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row<Trailing: View>(_ color: Color, _ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Capsule().fill(color).frame(width: 4, height: 18)
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Spacer()
            trailing().font(.caption).lineLimit(1)
        }
    }
}
