import Foundation
import Observation
import SwiftUI

struct RemoteFile: Decodable, Identifiable {
    let name: String
    let size: Int
    var id: String { name }
}

/// Habla con `uranio_server.py` en la misma red Wi-Fi.
@MainActor @Observable
final class PCClient {
    var address = UserDefaults.standard.string(forKey: "pc.address") ?? "" {
        didSet { UserDefaults.standard.set(address, forKey: "pc.address") }
    }
    var code = Keychain.read("pc.code") ?? "" {
        didSet { Keychain.write("pc.code", code) }
    }
    private(set) var status = ""

    var isPaired: Bool { !address.isEmpty && !code.isEmpty }

    private struct Payload: Encodable {
        let tasks: [TaskItem]
        let events: [EventItem]?
        let reminders: [ReminderItem]?
        let schedule: [ClassBlock]
        let exams: [Exam]
        let grades: [GradeSummary]
        let absences: [Absence]
    }

    private struct GradeSummary: Encodable {
        let subject: String
        let average: Double?
        let outlook: String
    }

    func sync(tasks: [TaskItem], agenda: AgendaStore, school: SchoolData) async {
        guard isPaired else { return }
        status = "Sincronizando…"
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            // Lo que no tiene permiso no se manda, para no borrar lo que ya está en la PC.
            let grades = school.grades.filter { !$0.parts.isEmpty }
                .map { GradeSummary(subject: $0.subject, average: $0.average, outlook: $0.outlook) }
            let payload = Payload(tasks: tasks,
                                  events: agenda.canReadEvents ? agenda.events : nil,
                                  reminders: agenda.canReadReminders ? agenda.reminders : nil,
                                  schedule: school.blocks,
                                  exams: school.upcomingExams,
                                  grades: grades,
                                  absences: school.absences.filter { $0.count > 0 })
            let body = try encoder.encode(payload)
            var request = try request("/api/sync")
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let (_, response) = try await URLSession.shared.upload(for: request, from: body)
            try check(response)
            status = "Sincronizado a las \(Date.now.formatted(date: .omitted, time: .shortened))"
        } catch {
            status = error.localizedDescription
        }
    }

    func upload(file: URL, name: String, kind: String) async throws {
        var request = try request("/api/upload", ["kind": kind, "name": name])
        request.httpMethod = "PUT"
        request.timeoutInterval = 600
        let (_, response) = try await URLSession.shared.upload(for: request, fromFile: file)
        try check(response)
    }

    func upload(data: Data, name: String, kind: String) async throws {
        var request = try request("/api/upload", ["kind": kind, "name": name])
        request.httpMethod = "PUT"
        request.timeoutInterval = 600
        let (_, response) = try await URLSession.shared.upload(for: request, from: data)
        try check(response)
    }

    func outbox() async throws -> [RemoteFile] {
        let (data, response) = try await URLSession.shared.data(for: try request("/api/outbox"))
        try check(response)
        return try JSONDecoder().decode([RemoteFile].self, from: data)
    }

    /// Guarda en Documentos/Recibidos, visible desde la app Archivos.
    func download(_ name: String) async throws -> URL {
        var request = try request("/api/outbox/file", ["name": name])
        request.timeoutInterval = 600
        let (temporary, response) = try await URLSession.shared.download(for: request)
        try check(response)
        let folder = URL.documentsDirectory.appending(path: "Recibidos")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: (name as NSString).lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temporary, to: target)
        return target
    }

    private func request(_ path: String, _ query: [String: String] = [:]) throws -> URLRequest {
        let host = address.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "http://", with: "")
        guard var components = URLComponents(string: "http://\(host)"), components.host != nil else {
            throw AppError("La dirección de la PC no es válida.")
        }
        components.path = path
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = components.url else { throw AppError("La dirección de la PC no es válida.") }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(code.trimmingCharacters(in: .whitespaces), forHTTPHeaderField: "X-Uranio-Code")
        return request
    }

    private func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw AppError("El código no coincide con el de la PC.") }
        guard status == 200 else { throw AppError("La PC respondió con error \(status).") }
    }
}

struct PCView: View {
    @Environment(PCClient.self) private var pc
    @Environment(TaskStore.self) private var tasks
    @Environment(AgendaStore.self) private var agenda
    @Environment(SchoolStore.self) private var school

    var body: some View {
        @Bindable var pc = pc
        NavigationStack {
            Form {
                Section {
                    TextField("Dirección (192.168.1.20:8787)", text: $pc.address)
                        .keyboardType(.numbersAndPunctuation)
                    TextField("Código", text: $pc.code)
                } header: {
                    Text("Vincular")
                } footer: {
                    Text("Los dos datos aparecen en el dashboard de la PC. Usa solo tu Wi-Fi de confianza: la conexión no va cifrada.")
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Section {
                    Button("Sincronizar ahora", systemImage: "arrow.triangle.2.circlepath") {
                        Task {
                            await agenda.load(ask: true)
                            await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data)
                        }
                    }
                    .disabled(!pc.isPaired)
                    if !pc.status.isEmpty { Text(pc.status).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("PC")
        }
    }
}
