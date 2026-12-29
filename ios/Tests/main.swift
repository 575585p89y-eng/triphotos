// Tests du moteur de préparation (sans iPhone) : swiftc ClicClap/MoteurPreparation.swift Tests/main.swift -o t && ./t
import Foundation

var echecs = 0
func verifier(_ c: Bool, _ nom: String, _ detail: String = "") {
    print(c ? "✅" : "❌", nom, detail)
    if !c { echecs += 1 }
}
func dossierNeuf() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("moteur-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}
func elements(_ n: Int, _ prefixe: String = "P") -> [MoteurPreparation.Element] {
    (0..<n).map { .init(id: "\(prefixe)-\($0)/L0/001", c: $0 % 10 == 0 ? 800 : 1600) }
}
final class Compteur: @unchecked Sendable {
    private let l = NSLock(); private var v: [String: Int] = [:]
    func plus(_ k: String) { l.lock(); v[k, default: 0] += 1; l.unlock() }
    func val(_ k: String) -> Int { l.lock(); defer { l.unlock() }; return v[k] ?? 0 }
    var max: Int { l.lock(); defer { l.unlock() }; return v.values.max() ?? 0 }
}
/// Fabrique simulée : un petit délai, échecs sur demande
func fabrique(delai: UInt64 = 2_000_000, rates: Set<String> = [], compte: Compteur? = nil) -> MoteurPreparation.Fabrique {
    { e in
        compte?.plus(e.id)
        try await Task.sleep(nanoseconds: delai)
        if rates.contains(e.id) { throw NSError(domain: "test", code: 1) }
        return (Data(repeating: 7, count: 100), ["nom": "IMG_\(e.id.prefix(6)).HEIC", "w": 1600, "h": 1200])
    }
}
func attendreQue(_ cond: @escaping () -> Bool, max s: Double = 20) async -> Bool {
    let fin = Date().addingTimeInterval(s)
    while Date() < fin { if cond() { return true }; try? await Task.sleep(nanoseconds: 10_000_000) }
    return cond()
}
final class Boite<T>: @unchecked Sendable { var v: T; init(_ v: T) { self.v = v } }

func scenarioBase() async {
    let d = dossierNeuf(), c = Compteur()
    let m = MoteurPreparation(dossier: d, paralleles: 3, fabrique: fabrique(compte: c))
    let fini = Boite(0), finOK = Boite<Bool?>(nil), prog = Boite<[Int64]>([])
    m.quandFini = { fini.v += 1 }
    m.ajouter(elements(200))
    verifier(m.restants == 200, "liste enregistrée sans porteur, rien ne démarre", "\(m.restants)")
    m.tenir("ecran", progres: { f, _ in prog.v.append(f) }, fin: { finOK.v = $0 })
    _ = await attendreQue({ finOK.v != nil })
    verifier(finOK.v == true, "tout préparé, porteur prévenu")
    verifier(m.restants == 0 && fini.v == 1, "liste vide, notification de fin une fois", "restants \(m.restants), fin \(fini.v)")
    verifier(c.max == 1, "chaque photo fabriquée une seule fois")
    verifier(prog.v.last == 200, "progression jusqu'au bout", "\(prog.v.last ?? -1)")
    let fichiersJ = (try? FileManager.default.contentsOfDirectory(atPath: d.path).filter { $0.hasSuffix(".jpg") }.count) ?? 0
    verifier(fichiersJ == 200, "200 copies prêtes sur le disque", "\(fichiersJ)")
    let p = m.prendre(id: "P-5/L0/001")
    verifier(p?["b64"] != nil && p?["nom"] != nil, "la page reprend une copie prête")
    verifier(m.prendre(id: "P-5/L0/001") == nil, "une copie reprise est effacée")
}

func scenarioArret() async {
    let d = dossierNeuf()
    let m = MoteurPreparation(dossier: d, paralleles: 2, fabrique: fabrique(delai: 20_000_000))
    m.ajouter(elements(300))
    m.tenir("ecran")
    _ = await attendreQue({ m.restants < 280 })
    m.lacher("ecran")
    await m.attendre()
    let r1 = m.restants
    try? await Task.sleep(nanoseconds: 300_000_000)
    verifier(r1 > 0 && m.restants == r1, "sans porteur, le travail s'arrête", "restants \(r1)")
    let m2 = MoteurPreparation(dossier: d, paralleles: 2, fabrique: fabrique(delai: 1_000_000))
    verifier(m2.restants == r1, "la liste est retrouvée après redémarrage de l'appli", "\(m2.restants)/\(r1)")
    let ok = Boite<Bool?>(nil)
    m2.tenir("nuit", fin: { ok.v = $0 })
    _ = await attendreQue({ ok.v != nil })
    verifier(ok.v == true && m2.restants == 0, "la tâche de nuit termine le reste")
}

func scenarioRelais(_ tour: Int) async -> Bool {
    // appli à l'écran → quittée (sursis) → tâche continue d'iOS 26 → sursis écoulé → fin
    let d = dossierNeuf(), c = Compteur()
    let m = MoteurPreparation(dossier: d, paralleles: 3, fabrique: fabrique(delai: UInt64.random(in: 1_000_000...5_000_000), compte: c))
    m.ajouter(elements(400))
    m.tenir("ecran")
    try? await Task.sleep(nanoseconds: UInt64.random(in: 5_000_000...60_000_000))
    let finSursis = Boite<Bool?>(nil), finContinu = Boite<Bool?>(nil)
    m.tenir("sursis", fin: { finSursis.v = $0 })
    m.lacher("ecran")
    try? await Task.sleep(nanoseconds: UInt64.random(in: 1_000_000...40_000_000))
    m.tenir("continu", progres: { _, _ in }, fin: { finContinu.v = $0 })
    try? await Task.sleep(nanoseconds: UInt64.random(in: 1_000_000...40_000_000))
    m.lacher("sursis")
    _ = await attendreQue({ finContinu.v != nil })
    return finContinu.v == true && m.restants == 0 && c.max == 1 && finSursis.v != nil && m.porteursActuels.isEmpty
}

func scenarioRates() async {
    let d = dossierNeuf()
    let rates: Set<String> = ["P-3/L0/001", "P-50/L0/001", "P-99/L0/001"]
    let m = MoteurPreparation(dossier: d, paralleles: 2, fabrique: fabrique(rates: rates))
    let ok = Boite<Bool?>(nil)
    m.ajouter(elements(100))
    m.tenir("continu", fin: { ok.v = $0 })
    _ = await attendreQue({ ok.v != nil })
    verifier(ok.v == true, "photos iCloud illisibles : le travail va quand même au bout")
    verifier(m.restants == 3, "les 3 illisibles restent pour un nouvel essai", "\(m.restants)")
    let ok2 = Boite<Bool?>(nil)
    m.tenir("nuit", fin: { ok2.v = $0 })
    verifier(ok2.v == true, "rien d'autre à faire : le porteur est libéré tout de suite")
}

func scenarioPageEnMemeTemps() async {
    // la page reprend depuis le début pendant que le moteur part de la fin
    let d = dossierNeuf(), c = Compteur()
    let m = MoteurPreparation(dossier: d, paralleles: 3, fabrique: fabrique(delai: 3_000_000, compte: c))
    let L = elements(300)
    m.ajouter(L)
    m.tenir("ecran")
    var prises = 0, faitesParPage = 0
    for e in L {
        if let _ = m.prendre(id: e.id) { prises += 1 }
        else if m.restants > 0 { faitesParPage += 1; try? await Task.sleep(nanoseconds: 3_000_000) }
    }
    _ = await attendreQue({ m.etat()["enCours"] as? Bool == false })
    verifier(prises > 0, "la page reprend les copies préparées par l'iPhone", "\(prises) reprises, \(faitesParPage) faites par la page")
    verifier(c.max == 1, "jamais deux fois la même photo côté iPhone")
}

func scenarioProgressionReguliere() async {
    let d = dossierNeuf()
    let m = MoteurPreparation(dossier: d, paralleles: 3, fabrique: fabrique(delai: 5_000_000))
    let ok = Boite<Bool?>(nil), vals = Boite<[(Int64, Int64)]>([])
    m.ajouter(elements(120))
    m.tenir("continu", progres: { vals.v.append(($0, $1)) }, fin: { ok.v = $0 })
    _ = await attendreQue({ ok.v != nil })
    let monotone = zip(vals.v, vals.v.dropFirst()).allSatisfy { $0.0 <= $1.0 }
    verifier(monotone && vals.v.count >= 120, "progression envoyée à chaque photo, toujours croissante", "\(vals.v.count) mises à jour")
    verifier(vals.v.allSatisfy { $0.0 <= $0.1 }, "jamais plus que le total")
}

func scenarioAjoutPendantTravail() async {
    let d = dossierNeuf()
    let m = MoteurPreparation(dossier: d, paralleles: 2, fabrique: fabrique(delai: 3_000_000))
    let ok = Boite<Bool?>(nil)
    m.ajouter(elements(100, "A"))
    m.tenir("continu", fin: { ok.v = $0 })
    try? await Task.sleep(nanoseconds: 50_000_000)
    m.ajouter(elements(100, "B") + elements(50, "A"))   // nouvelles photos + doublons
    _ = await attendreQue({ ok.v != nil })
    verifier(ok.v == true && m.restants == 0, "nouvelles photos ajoutées en cours de route : tout est fait")
    let n = (try? FileManager.default.contentsOfDirectory(atPath: d.path).filter { $0.hasSuffix(".jpg") }.count) ?? 0
    verifier(n == 200, "pas de doublon", "\(n) copies")
}

print("— Moteur de préparation des photos —")
await scenarioBase()
await scenarioArret()
var relais = 0
for i in 0..<25 { if await scenarioRelais(i) { relais += 1 } }
verifier(relais == 25, "relais écran → sursis → tâche continue, répété 25 fois", "\(relais)/25")
await scenarioRates()
await scenarioPageEnMemeTemps()
await scenarioProgressionReguliere()
await scenarioAjoutPendantTravail()
var gros = Boite<Bool?>(nil)
let mg = MoteurPreparation(dossier: dossierNeuf(), paralleles: 3, fabrique: fabrique(delai: 100_000))
mg.ajouter(elements(5000))
let t0 = Date()
mg.tenir("continu", fin: { gros.v = $0 })
_ = await attendreQue({ gros.v != nil }, max: 120)
verifier(gros.v == true && mg.restants == 0, "5 000 photos", String(format: "%.1f s", Date().timeIntervalSince(t0)))
print(echecs == 0 ? "\nTOUS LES TESTS PASSENT" : "\n\(echecs) ÉCHEC(S)")
exit(echecs == 0 ? 0 : 1)
