import Foundation

func check(_ ok: Bool, _ message: String) {
    if !ok {
        print("FALLA: \(message)")
        exit(1)
    }
}

// Horario pegado, con dos clases en la misma línea.
let parsed = ScheduleParser.parse("""
Lunes
7:00 - 7:50 Matemáticas (A-101) - Prof. Uno8:00 - 8:50 Física Lab. Química 1
RECESO 9:30-10:00
10:00 - 10:50 Laboratorio de Ciencias
Miércoles
7:00 – 7:50 Mate 2 - Álgebra - Prof. Dos
""")
let blocks = parsed.blocks
check(parsed.warnings.isEmpty, "avisos: \(parsed.warnings)")
check(blocks.count == 5, "bloques: \(blocks)")
check(blocks[0].subject == "Matemáticas" && blocks[0].room == "A-101" && blocks[0].teacher == "Prof. Uno", "primero: \(blocks[0])")
check(blocks[1].subject == "Física" && blocks[1].room == "Lab Química 1", "salón: \(blocks[1])")
check(blocks[2].isBreak && blocks[2].start == "9:30", "receso: \(blocks[2])")
check(blocks[3].subject == "Laboratorio de Ciencias", "nombre: \(blocks[3])")
check(blocks[4].day == 3 && blocks[4].subject == "Mate 2 - Álgebra", "miércoles: \(blocks[4])")

// Grupos de tareas.
let noon = Date(timeIntervalSince1970: 1_900_000_000)
func group(_ days: Double) -> Urgency {
    TaskItem(id: "x", title: "x", due: noon.addingTimeInterval(days * 86400)).urgency(at: noon)
}
check(group(-8) == .stale && group(-1) == .now && group(1) == .now, "urgencia cercana")
check(group(5) == .week && group(9) == .later, "urgencia lejana")
check(TaskItem(id: "x", title: "x").urgency(at: noon) == .undated, "sin fecha")

// Un entreno movido cuenta una vez; dos citas iguales a distinta hora, dos.
let midnight = Calendar.current.startOfDay(for: noon)
func event(_ calendar: String, _ hour: Double) -> EventItem {
    let start = midnight.addingTimeInterval(hour * 3600)
    return EventItem(id: "\(calendar)\(hour)", title: "A", start: start, end: start.addingTimeInterval(3600),
                     allDay: false, calendar: calendar)
}
let kept = [event("Peta", 12), event("Peta", 13), event("Casa", 14), event("Casa", 16)].withoutRepeats()
check(kept.map(\.id) == ["Peta13.0", "Casa14.0", "Casa16.0"], "repetidos: \(kept.map(\.id))")

// Clases, exámenes y avisos.
let monday = Calendar.current.date(from: DateComponents(year: 2030, month: 3, day: 4, hour: 6))!
var plan = SchoolData()
plan.blocks = [
    ClassBlock(day: 1, order: 1, start: "7:00", end: "7:50", subject: "Física", room: "A-1"),
    ClassBlock(day: 1, order: 2, start: "7:50", end: "8:40", subject: "Física", room: "A-1"),
    ClassBlock(day: 1, order: 3, start: "8:40", end: "9:30", subject: "Arte", room: "A-1"),
    ClassBlock(day: 1, order: 4, start: "9:30", end: "10:00", isBreak: true),
    ClassBlock(day: 1, order: 5, start: "10:00", end: "10:50", subject: "Inglés", room: "B-2"),
    ClassBlock(day: 2, order: 1, start: "7:00", end: "7:50", subject: "Arte", room: "A-1"),
]
plan.exams = [Exam(date: "2030-03-05", time: "09:00", subject: "Química")]
plan.absences = [Absence(subject: "Inglés", limit: 5, count: 4)]
let lessons = Plan.lessons(plan.blocks, plan.exams, from: monday, days: 2)
check(lessons.map(\.subject) == ["Física", "Arte", "Inglés", "Química"], "clases: \(lessons)")
check(lessons[0].next == "Arte · 8:40 · A-1", "sigue: \(lessons[0].next)")
check(lessons[3].isExam && Plan.clock(lessons[3].end) == "9:00", "examen: \(lessons[3])")
let notices = Plan.classAlerts(plan, from: monday, lead: 10)
check(notices.filter { $0.date < monday.addingTimeInterval(86400) }.map(\.target) == ["Física", "Inglés"], "avisos: \(notices)")
check(notices[1].body == "Salón B-2 · Empieza a las 10:00 · Solo te queda 1 falta", "aviso: \(notices[1].body)")
let work = DueItem(id: "1", title: "Maqueta", course: "", due: monday.addingTimeInterval(86400))
let nights = Plan.nightAlerts(plan, [work], from: monday)
check(nights.first?.body == "Examen de Química a las 9:00\nEntrega: Maqueta", "noche: \(nights)")

// Importación de la base anterior.
guard let legacy = Legacy.read(database: URL(fileURLWithPath: CommandLine.arguments[1])) else {
    print("FALLA: no se abrió la base")
    exit(1)
}
check(legacy.manualTasks.count == 1 && legacy.manualTasks[0].title == "Maqueta", "tareas: \(legacy.manualTasks)")
let due = legacy.manualTasks[0].due
check(due.map { Calendar.current.component(.hour, from: $0) } == 18, "hora: \(String(describing: due))")
check(legacy.doneIDs == ["c1"], "entregadas: \(legacy.doneIDs)")
let school = legacy.school
check(school.blocks.count == 1 && school.blocks[0].room == "A-1", "horario: \(school.blocks)")
check(school.absences.first?.count == 3 && school.absences.first?.limit == 10, "faltas: \(school.absences)")
check(school.grades.first?.parts.count == 2, "rubros: \(school.grades)")
check(school.grades.first?.outlook == "Necesitas 63.3 en lo que falta.", "meta: \(school.grades.first?.outlook ?? "")")
check(school.exams.first?.date == "2030-03-05", "exámenes: \(school.exams)")
print("Horario e importación: OK")
