import Foundation

/// Moteur de préparation des photos (Foundation seule : testable sans iPhone, voir ios/Tests/TestsMoteur.swift).
///
/// Il travaille tant qu'au moins un « porteur » le tient : l'écran (appli ouverte), le sursis accordé
/// quand on quitte l'appli, la tâche continue d'iOS 26, la tâche de nuit. Quand le dernier porteur lâche,
/// il s'arrête proprement et garde la liste pour plus tard. Chaque porteur est prévenu de la progression
/// (souvent : iOS arrête les tâches qui n'avancent pas) et de la fin.
final class MoteurPreparation: @unchecked Sendable {
    struct Element: Codable, Hashable { let id: String; let c: Double }
    typealias Fabrique = @Sendable (Element) async throws -> (Data, [String: Any])

    private struct Porteur {
        let progres: ((Int64, Int64) -> Void)?
        let fin: ((Bool) -> Void)?
    }

    let dossier: URL
    private let paralleles: Int
    private let fabrique: Fabrique
    private let verrou = NSLock()
    private var liste: [Element] = []
    private var enCours = Set<String>()
    private var ratees = Set<String>()
    private var porteurs: [String: Porteur] = [:]
    private var travail: Task<Void, Never>?
    private var faits = 0
    private var total = 0
    private var dernierProgres = Date.distantPast
    /// Appelé quand tout est préparé (pour la notification)
    var quandFini: (() -> Void)?

