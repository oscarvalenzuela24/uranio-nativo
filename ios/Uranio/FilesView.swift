import SwiftUI
import UniformTypeIdentifiers

struct FilesView: View {
    @Environment(PCClient.self) private var pc
    @State private var importing = false
    @State private var remote: [RemoteFile] = []
    @State private var downloaded: [String: URL] = [:]
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                Section("Hacia la PC") {
                    Button("Elegir archivos", systemImage: "doc.badge.arrow.up") { importing = true }
                        .disabled(busy || !pc.isPaired)
                }
                Section("Desde la PC") {
                    if remote.isEmpty { Text("Nada por ahora").foregroundStyle(.secondary) }
                    ForEach(remote) { file in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(file.name)
                                Text(Int64(file.size).formatted(.byteCount(style: .file)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let url = downloaded[file.name] {
                                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                            } else {
                                Button("Descargar", systemImage: "arrow.down.circle") {
                                    Task { await download(file.name) }
                                }
                                .labelStyle(.iconOnly)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                }
                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
            }
            .navigationTitle("Archivos")
            .refreshable { await reload() }
            .task { await reload() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    Task { await send(urls) }
                }
            }
        }
    }

    private func reload() async {
        guard pc.isPaired else {
            status = "Primero vincula tu PC en la pestaña PC."
            return
        }
        do {
            remote = try await pc.outbox()
            status = ""
        } catch {
            status = error.localizedDescription
        }
    }

    private func download(_ name: String) async {
        do {
            status = "Descargando \(name)…"
            downloaded[name] = try await pc.download(name)
            status = "Guardado en Archivos › Uranio › Recibidos"
        } catch {
            status = error.localizedDescription
        }
    }

    private func send(_ urls: [URL]) async {
        busy = true
        defer { busy = false }
        var sent = 0
        do {
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                status = "Enviando \(url.lastPathComponent)…"
                try await pc.upload(file: url, name: url.lastPathComponent, kind: "archivos")
                sent += 1
            }
            status = "Enviados: \(sent)"
        } catch {
            status = "Enviados \(sent). \(error.localizedDescription)"
        }
    }
}
