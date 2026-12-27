import Foundation

/// Classroom en solo lectura: cursos activos, sus trabajos y tus entregas.
struct Classroom {
    let token: String

    private struct Course: Decodable { let id: String; let name: String? }
    private struct DueDate: Decodable { let year: Int?; let month: Int?; let day: Int? }
    private struct DueTime: Decodable { let hours: Int?; let minutes: Int? }
    private struct Work: Decodable {
        let id: String
        let title: String?
        let description: String?
        let alternateLink: String?
        let updateTime: String?
        let dueDate: DueDate?
        let dueTime: DueTime?
    }
    private struct Submission: Decodable { let courseWorkId: String?; let state: String? }

    private struct Page: Decodable {
        let courses: [Course]?
        let courseWork: [Work]?
        let studentSubmissions: [Submission]?
        let nextPageToken: String?
    }

    func tasks() async throws -> [TaskItem] {
        var courses: [Course] = []
        for page in try await pages("courses", ["courseStates": "ACTIVE"]) { courses += page.courses ?? [] }
        var result: [TaskItem] = []
        for course in courses {
            var works: [Work] = []
            for page in try await pages("courses/\(course.id)/courseWork", ["courseWorkStates": "PUBLISHED"]) {
                works += page.courseWork ?? []
            }
            // Una sola petición con todas tus entregas del curso.
            let submissions = (try? await pages("courses/\(course.id)/courseWork/-/studentSubmissions", ["userId": "me"])) ?? []
            var delivered = Set<String>()
            for page in submissions {
                for submission in page.studentSubmissions ?? [] {
                    let state: String = submission.state ?? ""
                    if let id = submission.courseWorkId, state == "TURNED_IN" || state == "RETURNED" {
                        delivered.insert(id)
                    }
                }
            }
            for work in works {
                result.append(Self.item(work, course: course, delivered: delivered.contains(work.id)))
            }
        }
        return Self.recent(result)
    }

    private static func item(_ work: Work, course: Course, delivered: Bool) -> TaskItem {
        var item = TaskItem(id: work.id, title: work.title ?? "Sin título")
        item.details = work.description ?? ""
        item.course = course.name ?? ""
        item.due = deadline(work)
        item.done = delivered
        item.link = work.alternateLink.flatMap { URL(string: $0) }
        item.updated = work.updateTime ?? ""
        return item
    }

    private func pages(_ path: String, _ query: [String: String]) async throws -> [Page] {
        var result: [Page] = []
        var next: String?
        repeat {
            var components = URLComponents(string: "https://classroom.googleapis.com/v1/\(path)")!
            var items: [URLQueryItem] = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            items.append(URLQueryItem(name: "pageSize", value: "100"))
            if let next { items.append(URLQueryItem(name: "pageToken", value: next)) }
            components.queryItems = items
            var request = URLRequest(url: components.url!, timeoutInterval: 20)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw AppError("Classroom respondió con error \(status).") }
            let page = try JSONDecoder().decode(Page.self, from: data)
            result.append(page)
            next = page.nextPageToken
        } while next != nil && result.count < 10
        return result
    }

    /// Google entrega fecha y hora en UTC. Sin hora, se toma el final del día local.
    private static func deadline(_ work: Work) -> Date? {
        guard let date = work.dueDate, let year = date.year, let month = date.month, let day = date.day else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if let time = work.dueTime {
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return calendar.date(from: DateComponents(year: year, month: month, day: day,
                                                      hour: time.hours ?? 0, minute: time.minutes ?? 0))
        }
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 23, minute: 59))
    }

    /// Fuera lo viejo: vencidas hace más de 30 días (entregadas) o 60 (pendientes),
    /// y de los avisos sin fecha solo el más reciente de cada curso.
    private static func recent(_ tasks: [TaskItem]) -> [TaskItem] {
        var undated = Set<String>()
        return tasks.sorted { $0.updated > $1.updated }.filter { task in
            guard let due = task.due else { return undated.insert(task.course).inserted }
            let days: Double = task.done ? 30 : 60
            return due > Date.now.addingTimeInterval(-days * 86400)
        }
    }
}
