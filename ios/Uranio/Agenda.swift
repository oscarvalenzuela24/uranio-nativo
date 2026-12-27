import EventKit
import Observation
import SwiftUI

@MainActor @Observable
final class AgendaStore {
    private(set) var events: [EventItem] = []
    private(set) var reminders: [ReminderItem] = []

    private let store = EKEventStore()

    var canReadEvents: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    var canReadReminders: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    /// Con `ask: false` solo lee lo que ya autorizaste, sin mostrar avisos.
    func load(ask: Bool) async {
        if ask {
            _ = try? await store.requestFullAccessToEvents()
            _ = try? await store.requestFullAccessToReminders()
        }
        if canReadEvents {
            let start = Calendar.current.startOfDay(for: .now)
            let end = Calendar.current.date(byAdding: .day, value: 45, to: start) ?? start
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            events = store.events(matching: predicate).map { event in
                EventItem(id: "\(event.eventIdentifier ?? UUID().uuidString)-\(event.startDate.timeIntervalSince1970)",
                          title: event.title ?? "Sin título",
                          start: event.startDate,
                          end: event.endDate,
                          allDay: event.isAllDay,
                          calendar: event.calendar?.title ?? "")
            }
            .withoutRepeats()
        }
        if canReadReminders {
            reminders = await Self.pendingReminders(store)
        }
    }

    /// Marca el recordatorio como hecho en la app Recordatorios.
    func complete(_ id: String) {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        reminder.isCompleted = true
        do {
            try store.save(reminder, commit: true)
            reminders.removeAll { $0.id == id }
        } catch {
            reminder.isCompleted = false
        }
    }

    private nonisolated static func pendingReminders(_ store: EKEventStore) async -> [ReminderItem] {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { found in
                let items = (found ?? []).map { reminder in
                    ReminderItem(id: reminder.calendarItemIdentifier,
                                 title: reminder.title ?? "Sin título",
                                 due: reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) },
                                 list: reminder.calendar?.title ?? "")
                }
                continuation.resume(returning: items.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) })
            }
        }
    }
}

private struct DaySection: Identifiable {
    let id: Date
    let events: [EventItem]
}

struct AgendaView: View {
    @Environment(AgendaStore.self) private var agenda
    @Environment(SchoolStore.self) private var school
    @State private var calendar: String?
    @State private var expanded: String?
    @State private var completed = 0

    private var calendars: [String] {
        Array(Set(agenda.events.map(\.calendar))).sorted()
    }