    init(dossier: URL, paralleles: Int = 2, fabrique: @escaping Fabrique) {
        self.dossier = dossier
        self.paralleles = max(1, paralleles)
        self.fabrique = fabrique
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: fichierListe), let l = try? JSONDecoder().decode([Element].self, from: d) { liste = l }
        total = liste.count
    }

    private var fichierListe: URL { dossier.appendingPathComponent("a-preparer.json") }

    private func nomSur(_ id: String) -> String { String(id.map { $0.isLetter || $0.isNumber ? $0 : "_" }) }
    func fichiers(_ id: String) -> (URL, URL) {
        let b = nomSur(id)
        return (dossier.appendingPathComponent(b + ".jpg"), dossier.appendingPathComponent(b + ".json"))
    }

    // ----------------------------------------------------------------- liste
    func ajouter(_ L: [Element]) {
        verrou.lock()
        var deja = Set(liste.map(\.id))
        for e in L where !deja.contains(e.id) { liste.append(e); deja.insert(e.id) }
        ratees.removeAll()
        total = faits + liste.count
        let tenu = !porteurs.isEmpty
        verrou.unlock()
        sauver()
        if tenu { lancerSiBesoin() }
    }

    var restants: Int { verrou.lock(); defer { verrou.unlock() }; return liste.count }

    func etat() -> [String: Any] {
        verrou.lock(); defer { verrou.unlock() }
        return ["restants": liste.count, "faits": faits, "total": total, "enCours": travail != nil,
                "porteurs": porteurs.keys.sorted(), "ratees": ratees.count]
    }

    func sauver() {
        verrou.lock(); let l = liste; verrou.unlock()
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: fichierListe, options: .atomic) }
    }

    /// Copie déjà prête ? On la rend et on l'efface (la page la garde de son côté).
    func prendre(id: String) -> [String: Any]? {
        let (j, m) = fichiers(id)
        guard let data = try? Data(contentsOf: j), let md = try? Data(contentsOf: m),
              var meta = (try? JSONSerialization.jsonObject(with: md)) as? [String: Any] else { return nil }
        try? FileManager.default.removeItem(at: j)
        try? FileManager.default.removeItem(at: m)
        verrou.lock(); liste.removeAll { $0.id == id }; verrou.unlock()
        meta["b64"] = data.base64EncodedString()
        return meta
    }

    // ----------------------------------------------------------------- porteurs
    /// Un porteur tient le moteur : il travaille tant qu'au moins un porteur est là.
    func tenir(_ nom: String, progres: ((Int64, Int64) -> Void)? = nil, fin: ((Bool) -> Void)? = nil) {
        verrou.lock()
        let ancien = porteurs[nom]
        porteurs[nom] = Porteur(progres: progres, fin: fin)
        let vide = liste.allSatisfy { ratees.contains($0.id) }
        let n = Int64(max(total, 1)), f = Int64(faits)
        verrou.unlock()
        ancien?.fin?(false)
        progres?(f, n)
        if vide {   // rien à faire : on rend la main tout de suite
            verrou.lock(); let p = porteurs.removeValue(forKey: nom); verrou.unlock()
            p?.fin?(true)
            return
        }
        lancerSiBesoin()
    }

    /// Le porteur s'en va (sursis écoulé, tâche expirée…). Sans porteur, le moteur s'arrête et garde la liste.
    func lacher(_ nom: String, succes: Bool = false) {
        verrou.lock()
        let p = porteurs.removeValue(forKey: nom)
        let personne = porteurs.isEmpty
        let t = travail
        verrou.unlock()
        p?.fin?(succes)
        if personne { t?.cancel(); sauver() }
    }

    var porteursActuels: [String] { verrou.lock(); defer { verrou.unlock() }; return porteurs.keys.sorted() }

    // ----------------------------------------------------------------- travail
    private func lancerSiBesoin() {
        verrou.lock()
        if travail != nil || porteurs.isEmpty { verrou.unlock(); return }
        let t = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.boucle()
            self.terminer()
        }
        travail = t
        verrou.unlock()
    }

    private func terminer() {
        verrou.lock()
        travail = nil
        let fini = liste.allSatisfy { ratees.contains($0.id) }
        let aPrevenir = fini ? porteurs : [:]
        if fini { porteurs.removeAll() }
        let relancer = !fini && !porteurs.isEmpty   // arrêté alors que quelqu'un tient encore (ne devrait pas arriver)
        verrou.unlock()
        sauver()
        if fini {
            if !aPrevenir.isEmpty || faits > 0 { quandFini?() }
            for p in aPrevenir.values { p.fin?(true) }
        } else if relancer { lancerSiBesoin() }
    }

    /// On part de la fin de la liste (la page, elle, part du début) : les deux se rejoignent au milieu.
    private func prochain() -> Element? {
        verrou.lock(); defer { verrou.unlock() }
        guard let e = liste.last(where: { !ratees.contains($0.id) && !enCours.contains($0.id) }) else { return nil }
        enCours.insert(e.id)
        return e
    }

    private func boucle() async {
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<paralleles {
                g.addTask { [weak self] in
                    while let self, !Task.isCancelled, let e = self.prochain() {
                        await self.traiter(e)
                    }
                }
            }
        }
    }

    private func traiter(_ e: Element) async {
        let (j, m) = fichiers(e.id)
        var ok = FileManager.default.fileExists(atPath: j.path)
        if !ok {
            do {
                let (data, meta) = try await fabrique(e)
                if Task.isCancelled { verrou.lock(); enCours.remove(e.id); verrou.unlock(); return }
                try data.write(to: j, options: .atomic)
                try JSONSerialization.data(withJSONObject: meta).write(to: m, options: .atomic)
                ok = true
            } catch {
                ok = false
            }
        }
        verrou.lock()
        enCours.remove(e.id)
        if ok { liste.removeAll { $0.id == e.id }; faits += 1 } else { ratees.insert(e.id) }
        let f = Int64(faits), n = Int64(max(total, faits, 1))
        let cibles = porteurs.values.compactMap(\.progres)
        let aSauver = faits % 25 == 0
        dernierProgres = Date()
        verrou.unlock()
        for p in cibles { p(f, n) }
        if aSauver { sauver() }
    }

    /// Pour les tests : attend la fin du travail en cours.
    func attendre() async {
        verrou.lock(); let t = travail; verrou.unlock()
        await t?.value
    }
}
