import AppIntents
import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let saved = Snapshot.load()
        completion(Entry(date: .now, snapshot: context.isPreview ? saved ?? .sample : saved ?? Snapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let snapshot = Snapshot.load() ?? Snapshot()
        let now = Date.now
        // En cada cambio de clase de hoy y mañana y, entre medias, cada cuarto de hora.
        var dates: Set<Date> = [now]
        for offset in 0...1 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: now) else { continue }
            dates.insert(Calendar.current.startOfDay(for: day))
            for moment in snapshot.day(day) { dates.formUnion([moment.start, moment.end]) }
        }
        for step in 1...48 { dates.insert(now.addingTimeInterval(Double(step) * 900)) }
        let entries = dates.filter { $0 >= now }.sorted().map { Entry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

/// Algo con hora dentro del día.
struct DayMoment: Hashable {
    var title: String
    var place: String
    var start: Date
    var end: Date
    var color: Color
    var isBreak = false
}

extension Snapshot {
    static var sample: Snapshot {
        let now = Date.now
        return Snapshot(tasks: [DueItem(id: "1", title: "Reporte de lectura", course: "Historia", due: now.addingTimeInterval(20000)),
                                DueItem(id: "2", title: "Ejercicios 1 a 10", course: "Cálculo", due: now.addingTimeInterval(90000))],
                        events: [EventBrief(title: "Cálculo", start: now.addingTimeInterval(-1200), end: now.addingTimeInterval(1800), allDay: false, tag: "Cálculo"),
                                 EventBrief(title: "Historia", start: now.addingTimeInterval(1800), end: now.addingTimeInterval(4800), allDay: false, tag: "Historia")])
    }

    func day(_ date: Date) -> [DayMoment] {
        var result: [DayMoment] = []
        if exams.contains(where: { $0.date == Exam.dayKey(date) }) {
            for lesson in Plan.lessons([], exams, on: date) {
                result.append(DayMoment(title: "Examen: \(lesson.subject)", place: "", start: lesson.end,
                                        end: lesson.end.addingTimeInterval(3600), color: .orange))
            }
        } else {
            for slot in blocks.merged(on: date) {
                let rest = slot.block.isBreak
                result.append(DayMoment(title: rest ? "Receso" : slot.block.subject, place: slot.block.room, start: slot.start,
                                        end: slot.end, color: rest ? .gray : Theme.color(slot.block.subject), isBreak: rest))
            }
        }
        for event in events ?? [] where !event.allDay && Calendar.current.isDate(event.start, inSameDayAs: date) {
            result.append(DayMoment(title: event.title, place: "", start: event.start, end: event.end,
                                    color: event.tag == "Peta" ? .green : Theme.color(event.tag)))
        }
        return result.sorted { $0.start < $1.start }
    }

    func current(at now: Date) -> DayMoment? { day(now).first { $0.start <= now && now < $0.end } }

    /// Lo próximo en los siguientes siete días, sin contar recesos.
    func next(after now: Date) -> DayMoment? {
        for offset in 0..<8 {
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: now) else { continue }
            if let found = day(date).first(where: { !$0.isBreak && $0.start > now }) { return found }
        }
        return nil
    }
}

private func when(_ date: Date, from now: Date) -> String {
    if Calendar.current.isDate(date, inSameDayAs: now) { return Plan.clock(date) }
    return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(Plan.clock(date))"
}

/// Tinta con un resplandor del color de lo que toca.
private struct Ink: View {
    var tint: Color?

