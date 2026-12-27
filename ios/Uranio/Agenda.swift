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

    private var days: [DaySection] {
        Dictionary(grouping: agenda.events) { Calendar.current.startOfDay(for: $0.start) }
            .map { DaySection(id: $0.key, events: $0.value) }
            .sorted { $0.id < $1.id }
    }

    var body: some View {
        NavigationStack {
            List {
                if !agenda.canReadEvents || !agenda.canReadReminders {
                    Button("Permitir calendario y recordatorios", systemImage: "calendar.badge.plus") {
                        Task { await agenda.load(ask: true) }
                    }
                }
                if !agenda.reminders.isEmpty {
                    Section("Recordatorios") {
                        ForEach(agenda.reminders) { reminder in
                            VStack(alignment: .leading) {
                                Text(reminder.title)
                                if let due = reminder.due {
                                    Text(due.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                ForEach(days) { day in
                    Section(day.id.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                        ForEach(day.events) { event in
                            VStack(alignment: .leading) {
                                Text(event.title)
                                Text(event.allDay ? "Todo el día" : "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Agenda")
            .refreshable { await agenda.load(ask: false) }
            .task { await agenda.load(ask: false) }
        }
    }
}
