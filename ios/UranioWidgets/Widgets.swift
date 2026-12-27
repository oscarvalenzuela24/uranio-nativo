import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, snapshot: Snapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snapshot: Snapshot.load() ?? Snapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let snapshot = Snapshot.load() ?? Snapshot()
        let now = Date.now
        // Se redibuja en cada cambio de clase y, además, cada media hora.
        var dates: [Date] = [now]
        for slot in snapshot.blocks.slots(on: now) {
            if slot.start > now { dates.append(slot.start) }
            if slot.end > now { dates.append(slot.end) }
        }
        for step in 1...12 {
            dates.append(now.addingTimeInterval(Double(step) * 1800))
        }
        let entries = dates.sorted().map { Entry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

private let night = LinearGradient(colors: [Color(red: 0.10, green: 0.09, blue: 0.24), Color(red: 0.04, green: 0.04, blue: 0.08)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)

// MARK: - Clase

struct ClassWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry

    var body: some View {
        let current = entry.snapshot.blocks.current(at: entry.date)
        let slot = current ?? entry.snapshot.blocks.next(after: entry.date)
        let name = slot.map { $0.block.isBreak ? "Receso" : $0.block.subject } ?? "Sin clases"
        let detail = slot.map { current != nil ? "Hasta las \($0.block.end)" : "A las \($0.block.start)" } ?? "Abre Uranio"

        switch family {
        case .accessoryInline:
            Text("\(name) · \(detail)")
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Text(current != nil ? "Ahora" : "Sigue").font(.caption2)
                Text(name).font(.headline).lineLimit(1)
                Text(detail).font(.caption)
            }
        default:
            VStack(alignment: .leading, spacing: 4) {
                Text(current != nil ? "AHORA" : "SIGUE")
                    .font(.caption2.bold()).foregroundStyle(Theme.color(name))
                Text(name).font(.headline).lineLimit(3).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if let current {
                    ProgressView(timerInterval: current.start...current.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .tint(Theme.color(name))
                }
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if let room = slot?.block.room, !room.isEmpty {
                    Text(room).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ClassWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "clase", provider: Provider()) { entry in
            ClassWidgetView(entry: entry)
                .containerBackground(for: .widget) { night }
                .environment(\.colorScheme, .dark)
        }
        .configurationDisplayName("Clase")
        .description("La clase de ahora o la siguiente.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - Entregas

struct TasksWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry

    var body: some View {
        let limit = family == .systemLarge ? 7 : 3
        let tasks = Array(entry.snapshot.tasks.prefix(limit))
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Entregas").font(.headline)
                Spacer()
                Text("\(entry.snapshot.tasks.count)").font(.headline).foregroundStyle(.secondary)
            }
            if tasks.isEmpty {
                Text("Nada pendiente").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(tasks) { task in
                HStack(spacing: 6) {
                    Capsule().fill(Theme.color(task.course)).frame(width: 3, height: 24)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(task.title).font(.caption.weight(.semibold)).lineLimit(1)
                        if let due = task.due {
                            Text(due, format: .dateTime.weekday(.abbreviated).day().hour().minute())
                                .font(.caption2)
                                .foregroundStyle(due < entry.date ? Color.red : Color.secondary)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "entregas", provider: Provider()) { entry in
            TasksWidgetView(entry: entry)
                .containerBackground(for: .widget) { night }
                .environment(\.colorScheme, .dark)
        }
        .configurationDisplayName("Entregas")
        .description("Tus próximas tareas.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Examen

struct ExamWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry

    var body: some View {
        let exam = entry.snapshot.upcomingExam(from: entry.date)
        let days = exam?.daysLeft(from: entry.date)

        if family == .accessoryCircular {
            VStack(spacing: 0) {
                Text(days.map { "\($0)" } ?? "—").font(.title2.bold())
                Text("días").font(.caption2)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("EXAMEN").font(.caption2.bold()).foregroundStyle(.orange)
                if let exam, let days {
                    Text(days == 0 ? "Hoy" : "\(days)").font(.system(size: 44, weight: .bold, design: .rounded))
                    if days > 0 { Text(days == 1 ? "día" : "días").font(.caption).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    Text(exam.subject).font(.caption.weight(.semibold)).lineLimit(2)
                } else {
                    Spacer()
                    Text("Sin exámenes").font(.headline)
                    Spacer()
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
                .containerBackground(for: .widget) { night }
                .environment(\.colorScheme, .dark)
        }
        .configurationDisplayName("Examen")
        .description("Cuánto falta para el siguiente.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

@main
struct UranioWidgets: WidgetBundle {
    var body: some Widget {
        ClassWidget()
        TasksWidget()
        ExamWidget()
    }
}