    var body: some View {
        ZStack {
            Theme.ink
            if let tint {
                RadialGradient(colors: [tint.opacity(0.38), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
            }
        }
    }
}

private struct Stripe<Content: View>: View {
    let color: Color
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(color).frame(width: 3).widgetAccentable()
            content
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Clase

struct ClassWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry

    var body: some View {
        let current = entry.snapshot.current(at: entry.date)
        let next = entry.snapshot.next(after: entry.date)
        let shown = current ?? next
        switch family {
        case .accessoryInline:
            Text(inline(current, next))
        case .accessoryCircular:
            circle(current, next)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(shown?.title ?? "Sin clases").font(.headline).lineLimit(1).widgetAccentable()
                if let current {
                    HStack(spacing: 4) {
                        Text(timerInterval: current.start...current.end, countsDown: true).monospacedDigit()
                        Text(current.place).lineLimit(1)
                    }
                    .font(.caption)
                    bar(current)
                } else if let next {
                    Text([when(next.start, from: entry.date), next.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 3) {
                Text(over(current, next)).font(.caption.weight(.semibold)).foregroundStyle(shown?.color ?? .secondary).lineLimit(1)
                Text(shown?.title ?? "Sin clases").font(.headline).lineLimit(2).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if let current {
                    Text(timerInterval: current.start...current.end, countsDown: true)
                        .font(.system(size: 30, weight: .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    bar(current)
                    if let next { Text("Sigue \(next.title)").font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                } else if let next {
                    Text(when(next.start, from: entry.date)).font(.system(size: 30, weight: .light)).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func over(_ current: DayMoment?, _ next: DayMoment?) -> String {
        if let current { return current.place.isEmpty ? "Ahora" : current.place }
        guard let next else { return "Hoy" }
        return next.place.isEmpty ? "Sigue" : "Sigue · \(next.place)"
    }

    private func inline(_ current: DayMoment?, _ next: DayMoment?) -> String {
        if let current { return "\(current.title) hasta \(Plan.clock(current.end))" }
        return next.map { "\(when($0.start, from: entry.date)) \($0.title)" } ?? "Sin clases"
    }

    private func bar(_ moment: DayMoment) -> some View {
        ProgressView(timerInterval: moment.start...moment.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            .tint(moment.color)
    }

    @ViewBuilder private func circle(_ current: DayMoment?, _ next: DayMoment?) -> some View {
        if let current {
            ProgressView(timerInterval: current.start...current.end, countsDown: true) { EmptyView() } currentValueLabel: {
                Text(current.place.isEmpty ? String(current.title.prefix(4)) : current.place).font(.caption2.weight(.semibold)).minimumScaleFactor(0.5)
            }
            .progressViewStyle(.circular)
        } else {
            VStack(spacing: 0) {
                Image(systemName: "book.closed").font(.caption)
                Text(next.map { Plan.clock($0.start) } ?? "—").font(.caption.weight(.semibold))
            }
        }
    }
}

struct ClassWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "clase", provider: Provider()) { entry in
            let shown = entry.snapshot.current(at: entry.date) ?? entry.snapshot.next(after: entry.date)
            ClassWidgetView(entry: entry)
                .containerBackground(for: .widget) { Ink(tint: shown?.color) }
                .environment(\.colorScheme, .dark)
                .widgetURL(URL(string: "uranio://inicio"))
        }
        .configurationDisplayName("Clase")
        .description("La clase de ahora con su cuenta atrás, o la siguiente.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Mi día

struct DayWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry

    var body: some View {
        // Cuando ya no queda nada hoy, enseña mañana.
        let today = entry.snapshot.day(entry.date)
        let over = !today.contains { $0.end > entry.date }
        let date = over ? Calendar.current.date(byAdding: .day, value: 1, to: entry.date) ?? entry.date : entry.date
        let moments = over ? entry.snapshot.day(date) : today
        let left = moments.filter { $0.end > entry.date }
        let due = entry.snapshot.tasks.filter { task in task.due.map { Calendar.current.isDate($0, inSameDayAs: date) } == true }
        let large = family == .systemLarge

        VStack(alignment: .leading, spacing: large ? 12 : 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(over ? "Mañana" : "Hoy").font(.headline)
                Text(date.formatted(.dateTime.weekday(.wide).day())).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !due.isEmpty {
                    Text(due.count == 1 ? "1 entrega" : "\(due.count) entregas").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
            }
            if moments.isEmpty {
                Text("Nada con hora").font(.subheadline).foregroundStyle(.secondary)
            } else {
                DayBar(moments: moments, now: over ? nil : entry.date)
            }
            ForEach(Array(left.prefix(large ? 6 : 2)), id: \.self) { moment in
                let running = moment.start <= entry.date
                Stripe(color: moment.color) {
                    Text(moment.title).font(.subheadline.weight(running ? .bold : .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    if !moment.place.isEmpty { Text(moment.place).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Text(running ? "hasta \(Plan.clock(moment.end))" : Plan.clock(moment.start)).font(.caption.weight(.semibold)).monospacedDigit()
                }
            }
            if large {
                ForEach(Array(due.prefix(3))) { task in TaskLine(task: task, now: entry.date) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// El día a escala: un tramo por actividad y una raya en la hora actual.
private struct DayBar: View {
    let moments: [DayMoment]
    let now: Date?

    var body: some View {
        let start = moments.map(\.start).min() ?? .now
        let end = max(moments.map(\.end).max() ?? start, start.addingTimeInterval(3600))
        let length = end.timeIntervalSince(start)
        VStack(spacing: 3) {
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.08))
                    ForEach(moments, id: \.self) { moment in
                        let past = now.map { moment.end <= $0 } ?? false
                        RoundedRectangle(cornerRadius: 3)
                            .fill(moment.color.opacity(moment.isBreak ? 0.25 : past ? 0.35 : 0.9))
                            .frame(width: max(3, space.size.width * moment.end.timeIntervalSince(moment.start) / length - 2))
                            .offset(x: space.size.width * moment.start.timeIntervalSince(start) / length)
                    }
                    if let now, now > start, now < end {
                        Capsule().fill(.white).frame(width: 3, height: 18)
                            .offset(x: space.size.width * now.timeIntervalSince(start) / length - 1.5)
                    }
                }
            }
            .frame(height: 12)
            HStack {
                Text(Plan.clock(start))
                Spacer()
                Text(Plan.clock(end))
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct DayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dia", provider: Provider()) { entry in
            DayWidgetView(entry: entry)
                .containerBackground(for: .widget) { Ink(tint: entry.snapshot.current(at: entry.date)?.color) }
                .environment(\.colorScheme, .dark)
                .widgetURL(URL(string: "uranio://inicio"))
        }
        .configurationDisplayName("Mi día")
        .description("Tu día a escala, lo que queda y las entregas.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// MARK: - Entregas

/// El círculo la marca como hecha sin abrir la app.
private struct TaskLine: View {
    let task: DueItem
    let now: Date

    var body: some View {
        HStack(spacing: 9) {
            Button(intent: FinishTaskIntent(task: task.id)) {
                Image(systemName: "circle").font(.title3).foregroundStyle(Theme.color(task.course)).widgetAccentable()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Marcar \(task.title) como hecha")
            VStack(alignment: .leading, spacing: 0) {
                Text(task.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(detail).font(.caption2).foregroundStyle(late ? Color.red : Color.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var late: Bool { task.due.map { $0 < now } ?? false }

    private var detail: String {
        guard let due = task.due else { return "Sin fecha" }
        let day = Calendar.current.isDate(due, inSameDayAs: now) ? "Hoy" : due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return "\(day) \(Plan.clock(due))\(late ? " · atrasada" : "")"
    }
}

struct TasksWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry

    var body: some View {
        let tasks = entry.snapshot.tasks
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(tasks.first?.title ?? "Sin entregas").font(.headline).lineLimit(1).widgetAccentable()
                if let due = tasks.first?.due { Text(when(due, from: entry.date)).font(.caption) }
                if tasks.count > 1 { Text("y \(tasks.count - 1) más").font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Entregas").font(.headline)
                    Spacer()
                    Text("\(tasks.count)").font(.headline).foregroundStyle(.secondary)
                }
                if tasks.isEmpty { Text("Vas al día").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(Array(tasks.prefix(family == .systemLarge ? 7 : family == .systemMedium ? 3 : 2))) { task in
                    TaskLine(task: task, now: entry.date)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "entregas", provider: Provider()) { entry in
            TasksWidgetView(entry: entry)
                .containerBackground(for: .widget) { Ink() }
                .environment(\.colorScheme, .dark)
                .widgetURL(URL(string: "uranio://tareas"))
        }
        .configurationDisplayName("Entregas")
        .description("Tus próximas tareas. Toca el círculo para terminarlas.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

// MARK: - Examen

struct ExamWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry

    var body: some View {
        let exam = entry.snapshot.upcomingExam(from: entry.date)
        let days = exam?.daysLeft(from: entry.date) ?? 0
        if family == .accessoryCircular {
            VStack(spacing: 0) {
                Text(exam == nil ? "—" : days == 0 ? "Hoy" : "\(days)").font(.title3.weight(.bold)).minimumScaleFactor(0.6).widgetAccentable()
                Text(exam != nil && days == 0 ? "examen" : days == 1 ? "día" : "días").font(.caption2)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Examen").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                if let exam {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(days == 0 ? "Hoy" : "\(days)").font(.system(size: 48, weight: .light)).monospacedDigit()
                        if days > 0 { Text(days == 1 ? "día" : "días").font(.subheadline).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    Text(exam.subject).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
                    if let moment = exam.moment {
                        Text("\(moment.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) \(exam.time)")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                } else {
                    Text("Sin exámenes").font(.headline)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ExamWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "examen", provider: Provider()) { entry in
            ExamWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    Ink(tint: entry.snapshot.upcomingExam(from: entry.date).map { $0.daysLeft(from: entry.date) <= 3 ? .orange : .gray })
                }
                .environment(\.colorScheme, .dark)
                .widgetURL(URL(string: "uranio://escuela"))
        }
        .configurationDisplayName("Examen")
        .description("Cuánto falta para el siguiente.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

@main
struct UranioWidgets: WidgetBundle {
    var body: some Widget {
        DayWidget()
        ClassWidget()
        TasksWidget()
        ExamWidget()
        ClassLiveActivity()
    }
}
