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
    private(set) var journal: [String] = UserDefaults.standard.stringArray(forKey: "journalRangement") ?? []
    private let verrouJournal = NSLock()
    private var continuEnCours = false      // une tâche continue (jauge d'Apple) tourne déjà
    private var derniereDemande = Date.distantPast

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
        f.dateFormat = "dd/MM HH:mm:ss"
        verrouJournal.lock(); journal.append("\(f.string(from: Date())) \(s)"); if journal.count > 60 { journal.removeFirst() }
        let copie = journal; verrouJournal.unlock()
        UserDefaults.standard.set(copie, forKey: "journalRangement")   // gardé même si iOS ferme l'appli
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
        // L'utilisateur rouvre l'appli et il reste des photos : on redemande tout de suite la jauge d'Apple,
        // pour que le rangement continue quand il la quittera de nouveau.
        if moteur.restants > 0 { _ = soumettreContinu(raison: "retour dans l'appli") }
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
        let continu = soumettreContinu(raison: "\(L.count) photos demandées")
        return ["ok": true, "continu": continu == "accepté" || continu == "déjà en cours", "detail": continu]
    }

    /// Demande à iOS 26 une tâche continue (jauge d'Apple) : elle continue appli quittée et écran verrouillé.
    /// Identifiant « ClicandClap.rangement.<numéro> » (forme générique « .* » déclarée dans Info.plist, comme l'exige iOS),
    /// avec repli sur l'identifiant fixe des versions précédentes.
    @discardableResult
    func soumettreContinu(raison: String) -> String {
        guard #available(iOS 26.0, *) else { noter("\(raison) ; tâche continue indisponible (iOS antérieur à 26)"); return "indisponible" }
        verrouJournal.lock()
        if continuEnCours || Date().timeIntervalSince(derniereDemande) < 20 { verrouJournal.unlock(); return "déjà en cours" }
        derniereDemande = Date(); verrouJournal.unlock()
        let n = moteur.restants
        func req(_ id: String) -> BGContinuedProcessingTaskRequest {
            let r = BGContinuedProcessingTaskRequest(identifier: id, title: "Rangement des photos",
                                                     subtitle: "\(n) photos à préparer")
            r.strategy = .queue
            return r
        }
        let dyn = "\(Self.idContinu).\(Int(Date().timeIntervalSince1970))"
        var res: String
        if BGTaskScheduler.shared.register(forTaskWithIdentifier: dyn, using: nil, launchHandler: { [weak self] t in self?.executer(t, porteur: "continu") }) {
            do { try BGTaskScheduler.shared.submit(req(dyn)); res = "accepté" }
            catch { res = "refusé : \(error.localizedDescription)" }
        } else { res = "enregistrement refusé" }
        if res != "accepté" {   // repli : identifiant fixe enregistré au lancement
            do { try BGTaskScheduler.shared.submit(req(Self.idContinu)); res = "accepté (identifiant fixe)" }
            catch { res += " ; identifiant fixe refusé : \(error.localizedDescription)" }
        }
        noter("\(raison) ; tâche continue \(res)")
        return res.hasPrefix("accepté") ? "accepté" : res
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
        var battement: DispatchSourceTimer? = nil
        if #available(iOS 26.0, *), let t = tache as? BGContinuedProcessingTask {
            verrouJournal.lock(); continuEnCours = true; verrouJournal.unlock()
            // iOS arrête une tâche continue dont la progression ne bouge pas : une photo iCloud peut mettre
            // une minute à arriver, alors on avance d'un petit cran toutes les 5 s (sans jamais dépasser la photo suivante).
            let etat = NSLock(); var f0: Int64 = 0, n0: Int64 = 1, cran: Int64 = 0
            let appliquer = {
                etat.lock(); let f = f0, n = max(n0, f0 + 1), c = cran; etat.unlock()
                t.progress.totalUnitCount = n * 100
                t.progress.completedUnitCount = min(n * 100, f * 100 + c)
                t.updateTitle("Rangement des photos", subtitle: "\(f) / \(n) photos préparées")
            }
            progres = { f, n in etat.lock(); if f != f0 { cran = 0 }; f0 = f; n0 = n; etat.unlock(); appliquer() }
            let b = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            b.schedule(deadline: .now() + 5, repeating: 5)
            b.setEventHandler { etat.lock(); cran = min(95, cran + 4); etat.unlock(); appliquer() }
            b.resume(); battement = b
        }
        let arreter = { [weak self] in
            battement?.cancel(); battement = nil
            if porteur == "continu" { self?.verrouJournal.lock(); self?.continuEnCours = false; self?.verrouJournal.unlock() }
        }
        tache.expirationHandler = { [weak self] in
            self?.noter("tâche \(porteur) arrêtée par iOS (\(self?.moteur.restants ?? 0) restantes)")
            arreter()
            self?.moteur.lacher(porteur)
            self?.programmerNuit()
            self?.notifierPause()
            finir(false)
        }
        moteur.tenir(porteur, progres: progres, fin: { [weak self] ok in
            self?.noter("tâche \(porteur) terminée (\(ok ? "tout est prêt" : "interrompue"))")
            arreter()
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

    /// iOS a mis le rangement en pause (appli quittée depuis longtemps, batterie faible…) : on le dit, une fois.
    private func notifierPause() {
        let n = moteur.restants
        guard n > 0 else { return }
        DispatchQueue.main.async {
            guard UIApplication.shared.applicationState != .active else { return }
            let c = UNMutableNotificationContent()
            c.title = "Rangement en pause"
            c.body = "L'iPhone a mis en pause la préparation de vos photos (\(n) restantes). Ouvrez Clic&Clap une seconde pour la relancer."
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "rangement-pause", content: c, trigger: nil))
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
