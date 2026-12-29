import UIKit
import Photos
import ImageIO
import UniformTypeIdentifiers
import BackgroundTasks
import UserNotifications

/// Prépare les copies allégées (JPEG 1 600 px) des photos à ranger, côté iPhone,
/// pour que le rangement continue quand on quitte l'appli ou qu'on verrouille l'iPhone.
/// - iOS 26 et plus : tâche « continue » d'Apple (avec sa jauge de progression) ;
/// - avant : quelques minutes de sursis, puis la suite quand l'iPhone le permet (souvent la nuit, en charge).
/// La page reprend ensuite ces copies toutes prêtes : instantané.
final class Preparateur: @unchecked Sendable {
    static let shared = Preparateur()
    static let idContinu = "ClicandClap.rangement"
    static let idNuit = "ClicandClap.rangement.nuit"

    struct Element: Codable, Hashable { let id: String; let c: Double }

    private let verrou = NSLock()
    private var liste: [Element] = []
    private var travail: Task<Void, Never>?
    private var faits = 0
    private var total = 0

    let dossier: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("legers", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private var fichierListe: URL { dossier.appendingPathComponent("a-preparer.json") }

    private init() {
        if let d = try? Data(contentsOf: fichierListe), let l = try? JSONDecoder().decode([Element].self, from: d) { liste = l }
    }

    // ----------------------------------------------------------------- enregistrement (au lancement de l'appli)
    func enregistrer() {
        if #available(iOS 26.0, *) {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.idContinu, using: nil) { tache in
                self.executer(tache)
            }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.idNuit, using: nil) { tache in
            self.executer(tache)
        }
    }

    // ----------------------------------------------------------------- copies prêtes
    private func nomSur(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }
    private func fichiers(_ id: String) -> (URL, URL) {
        let b = nomSur(id)
        return (dossier.appendingPathComponent(b + ".jpg"), dossier.appendingPathComponent(b + ".json"))
    }

    /// Copie déjà prête pour cette photo ? On la rend et on l'efface (la page la garde de son côté).
    func prendre(id: String) -> [String: Any]? {
        let (j, m) = fichiers(id)
        guard let data = try? Data(contentsOf: j), let md = try? Data(contentsOf: m),
              let meta = try? JSONSerialization.jsonObject(with: md) as? [String: Any] else { return nil }
        try? FileManager.default.removeItem(at: j)
        try? FileManager.default.removeItem(at: m)
        verrou.lock(); liste.removeAll { $0.id == id }; verrou.unlock()
        var r = meta
        r["b64"] = data.base64EncodedString()
        return r
    }

    func etat() -> [String: Any] {
        verrou.lock(); defer { verrou.unlock() }
        return ["restants": liste.count, "faits": faits, "total": total, "enCours": travail != nil]
    }

    // ----------------------------------------------------------------- demande de la page : préparer ces photos
    func ajouter(_ L: [Element]) {
        verrou.lock()
        var deja = Set(liste)
        for e in L where !deja.contains(e) { liste.append(e); deja.insert(e) }
        total = liste.count; faits = 0
        verrou.unlock()
        sauver()
        demanderNotification()
        demarrer()
    }

    private func sauver() {
        verrou.lock(); let l = liste; verrou.unlock()
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: fichierListe, options: .atomic) }
    }

    private func demarrer() {
        verrou.lock(); let actif = travail != nil; let vide = liste.isEmpty; verrou.unlock()
        if actif || vide { return }
        programmerNuit()
        if #available(iOS 26.0, *) {
            let req = BGContinuedProcessingTaskRequest(identifier: Self.idContinu,
                                                       title: "Rangement des photos",
                                                       subtitle: "Clic&Clap prépare vos photos")
            req.strategy = .fail
            do { try BGTaskScheduler.shared.submit(req); return } catch { /* refusé : on continue sans */ }
        }
        // Sans tâche continue : on travaille tout de suite, avec le sursis que l'iPhone accorde en arrière-plan
        DispatchQueue.main.async {
            var sursis: UIBackgroundTaskIdentifier = .invalid
            sursis = UIApplication.shared.beginBackgroundTask(withName: "rangement") {
                self.arreter()
                UIApplication.shared.endBackgroundTask(sursis); sursis = .invalid
            }
            let ok = self.lancer({ _, _ in }, fin: {
                DispatchQueue.main.async { if sursis != .invalid { UIApplication.shared.endBackgroundTask(sursis); sursis = .invalid } }
            })
            if !ok && sursis != .invalid { UIApplication.shared.endBackgroundTask(sursis); sursis = .invalid }
        }
    }

    private func programmerNuit() {
        let req = BGProcessingTaskRequest(identifier: Self.idNuit)
        req.requiresExternalPower = false
        req.requiresNetworkConnectivity = false
        try? BGTaskScheduler.shared.submit(req)
    }

    private func executer(_ tache: BGTask) {
        var progres: (Int, Int) -> Void = { _, _ in }
        if #available(iOS 26.0, *), let t = tache as? BGContinuedProcessingTask {
            progres = { f, n in
                t.progress.totalUnitCount = Int64(max(n, 1))
                t.progress.completedUnitCount = Int64(f)
            }
        }
        tache.expirationHandler = { self.arreter() }
        let demarre = lancer(progres, fin: {
            tache.setTaskCompleted(success: true)
        })
        if !demarre { tache.setTaskCompleted(success: true) }
    }

    private func arreter() {
        verrou.lock(); let t = travail; verrou.unlock()
        t?.cancel()
        sauver()
    }

    /// Lance le travail s'il n'est pas déjà en cours. Renvoie false s'il n'y a rien à faire ou si un travail tourne déjà.
    @discardableResult
    private func lancer(_ progres: @escaping (Int, Int) -> Void, fin: @escaping () -> Void) -> Bool {
        verrou.lock()
        if travail != nil || liste.isEmpty { verrou.unlock(); return false }
        total = max(total, liste.count)
        travail = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.boucle(progres)
            self.verrou.lock(); self.travail = nil; let reste = self.liste.count; self.verrou.unlock()
            self.sauver()
            if reste == 0 { self.notifierFin() } else { self.programmerNuit() }
            fin()
        }
        verrou.unlock()
        return true
    }

    /// On part de la fin de la liste (la page, elle, part du début) : les deux se rejoignent au milieu.
    private func boucle(_ progres: @escaping (Int, Int) -> Void) async {
        var ratees = Set<String>()
        while !Task.isCancelled {
            verrou.lock()
            let e = liste.last { !ratees.contains($0.id) }
            let n = total
            verrou.unlock()
            guard let e else { break }
            let (j, m) = fichiers(e.id)
            if !FileManager.default.fileExists(atPath: j.path) {
                do {
                    let r = try await Self.copieAllegee(id: e.id, cote: e.c)
                    try r.data.write(to: j, options: .atomic)
                    let meta: [String: Any] = ["nom": r.nom, "w": r.w, "h": r.h]
                    try JSONSerialization.data(withJSONObject: meta).write(to: m, options: .atomic)
                } catch {
                    ratees.insert(e.id)   // photo iCloud indisponible… la page la réessaiera
                    continue
                }
            }
            verrou.lock()
            liste.removeAll { $0.id == e.id }
            faits += 1
            let f = faits
            verrou.unlock()
            progres(f, n)
            if f % 50 == 0 { sauver() }
        }
    }

    // ----------------------------------------------------------------- notification de fin (si l'appli n'est pas à l'écran)
    private func demanderNotification() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifierFin() {
        DispatchQueue.main.async {
            guard UIApplication.shared.applicationState != .active else { return }
            let c = UNMutableNotificationContent()
            c.title = "Vos photos sont prêtes"
            c.body = "Ouvrez Clic&Clap pour terminer le rangement de vos albums."
            c.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "rangement-fini", content: c, trigger: nil))
        }
    }

    // ----------------------------------------------------------------- copie allégée (JPEG, avec date et lieu dans l'EXIF)
    struct Copie { let data: Data; let nom: String; let w: Int; let h: Int }

    static func copieAllegee(id: String, cote: Double) async throws -> Copie {
        guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw ErreurPont(message: "Cette photo n'est plus dans la photothèque.")
        }
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = true
        o.version = .current
        let taille = CGSize(width: cote, height: cote)
        let ui: UIImage = try await withCheckedThrowingContinuation { k in
            let fini = Verrou()
            PHImageManager.default().requestImage(for: a, targetSize: taille, contentMode: .aspectFit, options: o) { im, info in
                if let deg = info?[PHImageResultIsDegradedKey] as? Bool, deg { return }
                guard fini.premiere() else { return }
                if let im = im { k.resume(returning: im) }
                else { k.resume(throwing: ErreurPont(message: (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "image illisible")) }
            }
        }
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
        let res = PHAssetResource.assetResources(for: a)
        let r = res.first { $0.type == .photo || $0.type == .video || $0.type == .fullSizePhoto || $0.type == .fullSizeVideo } ?? res.first
        let nom = r?.originalFilename ?? (a.mediaType == .video ? "VIDEO.MOV" : "IMG.JPG")
        return Copie(data: data as Data, nom: nom, w: Int(t.width), h: Int(t.height))
    }
}

/// Petit verrou « une seule fois » (le rappel de Photos peut arriver plusieurs fois)
final class Verrou: @unchecked Sendable {
    private let l = NSLock()
    private var fait = false
    func premiere() -> Bool { l.lock(); defer { l.unlock() }; if fait { return false }; fait = true; return true }
}
