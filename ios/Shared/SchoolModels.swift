import Foundation

struct ClassBlock: Codable, Hashable, Identifiable {
    var day: Int  // 1 = lunes ... 5 = viernes
    var order: Int
    var start: String
    var end: String
    var subject = ""
    var teacher = ""
    var room = ""
    var isBreak = false
    var id: String { "\(day)-\(order)" }

    static func minutes(_ time: String) -> Int {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : 0
    }
}

struct Exam: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var date: String  // yyyy-MM-dd
    var time: String  // HH:mm
    var subject: String

    static func dayKey(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    var day: Date? {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

struct Absence: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var subject: String
    var limit = 12
    var count = 0

    var used: Double { limit > 0 ? Double(count) / Double(limit) : 0 }
}

struct GradePart: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var weight: Double  // 40 = 40 %
    var grade: Double?  // nil = pendiente
}

struct CourseGrade: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var subject: String
    var goal: Double = 70
    var parts: [GradePart] = []

    var defined: Double { parts.reduce(0) { $0 + $1.weight } }
    var evaluated: Double { parts.reduce(0) { $0 + ($1.grade == nil ? 0 : $1.weight) } }
    var pending: Double { defined - evaluated }
    var points: Double { parts.reduce(0) { $0 + ($1.grade ?? 0) * $1.weight } }
    var average: Double? { evaluated > 1e-9 ? points / evaluated : nil }

    /// Qué hace falta en lo pendiente para llegar a la meta.
    var outlook: String {
        if parts.isEmpty { return "Agrega los rubros de evaluación." }
        if pending <= 1e-9 {
            let total = points / 100
            let verdict = total >= goal - 1e-9 ? "Meta alcanzada" : "No se alcanzó la meta"
            return "\(verdict): \(String(format: "%.1f", total))"
        }
        let needed = (goal * 100 - points) / pending
        if needed <= 1e-9 { return "Ya tienes la meta asegurada." }
        if needed > 100 + 1e-9 {
            return "Ya no se alcanza: máximo posible \(String(format: "%.1f", points / 100 + pending))."
        }
        return "Necesitas \(String(format: "%.1f", needed)) en lo que falta."
    }
}

struct SchoolData: Codable, Equatable {
    var blocks: [ClassBlock] = []
    var exams: [Exam] = []
    var absences: [Absence] = []
    var grades: [CourseGrade] = []

    var isEmpty: Bool { blocks.isEmpty && exams.isEmpty && absences.isEmpty && grades.isEmpty }

    var subjects: [String] {
        Array(Set(blocks.filter { !$0.isBreak }.map(\.subject))).filter { !$0.isEmpty }.sorted()
    }

    /// Da de alta las materias del horario. Nunca borra ni reinicia contadores.
    mutating func addSubjectsFromSchedule() {
        for subject in subjects {
            if !absences.contains(where: { $0.subject == subject }) { absences.append(Absence(subject: subject)) }
            if !grades.contains(where: { $0.subject == subject }) { grades.append(CourseGrade(subject: subject)) }
        }
        absences.sort { $0.subject < $1.subject }
        grades.sort { $0.subject < $1.subject }
    }

    func blocks(on day: Int) -> [ClassBlock] {
        blocks.filter { $0.day == day }.sorted { $0.order < $1.order }
    }

    func exams(on date: Date) -> [Exam] {
        let key = Exam.dayKey(date)
        return exams.filter { $0.date == key }.sorted { $0.time < $1.time }
    }

    var upcomingExams: [Exam] {
        let today = Exam.dayKey(.now)
        return exams.filter { $0.date >= today }.sorted { ($0.date, $0.time) < ($1.date, $1.time) }
    }
}
