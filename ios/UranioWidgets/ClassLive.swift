import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private extension Lesson {
    var color: Color { isExam ? .orange : Theme.color(subject) }
    var over: String { isExam ? "Examen en" : room.isEmpty ? "Ahora" : room }
    var limit: String { isExam ? "Empieza a las \(Plan.clock(end))" : "Hasta las \(Plan.clock(end))" }
}

struct ClassLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClassAttributes.self) { context in
            LockScreen(lesson: context.state, finished: context.isStale)
                .activityBackgroundTint(Theme.ink.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: "uranio://inicio"))
        } dynamicIsland: { context in
            let lesson = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.isStale ? "Terminó" : lesson.over).font(.caption.weight(.semibold)).foregroundStyle(lesson.color)
                        Text(lesson.subject).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale {
                        Remaining(lesson: lesson).font(.title2.weight(.medium)).frame(maxWidth: 90, alignment: .trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Footer(lesson: lesson, finished: context.isStale)
                }
            } compactLeading: {
                HStack(spacing: 5) {
                    Capsule().fill(lesson.color).frame(width: 4, height: 16)
                    Text(lesson.isExam ? "Examen" : lesson.room.isEmpty ? String(lesson.subject.prefix(6)) : lesson.room)
                        .font(.caption.weight(.semibold)).lineLimit(1).frame(maxWidth: 58)
                }
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "checkmark").foregroundStyle(lesson.color)
                } else {
                    Remaining(lesson: lesson).font(.caption.weight(.semibold)).foregroundStyle(lesson.color).frame(maxWidth: 48)
                }
            } minimal: {
                ProgressView(timerInterval: lesson.start...lesson.end, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                    .progressViewStyle(.circular)
                    .tint(lesson.color)
            }
            .keylineTint(lesson.color)
            .widgetURL(URL(string: "uranio://inicio"))
        }
    }
}

private struct Remaining: View {
    let lesson: Lesson

    var body: some View {
        Text(timerInterval: lesson.start...lesson.end, countsDown: true)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

private struct LockScreen: View {
    let lesson: Lesson
    let finished: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(finished ? "Terminó" : lesson.over).font(.subheadline.weight(.semibold)).foregroundStyle(lesson.color)
                    Text(lesson.subject).font(.title3.weight(.bold)).lineLimit(2).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 12)
                if !finished { Remaining(lesson: lesson).font(.system(size: 34, weight: .light)).frame(maxWidth: 120, alignment: .trailing) }
            }
            Footer(lesson: lesson, finished: finished)
        }
        .foregroundStyle(.white)
        .padding(16)
    }
}

private struct Footer: View {
    let lesson: Lesson
    let finished: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !finished {
                ProgressView(timerInterval: lesson.start...lesson.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(lesson.color)
            }
            HStack {
                Text(lesson.next.isEmpty ? (finished ? "Era lo último de hoy" : lesson.limit) : "Sigue \(lesson.next)")
                    .font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 8)
                if finished {
                    Button(intent: NextClassIntent()) {
                        Text(lesson.next.isEmpty ? "Quitar" : "Actualizar").font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(lesson.color)
                } else if !lesson.next.isEmpty {
                    Text(lesson.limit).font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
        }
    }
}
