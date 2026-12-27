import Foundation

/// Una clase seguida (los módulos iguales van juntos) o la hora previa a un examen.
struct Lesson: Codable, Hashable {
    var subject: String
    var room: String
    var start: Date
    /// En un examen, la hora a la que empieza.
    var end: Date
    /// Lo que sigue ese mismo día; vacío si es lo último.
    var next: String
    var isExam = false
}

struct PendingAlert {
    let id: String
    let date: Date
    let title: String
    let body: String
    var category = ""
    /// La tarea o la materia a la que se refieren los botones del aviso.
    var target = ""
}

extension Exam {
    var moment: Date? {
        let minutes = ClassBlock.minutes(time)
        return day.flatMap { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: $0) }
    }
}

extension Array where Element == ClassBlock {
    /// Las clases del día, con los módulos seguidos de la misma materia y salón en uno solo.
    func merged(on day: Date) -> [ClassSlot] {
        var result: [ClassSlot] = []
        for slot in slots(on: day) where slot.end > slot.start {
            if let last = result.last, last.block.subject == slot.block.subject, last.block.room == slot.block.room,
               last.block.isBreak == slot.block.isBreak, slot.start.timeIntervalSince(last.end) <= 600 {
                var block = last.block
                block.end = slot.block.end
                result[result.count - 1] = ClassSlot(block: block, start: last.start, end: slot.end)
            } else {
                result.append(slot)
            }
        }
        return result
    }
}

/// Qué viene y de qué conviene avisar. Sin interfaz, para poder probarlo.
enum Plan {
    /// Clases y exámenes en curso o por venir. Los días de examen no hay clases normales.
    static func lessons(_ blocks: [ClassBlock], _ exams: [Exam], from now: Date, days: Int = 8) -> [Lesson] {
        var result: [Lesson] = []
        for offset in 0..<days {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: now) else { continue }
            result += lessons(blocks, exams, on: day).filter { $0.end > now }
        }
        return result
    }

    static func lessons(_ blocks: [ClassBlock], _ exams: [Exam], on day: Date) -> [Lesson] {
        let key = Exam.dayKey(day)
        let tests = exams.filter { $0.date == key }.sorted { $0.time < $1.time }
        var result: [Lesson] = []
        if tests.isEmpty {
            result = blocks.merged(on: day).filter { !$0.block.isBreak }.map {
                Lesson(subject: $0.block.subject, room: $0.block.room, start: $0.start, end: $0.end, next: "")
            }
        } else {
            for test in tests {
                guard let moment = test.moment else { continue }
                result.append(Lesson(subject: test.subject, room: "", start: moment.addingTimeInterval(-3600),
                                     end: moment, next: "", isExam: true))
            }
        }
        for index in result.indices.dropLast() {
            let next = result[index + 1]
            let when = clock(next.isExam ? next.end : next.start)
            result[index].next = [next.subject, when, next.room].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return result
    }

    static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// Antes de la primera clase, tras un hueco y cuando toca cambiar de salón.
    static func classAlerts(_ school: SchoolData, from now: Date, lead: Int) -> [PendingAlert] {
        var alerts: [PendingAlert] = []
        var previous: Lesson?
        for lesson in lessons(school.blocks, school.exams, from: now) {
            defer { previous = lesson }
            if lesson.isExam { continue }
            if let previous, lesson.start.timeIntervalSince(previous.end) <= 300, previous.room == lesson.room { continue }
            var body = [lesson.room.isEmpty ? "" : "Salón \(lesson.room)", "Empieza a las \(clock(lesson.start))"]
            if let absence = school.absences.first(where: { $0.subject == lesson.subject }) {
                body.append(warning(absence))
            }
            alerts.append(PendingAlert(id: "class-\(Int(lesson.start.timeIntervalSince1970))",
                                       date: lesson.start.addingTimeInterval(Double(-lead * 60)),
                                       title: "\(lesson.subject) en \(lead) min",
                                       body: body.filter { !$0.isEmpty }.joined(separator: " · "),
                                       category: "class", target: lesson.subject))
        }
        return alerts
    }

    static func warning(_ absence: Absence) -> String {
        guard absence.limit > 0, absence.count > 0 else { return "" }
        let left = absence.limit - absence.count
        if left <= 0 { return "Ya no te quedan faltas" }
        if left == 1 { return "Solo te queda 1 falta" }
        return left == 2 ? "Solo te quedan 2 faltas" : ""
    }

    /// Cada noche a las 20:30, lo de mañana. Si no hay nada, no avisa.
    static func nightAlerts(_ school: SchoolData, _ due: [DueItem], from now: Date) -> [PendingAlert] {
        (0..<7).compactMap { offset -> PendingAlert? in
            guard let tonight = Calendar.current.date(byAdding: .day, value: offset, to: now),
                  let when = Calendar.current.date(bySettingHour: 20, minute: 30, second: 0, of: tonight),
                  let day = Calendar.current.date(byAdding: .day, value: 1, to: tonight) else { return nil }
            var lines: [String] = []
            let lessons = lessons(school.blocks, school.exams, on: day)
            for exam in lessons where exam.isExam {
                lines.append("Examen de \(exam.subject) a las \(clock(exam.end))")
            }
            let classes = lessons.filter { !$0.isExam }
            if let first = classes.first {
                let place = first.room.isEmpty ? "" : " en \(first.room)"
                lines.append("Empiezas a las \(clock(first.start)) con \(first.subject)\(place)")
            }
            let items = due.filter { item in item.due.map { Calendar.current.isDate($0, inSameDayAs: day) } == true }
            if items.count == 1 { lines.append("Entrega: \(items[0].title)") }
            if items.count > 1 { lines.append("\(items.count) entregas: \(items.map(\.title).joined(separator: ", "))") }
            guard !lines.isEmpty else { return nil }
            return PendingAlert(id: "night-\(Exam.dayKey(day))", date: when, title: "Mañana", body: lines.joined(separator: "\n"))
        }
    }

    /// Una semana, tres días y un día antes, a las 18:00.
    static func examAlerts(_ exams: [Exam]) -> [PendingAlert] {
        exams.flatMap { exam in
            [7, 3, 1].compactMap { days -> PendingAlert? in
                guard let day = exam.day,
                      let before = Calendar.current.date(byAdding: .day, value: -days, to: day),
                      let when = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: before) else { return nil }
                let left = days == 1 ? "Mañana" : days == 7 ? "En una semana" : "En \(days) días"
                return PendingAlert(id: "exam-\(exam.id)-\(days)", date: when, title: "\(left): examen de \(exam.subject)",
                                    body: days == 1 ? "Es a las \(exam.time). Deja listo tu material." : "Buen momento para repasar.")
            }
        }
    }
}
