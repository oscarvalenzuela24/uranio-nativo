import CryptoKit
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
    /// Vinculación leída de un QR, a la espera de que la confirmes.
    var pending: Pairing?

    var isPaired: Bool { !address.isEmpty && !code.isEmpty }

    func pair(_ pairing: Pairing) {
        address = pairing.address
        code = pairing.code
        status = "Vinculada"
    }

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
        // Para el simulador de la PC.
        let goal: Double
        let points: Double
        let pending: Double
    }

    func sync(tasks: [TaskItem], agenda: AgendaStore, school: SchoolData) async {
        guard isPaired else { return }
        status = "Sincronizando…"
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            // Lo que no tiene permiso no se manda, para no borrar lo que ya está en la PC.
            let grades = school.grades.filter { !$0.parts.isEmpty }
                .map {
                    GradeSummary(subject: $0.subject, average: $0.average, outlook: $0.outlook,
                                 goal: $0.goal, points: $0.points, pending: $0.pending)
                }
            let payload = Payload(tasks: tasks,
                                  events: agenda.canReadEvents ? agenda.events : nil,
                                  reminders: agenda.canReadReminders ? agenda.reminders : nil,
                                  schedule: school.blocks,
                                  exams: school.upcomingExams,
                                  grades: grades,
                                  absences: school.absences)
            let body = try encoder.encode(payload)
            try await verify()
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
        try await verify()
        var request = try request("/api/upload", ["kind": kind, "name": name])
        request.httpMethod = "PUT"
        request.timeoutInterval = 600
        let (_, response) = try await URLSession.shared.upload(for: request, fromFile: file)
        try check(response)
    }

    func upload(data: Data, name: String, kind: String) async throws {
        try await verify()
        var request = try request("/api/upload", ["kind": kind, "name": name])
        request.httpMethod = "PUT"
        request.timeoutInterval = 600
        let (_, response) = try await URLSession.shared.upload(for: request, from: data)
        try check(response)
    }

    func outbox() async throws -> [RemoteFile] {
        try await verify()
        let (data, response) = try await URLSession.shared.data(for: try request("/api/outbox"))
        try check(response)
        return try JSONDecoder().decode([RemoteFile].self, from: data)
    }

    /// Guarda en Documentos/Recibidos, visible desde la app Archivos.
    func download(_ name: String) async throws -> URL {
        try await verify()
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

    /// La PC demuestra que conoce el código antes de recibirlo: en otra red,
    /// un equipo con la misma dirección no puede quedarse con tus datos.
    private func verify() async throws {
        let nonce = UUID().uuidString
        var hello = try request("/api/hello", ["nonce": nonce])
        hello.setValue(nil, forHTTPHeaderField: "X-Uranio-Code")
        let (data, response) = try await URLSession.shared.data(for: hello)
        try check(response)
        let proof = try JSONDecoder().decode([String: String].self, from: data)["proof"]
        let key = SymmetricKey(data: Data(code.trimmingCharacters(in: .whitespaces).lowercased().utf8))
        let expected = HMAC<SHA256>.authenticationCode(for: Data("uranio:\(nonce)".utf8), using: key)
            .map { String(format: "%02x", $0) }
            .joined()
        guard proof == expected else { throw AppError("Ese equipo no es tu PC vinculada.") }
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
