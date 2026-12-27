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
            .sorted { $0.start < $1.start }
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
                        if !agenda.reminders.isEmpty {
                            SectionTitle(text: "Recordatorios")
                            reminders
                        }
                        if calendars.count > 1 { chips }
                        ForEach(days) { day in
                            SectionTitle(text: title(day.id))
                            card(day).scrollPop()
                        }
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
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized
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

    private var reminders: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(agenda.reminders) { reminder in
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
                    if let due = reminder.due { DuePill(due: due) }
                }
            }
        }
        .card()
    }

    private func card(_ day: DaySection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(day.events) { event in
                row(event)
            }
        }
        .card()
    }

    /// Al tocarlo se despliegan el calendario y cuánto falta.
    private func row(_ event: EventItem) -> some View {
        let open = expanded == event.id
        var time = "Todo el día"
        if !event.allDay {
            let from = event.start.formatted(date: .omitted, time: .shortened)
            let to = event.end.formatted(date: .omitted, time: .shortened)
            time = "\(from) – \(to)"
        }
        return HStack(spacing: 12) {
            Capsule().fill(Theme.color(event.calendar).gradient).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title).font(.subheadline.weight(.semibold)).lineLimit(open ? nil : 1)
                Text(time).font(.caption).foregroundStyle(.secondary)
                if open {
                    HStack {
                        Pill(text: event.calendar, color: Theme.color(event.calendar))
                        Pill(text: event.start.formatted(.relative(presentation: .named)), color: .cyan)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(.rect)
        .onTapGesture {
            withAnimation(.bouncy) { expanded = open ? nil : event.id }
        }
    }
}
