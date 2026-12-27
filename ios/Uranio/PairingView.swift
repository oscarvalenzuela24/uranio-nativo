import AVFoundation
import SwiftUI
import Vision
import VisionKit

/// Contenido del QR: `uranio://pair?host=192.168.1.20:8787&code=…`
struct Pairing: Equatable {
    let address: String
    let code: String

    init?(url: URL) {
        guard url.scheme == "uranio", url.host() == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let address = items.first(where: { $0.name == "host" })?.value,
              let code = items.first(where: { $0.name == "code" })?.value,
              Self.isLocal(address) else { return nil }
        self.address = address
        self.code = code
    }

    /// Solo direcciones de la red de casa: un QR ajeno no puede mandar tus datos a internet.
    static func isLocal(_ address: String) -> Bool {
        guard address.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-:".contains($0)) }) else { return false }
        let host = address.split(separator: ":").first.map(String.init) ?? ""
        if host.hasSuffix(".local") { return true }
        let pieces = host.split(separator: ".")
        let parts = pieces.compactMap { UInt8($0) }
        guard pieces.count == 4, parts.count == 4 else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        return parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31
    }
}

struct PCView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PCClient.self) private var pc
    @Environment(TaskStore.self) private var tasks
    @Environment(AgendaStore.self) private var agenda
    @Environment(SchoolStore.self) private var school
    @State private var scanning = false
    @State private var note = ""

    var body: some View {
        @Bindable var pc = pc
        Form {
            Section {
                VStack(spacing: 14) {
                    Image(systemName: pc.isPaired ? "checkmark.circle.fill" : "qrcode.viewfinder")
                        .font(.system(size: 64))
                        .foregroundStyle(pc.isPaired ? Color.green : Color.cyan)
                        .contentTransition(.symbolEffect(.replace))
                    Text(pc.isPaired ? "PC vinculada" : "Abre Uranio en tu PC y escanea su código")
                        .multilineTextAlignment(.center)
                    if !pc.status.isEmpty { Text(pc.status).font(.caption).foregroundStyle(.secondary) }
                    Button("Escanear QR", systemImage: "camera") { Task { await openScanner() } }
                        .buttonStyle(.glassProminent)
                    if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.orange) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section {
                Button("Sincronizar ahora", systemImage: "arrow.triangle.2.circlepath") {
                    Task {
                        await agenda.load(ask: true)
                        await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data)
                    }
                }
                .disabled(!pc.isPaired)
            }

            Section {
                TextField("Dirección (192.168.1.20:8787)", text: $pc.address)
                    .keyboardType(.numbersAndPunctuation)
                TextField("Código", text: $pc.code)
            } header: {
                Text("A mano")
            } footer: {
                Text("Usa solo tu Wi-Fi de confianza: la conexión no va cifrada.")
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
        .backdropList()
        .navigationTitle("Tu PC")
        .toolbar { Button("Listo") { dismiss() } }
        .sheet(isPresented: $scanning) {
            QRScanner { text in
                scanning = false
                if let url = URL(string: text), let pairing = Pairing(url: url) {
                    note = ""
                    pc.pair(pairing)
                    Task {
                        await agenda.load(ask: true)
                        await pc.sync(tasks: tasks.tasks, agenda: agenda, school: school.data)
                    }
                } else {
                    note = "Ese QR no es de Uranio."
                }
            }
            .ignoresSafeArea()
        }
    }

    private func openScanner() async {
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        if allowed && DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
            scanning = true
        } else {
            note = "Sin acceso a la cámara. También puedes escanear con la app Cámara."
        }
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        private var done = false

        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let text = barcode.payloadStringValue, !done {
                    done = true
                    dataScanner.stopScanning()
                    found(text)
                }
            }
        }
    }
}
