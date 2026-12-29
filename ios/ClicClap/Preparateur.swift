import UIKit
import Photos
import ImageIO
import UniformTypeIdentifiers
import BackgroundTasks
import UserNotifications

/// Prépare les copies allégées (JPEG 1 600 px) des photos à ranger, côté iPhone,
/// pour que le rangement continue quand on quitte l'appli.
/// Porteurs du moteur :
/// - « ecran » : l'appli est à l'écran ;
/// - « sursis » : on vient de quitter l'appli (quelques dizaines de secondes accordées par iOS) ;
/// - « continu » : tâche continue d'iOS 26 (jauge d'Apple, continue pendant qu'on utilise d'autres applis) ;
/// - « nuit » : tâche de fond qu'iOS lance quand il le veut (souvent la nuit, en charge).
final class Preparateur: @unchecked Sendable {
    static let shared = Preparateur()
    static let idContinu = "ClicandClap.rangement"
    static let idNuit = "ClicandClap.rangement.nuit"
    typealias Element = MoteurPreparation.Element

    let moteur: MoteurPreparation
    private var sursis: UIBackgroundTaskIdentifier = .invalid
    private(set) var journal: [String] = []
    private let verrouJournal = NSLock()

    private init() {
        let dossier = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("legers", isDirectory: true)
        moteur = MoteurPreparation(dossier: dossier, paralleles: 3) { e in
            let c = try await Preparateur.copieAllegee(id: e.id, cote: e.c)
            return (c.data, ["nom": c.nom, "w": c.w, "h": c.h])
        }
        moteur.quandFini = { [weak self] in self?.notifierFin() }
    }

    func noter(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        verrouJournal.lock(); journal.append("\(f.string(from: Date())) \(s)"); if journal.count > 40 { journal.removeFirst() }; verrouJournal.unlock()
    }

    // ----------------------------------------------------------------- au lancement de l'appli
    func enregistrer() {
        if #available(iOS 26.0, *) {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.idContinu, using: nil) { [weak self] t in self?.executer(t, porteur: "continu") }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.idNuit, using: nil) { [weak self] t in self?.executer(t, porteur: "nuit") }
    }

    // ----------------------------------------------------------------- appli à l'écran / quittée
    func premierPlan() {
        finSursis()
        moteur.tenir("ecran")
    }

    func arrierePlan() {
        guard moteur.restants > 0 else { moteur.lacher("ecran"); return }
        // Sursis : iOS laisse encore travailler un moment après qu'on a quitté l'appli
        sursis = UIApplication.shared.beginBackgroundTask(withName: "Rangement des photos") { [weak self] in
            self?.noter("sursis écoulé")
            self?.moteur.lacher("sursis")
            self?.finSursis()
        }
        noter("appli quittée, \(moteur.restants) photos restantes, sursis \(sursis != .invalid ? "accordé" : "refusé")")
        if sursis != .invalid { moteur.tenir("sursis", fin: { [weak self] _ in DispatchQueue.main.async { self?.finSursis() } }) }
        moteur.lacher("ecran")
        programmerNuit()
    }

    private func finSursis() {
        if sursis != .invalid { UIApplication.shared.endBackgroundTask(sursis); sursis = .invalid }
    }

    // ----------------------------------------------------------------- la page demande de préparer des photos
    /// Renvoie ce qui a été obtenu d'iOS (affiché par la page)
    func ajouter(_ L: [Element]) -> [String: Any] {
        moteur.ajouter(L)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        if UIApplication.shared.applicationState == .active { moteur.tenir("ecran") }
        programmerNuit()
        var continu = "indisponible (iOS antérieur à 26)"
        if #available(iOS 26.0, *) {
            let req = BGContinuedProcessingTaskRequest(identifier: Self.idContinu,
                                                       title: "Rangement des photos",
                                                       subtitle: "Clic&Clap prépare vos photos")
            req.strategy = .queue
            do { try BGTaskScheduler.shared.submit(req); continu = "accepté" }
            catch { continu = "refusé : \(error.localizedDescription)" }
        }
        noter("préparation de \(L.count) photos demandée ; tâche continue \(continu)")
        return ["ok": true, "continu": continu == "accepté", "detail": continu]
    }

    private func programmerNuit() {
        let req = BGProcessingTaskRequest(identifier: Self.idNuit)
        req.requiresExternalPower = false
        req.requiresNetworkConnectivity = false
        do { try BGTaskScheduler.shared.submit(req) } catch { noter("tâche de nuit refusée : \(error.localizedDescription)") }
    }

    private func executer(_ tache: BGTask, porteur: String) {
        noter("tâche \(porteur) lancée par iOS")
        let fini = Verrou()
        let finir: (Bool) -> Void = { ok in if fini.premiere() { tache.setTaskCompleted(success: ok) } }
        var progres: ((Int64, Int64) -> Void)? = nil
        if #available(iOS 26.0, *), let t = tache as? BGContinuedProcessingTask {
            progres = { f, n in
                t.progress.totalUnitCount = n
                t.progress.completedUnitCount = min(f, n)
                t.updateTitle("Rangement des photos", subtitle: "\(f) / \(n) photos préparées")
            }
        }
        tache.expirationHandler = { [weak self] in
            self?.noter("tâche \(porteur) arrêtée par iOS")
            self?.moteur.lacher(porteur)
            finir(false)
        }
        moteur.tenir(porteur, progres: progres, fin: { [weak self] ok in
            self?.noter("tâche \(porteur) terminée (\(ok ? "tout est prêt" : "interrompue"))")
            if !ok { self?.programmerNuit() }
            finir(ok)
        })
    }

    func etat() -> [String: Any] {
        var e = moteur.etat()
        verrouJournal.lock(); e["journal"] = journal; verrouJournal.unlock()
        return e
    }

    // ----------------------------------------------------------------- notification de fin (si l'appli n'est pas à l'écran)
    private func notifierFin() {
        noter("tout est préparé")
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
            let req = PHImageManager.default().requestImage(for: a, targetSize: taille, contentMode: .aspectFit, options: o) { im, info in
                if let deg = info?[PHImageResultIsDegradedKey] as? Bool, deg { return }
                guard fini.premiere() else { return }
                if let im = im { k.resume(returning: im) }
                else { k.resume(throwing: ErreurPont(message: (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "image illisible")) }
            }
            // photo iCloud qui ne se télécharge pas : on abandonne au bout de 90 s (elle sera réessayée plus tard)
            DispatchQueue.global().asyncAfter(deadline: .now() + 90) {
                guard fini.premiere() else { return }
                PHImageManager.default().cancelImageRequest(req)
                k.resume(throwing: ErreurPont(message: "délai dépassé"))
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

/// Petit verrou « une seule fois » (un rappel peut arriver plusieurs fois)
final class Verrou: @unchecked Sendable {
    private let l = NSLock()
    private var fait = false
    func premiere() -> Bool { l.lock(); defer { l.unlock() }; if fait { return false }; fait = true; return true }
}
