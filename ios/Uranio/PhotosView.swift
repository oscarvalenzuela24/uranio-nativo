import Photos
import PhotosUI
import SwiftUI
import UIKit

struct PhotosView: View {
    @Environment(PCClient.self) private var pc
    @State private var picked: [PhotosPickerItem] = []
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection: $picked, maxSelectionCount: 50, matching: .images,
                                 preferredItemEncoding: .compatible) {
                        Label("Elegir fotos y enviar", systemImage: "photo.badge.plus")
                    }
                    Button("Enviar fotos y videos nuevos", systemImage: "arrow.up.circle") {
                        Task { await sendNew() }
                    }
                } footer: {
                    Text("«Nuevos» revisa los 50 más recientes y manda los que aún no has enviado.")
                }
                .disabled(busy || !pc.isPaired)

                if !pc.isPaired { Text("Primero vincula tu PC en la pestaña PC.") }
                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
            }
            .navigationTitle("Fotos")
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                Task { await send(items) }
            }
        }
    }

    private func send(_ items: [PhotosPickerItem]) async {
        busy = true
        defer {
            busy = false
            picked = []
        }
        let stamp = Int(Date.now.timeIntervalSince1970)
        var sent = 0
        do {
            for (index, item) in items.enumerated() {
                status = "Enviando \(index + 1) de \(items.count)…"
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                // El navegador de la PC no muestra HEIC.
                if ["heic", "heif"].contains(ext), let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.92) {
                    try await pc.upload(data: jpeg, name: "foto-\(stamp)-\(index + 1).jpg", kind: "fotos")
                } else {
                    try await pc.upload(data: data, name: "foto-\(stamp)-\(index + 1).\(ext)", kind: "fotos")
                }
                sent += 1
            }
            status = "Enviadas: \(sent)"
        } catch {
            status = "Enviadas \(sent). \(error.localizedDescription)"
        }
    }

    private func sendNew() async {
        busy = true
        defer { busy = false }
        let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard access == .authorized || access == .limited else {
            status = "Sin permiso para ver tus fotos. Actívalo en Ajustes."
            return
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 50
        var done = Set(UserDefaults.standard.stringArray(forKey: "photos.sent") ?? [])
        var pending: [PHAsset] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            if !done.contains(asset.localIdentifier) { pending.append(asset) }
        }

        var sent = 0
        do {
            for asset in pending {
                status = "Enviando \(sent + 1) de \(pending.count)…"
                try await send(asset)
                sent += 1
                done.insert(asset.localIdentifier)
                UserDefaults.standard.set(Array(done), forKey: "photos.sent")
            }
            status = pending.isEmpty ? "No hay nada nuevo." : "Enviados: \(sent)"
        } catch {
            status = "Enviados \(sent). \(error.localizedDescription)"
        }
    }

    private func send(_ asset: PHAsset) async throws {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .photo || $0.type == .video }) ?? resources.first else { return }

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let file = folder.appending(path: resource.originalFilename)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true  // las que solo están en iCloud
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options)

        let ext = file.pathExtension.lowercased()
        if ["heic", "heif"].contains(ext),
           let jpeg = UIImage(contentsOfFile: file.path)?.jpegData(compressionQuality: 0.92) {
            let name = (resource.originalFilename as NSString).deletingPathExtension + ".jpg"
            try await pc.upload(data: jpeg, name: name, kind: "fotos")
        } else {
            try await pc.upload(file: file, name: resource.originalFilename, kind: "fotos")
        }
    }
}
