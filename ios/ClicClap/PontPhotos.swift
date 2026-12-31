import UIKit
import Photos
import PhotosUI
import AVKit
import ImageIO
import UniformTypeIdentifiers
import LocalAuthentication
import StoreKit

struct ErreurPont: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Accès à la photothèque pour l'appli : lister, lire (copie allégée ou original), lire une vidéo,
/// supprimer (vers « Supprimés récemment »), créer un album dans Photos, partager.
@MainActor
final class PontPhotos {
    weak var presentateur: UIViewController?

    func executer(_ cmd: String, _ a: [String: Any]) async throws -> Any {
        switch cmd {
        case "etat":
            return ["autorisation": Self.texte(PHPhotoLibrary.authorizationStatus(for: .readWrite))]
        case "autoriser":
            let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            return ["autorisation": Self.texte(s)]
        case "reglages":
            if let u = URL(string: UIApplication.openSettingsURLString) { await UIApplication.shared.open(u) }
            return true
        case "preparer":   // préparer ces photos côté iPhone, même appli quittée
            let L = (a["elements"] as? [[String: Any]] ?? []).compactMap { d -> Preparateur.Element? in
                guard let id = d["id"] as? String else { return nil }
                return Preparateur.Element(id: id, c: (d["c"] as? NSNumber)?.doubleValue ?? 1600)
            }
            return Preparateur.shared.ajouter(L)
        case "etatPreparation":
            return Preparateur.shared.etat()
        case "veille":   // écran allumé pendant un gros rangement (sinon l'iPhone se verrouille et tout s'arrête)
            UIApplication.shared.isIdleTimerDisabled = (a["on"] as? Bool) ?? false
            return true
        case "choisirPlus":
            if let p = presentateur { _ = await PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: p) }
            return true
        case "lister":
            return await Task.detached(priority: .userInitiated) { Self.lister() }.value
        case "image":
            guard let id = a["id"] as? String else { throw ErreurPont(message: "id manquant") }
            let cote = (a["cote"] as? NSNumber)?.doubleValue ?? 1600
            if cote <= 1600, let pret = Preparateur.shared.moteur.prendre(id: id) { return pret }   // déjà préparée en arrière-plan
            return try await image(id: id, cote: cote)
        case "original":
            guard let id = a["id"] as? String else { throw ErreurPont(message: "id manquant") }
            return try await original(id: id)
        case "lireVideo":
            guard let id = a["id"] as? String else { throw ErreurPont(message: "id manquant") }
            try await lireVideo(id: id)
            return true
        case "supprimer":
            let ids = a["ids"] as? [String] ?? []
            return try await supprimer(ids: ids)
        case "album":
            let ids = a["ids"] as? [String] ?? []
            let titre = (a["titre"] as? String) ?? "Clic&Clap"
            return try await creerAlbum(titre: titre, ids: ids)
        case "partagerFichiers":
            let L = a["fichiers"] as? [[String: Any]] ?? []
            try partagerFichiers(L)
            return true
        case "partager":
            partager(texte: a["texte"] as? String, url: a["url"] as? String)
            return true
        case "extrait":   // court extrait d'une vidéo (MP4 540p), pour les films souvenirs
            guard let id = a["id"] as? String else { throw ErreurPont(message: "id manquant") }
            let duree = min(8, max(2, (a["duree"] as? NSNumber)?.doubleValue ?? 4))
            return try await extrait(id: id, duree: duree)
        case "deverrouiller":   // verrouillage facultatif de l'appli : Face ID, Touch ID ou, à défaut, le code de l'iPhone
            return await deverrouiller(raison: (a["raison"] as? String) ?? "Déverrouiller Clic&Clap")
        case "noter":   // demande d'avis Apple (au plus 3 affichages par an, décidés par iOS) ; rien sous TestFlight
            if Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" { return false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let scene = self?.presentateur?.view.window?.windowScene, scene.activationState == .foregroundActive,
                      self?.presentateur?.presentedViewController == nil else { return }
                AppStore.requestReview(in: scene)
            }
            return true
        default:
            throw ErreurPont(message: "commande inconnue : \(cmd)")
        }
    }

    nonisolated static func texte(_ s: PHAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "complet"
        case .limited: return "limite"
        case .denied: return "refuse"
        case .restricted: return "restreint"
        case .notDetermined: return "inconnu"
        @unknown default: return "inconnu"
        }
    }

    // ----------------------------------------------------------------- liste (métadonnées seulement, rapide)
    nonisolated static func lister() -> [[String: Any]] {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        o.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let r = PHAsset.fetchAssets(with: o)
        var L: [[String: Any]] = []
        L.reserveCapacity(r.count)
        r.enumerateObjects { a, _, _ in
            var d: [String: Any] = ["id": a.localIdentifier, "v": a.mediaType == .video, "w": a.pixelWidth, "h": a.pixelHeight]
            if let c = a.creationDate { d["d"] = c.timeIntervalSince1970 * 1000 }
            if let m = a.modificationDate { d["m"] = m.timeIntervalSince1970 * 1000 }
            if let l = a.location { d["la"] = l.coordinate.latitude; d["lo"] = l.coordinate.longitude }
            if a.mediaType == .video { d["du"] = a.duration }
            if a.mediaSubtypes.contains(.photoScreenshot) { d["cap"] = true }
            if a.isFavorite { d["fav"] = true }
            L.append(d)
        }
        return L
    }

    private func asset(_ id: String) throws -> PHAsset {
        guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw ErreurPont(message: "Cette photo n'est plus dans la photothèque.")
        }
        return a
    }

    private func nomOriginal(_ a: PHAsset) -> String {
        let res = PHAssetResource.assetResources(for: a)
        let r = res.first { $0.type == .photo || $0.type == .video || $0.type == .fullSizePhoto || $0.type == .fullSizeVideo } ?? res.first
        return r?.originalFilename ?? (a.mediaType == .video ? "VIDEO.MOV" : "IMG.JPG")
    }

    // ----------------------------------------------------------------- copie allégée (JPEG, avec date et lieu dans l'EXIF)
    private func image(id: String, cote: Double) async throws -> [String: Any] {
        let a = try asset(id)
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = true
        o.version = .current
        let taille = CGSize(width: cote, height: cote)
        let ui: UIImage = try await withCheckedThrowingContinuation { k in
            var fini = false
            PHImageManager.default().requestImage(for: a, targetSize: taille, contentMode: .aspectFit, options: o) { im, info in
                if fini { return }
                if let deg = info?[PHImageResultIsDegradedKey] as? Bool, deg { return }
                fini = true
                if let im = im { k.resume(returning: im) }
                else { k.resume(throwing: ErreurPont(message: (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "image illisible")) }
            }
        }
        // on « redresse » l'image (orientation) et on la ramène à la taille voulue
        let echelle = min(1, cote / max(ui.size.width, ui.size.height))
        let t = CGSize(width: (ui.size.width * echelle).rounded(), height: (ui.size.height * echelle).rounded())
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        fmt.opaque = true
        let plat = UIGraphicsImageRenderer(size: t, format: fmt).image { _ in ui.draw(in: CGRect(origin: .zero, size: t)) }
        guard let cg = plat.cgImage else { throw ErreurPont(message: "conversion impossible") }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ErreurPont(message: "conversion impossible")
        }
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.82]
        if let c = a.creationDate {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone.current
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            let s = f.string(from: c)
            props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: s, kCGImagePropertyExifDateTimeDigitized: s]
            props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFDateTime: s, kCGImagePropertyTIFFModel: "iPhone"]
        }
        if let l = a.location {
            let la = l.coordinate.latitude, lo = l.coordinate.longitude
            props[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: abs(la), kCGImagePropertyGPSLatitudeRef: la >= 0 ? "N" : "S",
                kCGImagePropertyGPSLongitude: abs(lo), kCGImagePropertyGPSLongitudeRef: lo >= 0 ? "E" : "W"]
        }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ErreurPont(message: "conversion impossible") }
        return ["b64": (data as Data).base64EncodedString(), "nom": nomOriginal(a), "w": Int(t.width), "h": Int(t.height)]
    }

    // ----------------------------------------------------------------- original (pleine qualité, converti en JPEG si besoin, métadonnées gardées)
    private func original(id: String) async throws -> [String: Any] {
        let a = try asset(id)
        if a.mediaType == .video { throw ErreurPont(message: "Les vidéos se lisent directement depuis Photos.") }
        let o = PHImageRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .highQualityFormat
        o.version = .current
        let brut: Data = try await withCheckedThrowingContinuation { k in
            PHImageManager.default().requestImageDataAndOrientation(for: a, options: o) { d, _, _, info in
                if let d = d { k.resume(returning: d) }
                else { k.resume(throwing: ErreurPont(message: (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "original illisible")) }
            }
        }
        var data = brut
        if let src = CGImageSourceCreateWithData(brut as CFData, nil), let type = CGImageSourceGetType(src),
           (type as String) != UTType.jpeg.identifier {
            let out = NSMutableData()
            if let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImageFromSource(dest, src, 0, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
                if CGImageDestinationFinalize(dest) { data = out as Data }
            }
        }
        return ["b64": data.base64EncodedString(), "nom": nomOriginal(a)]
    }

    // ----------------------------------------------------------------- lecture vidéo (lecteur de l'iPhone)
    private func lireVideo(id: String) async throws {
        let a = try asset(id)
        let o = PHVideoRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .automatic
        let item: AVPlayerItem = try await withCheckedThrowingContinuation { k in
            PHImageManager.default().requestPlayerItem(forVideo: a, options: o) { it, info in
                if let it = it { k.resume(returning: it) }
                else { k.resume(throwing: ErreurPont(message: (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "vidéo illisible")) }
            }
        }
        let lecteur = AVPlayerViewController()
        lecteur.player = AVPlayer(playerItem: item)
        presentateur?.present(lecteur, animated: true) { lecteur.player?.play() }
    }

    // ----------------------------------------------------------------- extrait vidéo pour les films (quelques secondes, petite taille)
    private func extrait(id: String, duree: Double) async throws -> [String: Any] {
        let a = try asset(id)
        guard a.mediaType == .video else { throw ErreurPont(message: "ce n'est pas une vidéo") }
        let o = PHVideoRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .mediumQualityFormat
        let session: AVAssetExportSession = try await withCheckedThrowingContinuation { k in
            PHImageManager.default().requestExportSession(forVideo: a, options: o, exportPreset: AVAssetExportPreset960x540) { s, info in
                if let s = s { k.resume(returning: s) }
                else { k.resume(throwing: ErreurPont(message: (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "vidéo illisible")) }
            }
        }
        let total = a.duration, d = min(duree, max(1, total))
        let debut = max(0, min(total * 0.3, total - d))   // un moment au cœur de la vidéo, pas le tout début
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("extrait-\(UUID().uuidString).mp4")
        session.outputURL = url
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.timeRange = CMTimeRange(start: CMTime(seconds: debut, preferredTimescale: 600), duration: CMTime(seconds: d, preferredTimescale: 600))
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in session.exportAsynchronously { k.resume() } }
        defer { try? FileManager.default.removeItem(at: url) }
        guard session.status == .completed else { throw ErreurPont(message: session.error?.localizedDescription ?? "extrait impossible") }
        let data = try Data(contentsOf: url)
        return ["b64": data.base64EncodedString(), "duree": d]
    }

    // ----------------------------------------------------------------- suppression (l'iPhone demande confirmation ; « Supprimés récemment » 30 jours)
    private func supprimer(ids: [String]) async throws -> [String: Any] {
        let r = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        if r.count == 0 { return ["ok": true, "n": 0] }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(r) }
            return ["ok": true, "n": r.count]
        } catch {
            return ["ok": false, "n": 0, "erreur": error.localizedDescription]
        }
    }

    // ----------------------------------------------------------------- album dans l'app Photos
    private func creerAlbum(titre: String, ids: [String]) async throws -> [String: Any] {
        let r = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: titre)
            req.addAssets(r)
        }
        return ["ok": true, "n": r.count]
    }

    private func partagerFichiers(_ L: [[String: Any]]) throws {
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        var urls: [URL] = []
        for (i, f) in L.enumerated() {
            guard let b = f["b64"] as? String, let d = Data(base64Encoded: b) else { continue }
            let nom = ((f["nom"] as? String) ?? "photo-\(i).jpg").replacingOccurrences(of: "/", with: "-")
            let u = dossier.appendingPathComponent(nom)
            try d.write(to: u)
            urls.append(u)
        }
        guard !urls.isEmpty, let p = presentateur else { return }
        let a = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        a.popoverPresentationController?.sourceView = p.view
        a.popoverPresentationController?.sourceRect = CGRect(x: p.view.bounds.midX, y: p.view.bounds.midY, width: 1, height: 1)
        p.present(a, animated: true)
    }

    private func deverrouiller(raison: String) async -> [String: Any] {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Annuler"
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            return ["ok": false, "sansCode": true, "erreur": "Aucun code ni Face ID n'est configuré sur cet iPhone."]
        }
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: raison)
            return ["ok": ok]
        } catch {
            return ["ok": false, "erreur": error.localizedDescription]
        }
    }

    private func partager(texte: String?, url: String?) {
        var items: [Any] = []
        if let t = texte, !t.isEmpty { items.append(t) }
        if let s = url, let u = URL(string: s) { items.append(u) }
        guard !items.isEmpty, let p = presentateur else { return }
        let a = UIActivityViewController(activityItems: items, applicationActivities: nil)
        a.popoverPresentationController?.sourceView = p.view
        a.popoverPresentationController?.sourceRect = CGRect(x: p.view.bounds.midX, y: p.view.bounds.midY, width: 1, height: 1)
        p.present(a, animated: true)
    }
}