    private var days: [DaySection] {
        let shown = agenda.events.filter { calendar == nil || $0.calendar == calendar }
        return Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.start) }
            .map { DaySection(id: $0.key, events: $0.value) }
            .sorted { $0.id < $1.id }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Aurora()
                ScrollView {
                    VStack(spacing: 12) {
                        if !agenda.canReadEvents || !agenda.canReadReminders {
                            Button("Permitir calendario y recordatorios", systemImage: "calendar.badge.plus") {
                                Task { await agenda.load(ask: true) }
                            }
                            .buttonStyle(.glassProminent)
                        }
                        if !late.isEmpty {
                            SectionTitle(text: "Atrasados")
                            reminders(late, .red)
                        }
                        if late.count < agenda.reminders.count {
                            SectionTitle(text: "Recordatorios")
                            reminders(agenda.reminders.filter { !isLate($0) }, nil)
                        }
                        if calendars.count > 1 { chips }
                        if !days.isEmpty { timeline }
                    }
                    .padding(.horizontal)
                }
                .refreshable { await agenda.load(ask: false) }
            }
            .navigationTitle("Agenda")
            .sensoryFeedback(.success, trigger: completed)
            .sensoryFeedback(.selection, trigger: calendar)
            .task { await agenda.load(ask: false) }
        }
    }

    private func title(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Hoy" }
        if Calendar.current.isDateInTomorrow(day) { return "Mañana" }
        return day.formatted(.dateTime.weekday(.abbreviated)).capitalized
    }

    private var late: [ReminderItem] { agenda.reminders.filter { isLate($0) } }

    /// Muchos recordatorios solo tienen día: los de hoy todavía no están atrasados.
    private func isLate(_ reminder: ReminderItem) -> Bool {
        reminder.due.map { $0 < Calendar.current.startOfDay(for: .now) } == true
    }

    /// Con qué se cruza un evento: otro evento o una clase.
    private func clash(_ event: EventItem) -> String? {
        guard !event.allDay else { return nil }
        let other = agenda.events.first { item in
            item.id != event.id && !item.allDay && item.start < event.end && event.start < item.end
        }
        if let other { return other.title }
        guard school.data.exams(on: event.start).isEmpty else { return nil }
        let slot = school.data.blocks.slots(on: event.start).first { slot in
            !slot.block.isBreak && slot.start < event.end && event.start < slot.end
        }
        return slot?.block.subject
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer {
                HStack {
                    chip("Todos", nil)
                    ForEach(calendars, id: \.self) { name in chip(name, name) }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func chip(_ label: String, _ value: String?) -> some View {
        let selected = calendar == value
        let glass = selected ? Glass.regular.tint(.blue.opacity(0.7)) : Glass.regular
        return Button {
            withAnimation(.bouncy) { calendar = value }
        } label: {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(glass.interactive(), in: .capsule)
    }

    private func reminders(_ items: [ReminderItem], _ tint: Color?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(items) { reminder in
                HStack {
                    Button {
                        completed += 1
                        withAnimation(.bouncy) { agenda.complete(reminder.id) }
                    } label: {
                        Image(systemName: "circle")
                            .font(.title3)
                            .foregroundStyle(Theme.color(reminder.list))
                            .frame(width: 32, height: 32)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Completar")
                    Text(reminder.title).font(.subheadline)
                    Spacer()
                    if let due = reminder.due {
                        Pill(text: Calendar.current.isDateInToday(due) ? "Hoy" : due.formatted(.dateTime.day().month(.abbreviated)),
                             color: tint ?? .cyan)
                    }
                }
            }
        }
        .card(tint)
    }

    /// Todos los días en una tarjeta: la fecha a la izquierda y sus eventos al lado.
    private var timeline: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(days) { day in
                if day.id != days.first?.id { Divider().opacity(0.4) }
                line(day)
            }
        }
        .card()
    }

    private func line(_ day: DaySection) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title(day.id)).font(.caption.weight(.semibold))
                    .foregroundStyle(Calendar.current.isDateInToday(day.id) ? Color.cyan : Color.secondary)
                Text(day.id.formatted(.dateTime.day())).font(.system(.title2, design: .rounded, weight: .heavy))
                Text(day.id.formatted(.dateTime.month(.abbreviated))).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(day.events) { event in
                    row(event)
                }
            }
        }
    }

    /// Al tocarlo se despliegan el calendario y cuánto falta.
    private func row(_ event: EventItem) -> some View {
        let open = expanded == event.id
        let other = clash(event)
        var time = "Todo el día"
        if !event.allDay {
            let from = event.start.formatted(date: .omitted, time: .shortened)
            let to = event.end.formatted(date: .omitted, time: .shortened)
            time = "\(from) – \(to)"
        }
        return HStack(spacing: 12) {
            Capsule().fill(event.color.gradient).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title).font(.subheadline.weight(.semibold)).lineLimit(open ? nil : 1)
                Text(time).font(.caption).foregroundStyle(.secondary)
                if open {
                    HStack {
                        Pill(text: event.calendar, color: event.color)
                        Pill(text: event.start.formatted(.relative(presentation: .named)), color: .cyan)
                    }
                }
            }
            Spacer(minLength: 0)
            if let other {
                Pill(text: open ? "Con \(other)" : "Se cruza", color: .orange)
            }
        }
        .opacity(event.end < .now ? 0.45 : 1)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(.rect)
        .onTapGesture {
            withAnimation(.bouncy) { expanded = open ? nil : event.id }
        }
    }
}
