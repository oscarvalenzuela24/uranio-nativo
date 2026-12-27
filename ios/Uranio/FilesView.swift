import SwiftUI
import UniformTypeIdentifiers

struct FilesView: View {
    @Environment(PCClient.self) private var pc
    @State private var importing = false
    @State private var remote: [RemoteFile] = []
    @State private var downloaded: [String: URL] = [:]
    @State private var status = ""
    @State private var busy = false

    /// Cambia para volver a pedir la lista a la PC.
    let refresh: Int

    init(refresh: Int) { self.refresh = refresh }

    var body: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Archivos", systemImage: "folder.fill").font(.headline)
                Button("Elegir archivos") { importing = true }
                    .buttonStyle(.glassProminent)
                    .disabled(busy)
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            .card(.blue)
            SectionTitle(text: "Recibir de la PC")
            inbox
        }
        .task(id: refresh) { await reload() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await send(urls) }
            }
        }
    }

    private var inbox: some View {
        VStack(alignment: .leading, spacing: 12) {
            if remote.isEmpty {
                Text("Nada por ahora. Suelta archivos en Uranio de tu PC.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(remote) { file in
                item(file)
            }
        }
        .card(.green)
    }

    private func item(_ file: RemoteFile) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(file.name).font(.subheadline.weight(.semibold)).lineLimit(2)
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

    private func reload() async {
        guard pc.isPaired else { return }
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
