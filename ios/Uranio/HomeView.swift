import SwiftUI

struct HomeView: View {
    @Environment(TaskStore.self) private var tasks
    @Environment(SchoolStore.self) private var school
    @Environment(AgendaStore.self) private var agenda
    @Environment(PCClient.self) private var pc
    @State private var pairing = false

    private var pending: [TaskItem] { tasks.tasks.filter { !$0.done } }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        if hour < 12 { return "Buenos días" }
        if hour < 19 { return "Buenas tardes" }
        return "Buenas noches"
    }

    private var average: String {
        let values = school.data.grades.compactMap(\.average)
        if values.isEmpty { return "—" }
        return String(format: "%.1f", values.reduce(0, +) / Double(values.count))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Aurora(animated: true)
                ScrollView {
                    GlassEffectContainer(spacing: 14) {
                        VStack(spacing: 14) {
                            header
                            NowCard()
                            stats
                            deliveries
                            exam
                            events
                            computer
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                }
                .refreshable {
                    await tasks.refresh()
                    await agenda.load(ask: false)
                    await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $pairing) { NavigationStack { PCView() } }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(greeting).font(.system(size: 40, weight: .bold, design: .rounded))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
    }

    private var stats: some View {
        HStack(spacing: 14) {
            stat("\(pending.count)", "pendientes", "checklist", .blue)
            stat("\(school.data.absences.reduce(0) { $0 + $1.count })", "faltas", "person.badge.clock", .orange)
            stat(average, "promedio", "chart.line.uptrend.xyaxis", .green)
        }
    }

    private func stat(_ value: String, _ label: String, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(value).font(.system(size: 30, weight: .bold, design: .rounded)).contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .card(color)
    }

    @ViewBuilder private var deliveries: some View {
        if !pending.isEmpty {
            SectionTitle(text: "Próximas entregas")
            VStack(spacing: 14) {
                ForEach(pending.prefix(4)) { task in
                    HStack(spacing: 12) {
                        Capsule().fill(Theme.color(task.course)).frame(width: 4, height: 34)
                        VStack(alignment: .leading) {
                            Text(task.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(task.course.isEmpty ? "Personal" : task.course)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if let due = task.due { DuePill(due: due) }
                    }
                }
            }
            .card()
        }
    }

    @ViewBuilder private var exam: some View {
        if let next = school.data.upcomingExams.first {
            let days = next.daysLeft(from: .now)
            HStack(spacing: 16) {
                Ring(progress: 1 - Double(min(days, 14)) / 14, color: .orange) {
                    Text("\(days)").font(.title2.bold())
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(days == 0 ? "Examen hoy" : days == 1 ? "Examen mañana" : "Examen en \(days) días")
                        .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    Text(next.subject).font(.headline)
                    Text(next.time).font(.caption).foregroundStyle(.secondary)
                }
            }
            .card(.orange)
        }
    }

    @ViewBuilder private var events: some View {
        let today = agenda.events.filter { Calendar.current.isDateInToday($0.start) }
        if !today.isEmpty {
            SectionTitle(text: "Hoy en tu calendario")
            VStack(alignment: .leading, spacing: 10) {
                ForEach(today.prefix(4)) { event in
                    HStack {
                        Text(event.allDay ? "Todo el día" : event.start.formatted(date: .omitted, time: .shortened))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 76, alignment: .leading)
                        Text(event.title).font(.subheadline)
                    }
                }
            }
            .card()
        }
    }

    private var computer: some View {
        Button {
            pairing = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: pc.isPaired ? "desktopcomputer" : "qrcode.viewfinder")
                    .font(.title).foregroundStyle(.cyan)
                VStack(alignment: .leading) {
                    Text(pc.isPaired ? "Tu PC" : "Vincular tu PC").font(.headline)
                    Text(pc.isPaired ? (pc.status.isEmpty ? "Vinculada" : pc.status) : "Escanea el código QR")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .card(.cyan)
        }
        .buttonStyle(.plain)
    }
}

/// La clase en curso, la siguiente o el examen de hoy.
struct NowCard: View {
    @Environment(SchoolStore.self) var school

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(context.date)
        }
    }

    @ViewBuilder private func content(_ now: Date) -> some View {
        let exams = school.data.exams(on: now)
        if let exam = exams.first {
            row(progress: 1, color: .orange, center: "📝", over: "HOY HAY EXAMEN", title: exam.subject, under: "A las \(exam.time)")
        } else if let slot = school.data.blocks.current(at: now) {
            let name = slot.block.isBreak ? "Receso" : slot.block.subject
            let left = Int(slot.end.timeIntervalSince(now) / 60) + 1
            let next = school.data.blocks.next(after: now)
            row(progress: now.timeIntervalSince(slot.start) / slot.end.timeIntervalSince(slot.start),
                color: Theme.color(name), center: "\(left)′", over: "AHORA \(slot.block.room)", title: name,
                under: next.map { "Sigue: \($0.block.subject) · \($0.block.start)" } ?? "Hasta las \(slot.block.end)")
        } else if let slot = school.data.blocks.next(after: now) {
            row(progress: 0, color: Theme.color(slot.block.subject), center: "⏭", over: "SIGUIENTE CLASE",
                title: slot.block.subject, under: slot.start.formatted(.dateTime.weekday(.wide).hour().minute()))
        } else {
            row(progress: 0, color: .gray, center: "📚", over: "HORARIO", title: "Sin clases cargadas",
                under: "Pégalo en Escuela › Horario")
        }
    }

    private func row(progress: Double, color: Color, center: String, over: String, title: String, under: String) -> some View {
        HStack(spacing: 18) {
            Ring(progress: progress, color: color, size: 84) {
                Text(center).font(.title2.bold())
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(over).font(.caption.weight(.bold)).foregroundStyle(color)
                Text(title).font(.title3.bold()).lineLimit(3)
                Text(under).font(.caption).foregroundStyle(.secondary)
            }
        }
        .card(color)
    }
}
