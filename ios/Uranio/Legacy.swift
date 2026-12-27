import Foundation
import SQLite3

/// Importa los datos de la Uranio anterior (Flutter). Al instalar encima, su base
/// `student_tasks.db` sigue en Documentos; también vale su respaldo en JSON.
struct Legacy {
    var school = SchoolData()
    var manualTasks: [TaskItem] = []
    var doneIDs: [String] = []

    private typealias Row = [String: Any]

    static func read(backup data: Data) throws -> Legacy {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Row,
              root["app"] as? String == "uranio" else {
            throw AppError("No es un respaldo de Uranio.")
        }
        func rows(_ key: String) -> [Row] { root[key] as? [Row] ?? [] }
        return convert(tasks: rows("tareas"), schedule: rows("horario"), absences: rows("asistencias"),
                       grades: rows("promedios"), exams: rows("examenes"))
    }

    static func read(database file: URL) -> Legacy? {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db = handle else { return nil }

        let parts = rows(db, "SELECT * FROM rubros_evaluacion ORDER BY id")
        let grades: [Row] = rows(db, "SELECT * FROM materia_promedios").map { subject in
            var subject = subject
            let id = subject["id"] as? Int
            subject["rubros"] = parts.filter { $0["materia_id"] as? Int == id }
            return subject
        }
        return convert(tasks: rows(db, "SELECT * FROM tasks"),
                       schedule: rows(db, "SELECT * FROM horario"),
                       absences: rows(db, "SELECT * FROM asistencias_limite"),
                       grades: grades,
                       exams: rows(db, "SELECT * FROM examenes"))
    }

    private static func rows(_ db: OpaquePointer, _ sql: String) -> [Row] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var result: [Row] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: Row = [:]
            for column in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: row[name] = sqlite3_column_double(statement, column)
                case SQLITE_TEXT: row[name] = String(cString: sqlite3_column_text(statement, column))
                default: break
                }
            }
            result.append(row)
        }
        return result
    }

    private static func text(_ value: Any?) -> String { value as? String ?? "" }
    private static func number(_ value: Any?) -> Double? { (value as? Int).map(Double.init) ?? value as? Double }
    private static func integer(_ value: Any?) -> Int { Int(number(value) ?? 0) }

    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String, text.count >= 16 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        if text.hasSuffix("Z") { formatter.timeZone = TimeZone(identifier: "UTC") }
        return formatter.date(from: String(text.prefix(16)))
    }

    private static func convert(tasks: [Row], schedule: [Row], absences: [Row], grades: [Row], exams: [Row]) -> Legacy {
        var legacy = Legacy()
        for row in tasks {
            let id = Self.text(row["id"])
            let done = integer(row["entregada"]) == 1
            if Self.text(row["origen"]) == "manual" {
                var task = TaskItem(id: id, title: Self.text(row["titulo"]))
                task.details = Self.text(row["descripcion"])
                let subject = Self.text(row["materia"])
                task.course = subject == "otras" ? "" : subject
                task.due = date(row["fecha_limite"])
                task.done = done
                task.manual = true
                legacy.manualTasks.append(task)
            } else if done {
                legacy.doneIDs.append(id)
            }
        }
        for row in schedule {
            var block = ClassBlock(day: integer(row["dia"]), order: integer(row["orden"]),
                                   start: text(row["inicio"]), end: text(row["fin"]))
            block.subject = text(row["materia"])
            block.teacher = text(row["docente"])
            block.room = text(row["salon"])
            block.isBreak = integer(row["receso"]) == 1
            legacy.school.blocks.append(block)
        }
        for row in absences {
            var absence = Absence(subject: text(row["materia_nombre"]))
            absence.limit = max(1, integer(row["limite_faltas"]))
            absence.count = integer(row["faltas_acumuladas"])
            legacy.school.absences.append(absence)
        }
        for row in grades {
            var course = CourseGrade(subject: text(row["materia_nombre"]))
            course.goal = number(row["nota_meta"]) ?? 70
            course.parts = (row["rubros"] as? [Row] ?? []).map { part in
                GradePart(name: text(part["nombre_rubro"]),
                          weight: number(part["porcentaje"]) ?? 0,
                          grade: number(part["nota_obtenida"]))
            }
            legacy.school.grades.append(course)
        }
        for row in exams {
            legacy.school.exams.append(Exam(date: text(row["fecha"]), time: text(row["hora"]), subject: text(row["materia"])))
        }
        return legacy
    }
}
