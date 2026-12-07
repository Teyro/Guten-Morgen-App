import Foundation

/// Wolke = Nextcloud der Schule wie eine Dateien-App. „Offline verfügbare“ Dateien liegen zusätzlich auf dem Gerät
/// (Dateien-App → Auf meinem iPhone → App → Wolke). Dieser Stand merkt sich je Datei, wie sie zuletzt abgeglichen war.
public struct WolkeStand: Codable, Equatable, Sendable {
    public struct Eintrag: Codable, Equatable, Sendable {
        public var etag: String
        /// Änderungszeit der Kopie auf dem Gerät nach dem letzten Abgleich
        public var lokal: Date
        public init(etag: String, lokal: Date) { self.etag = etag; self.lokal = lokal }
    }
    public var eintraege: [String: Eintrag] = [:]
    public init(eintraege: [String: Eintrag] = [:]) { self.eintraege = eintraege }

    public enum Aktion: Equatable, Sendable {
        case nichts, hochladen, herunterladen
        /// beide Seiten geändert (oder neue Datei mit vorhandenem Namen): Gerätefassung als Kopie hochladen, dann Wolke holen
        case konflikt
        /// auf dem Gerät gelöscht: nur nicht mehr offline halten (in der Wolke bleibt sie)
        case vergessen
        /// in der Wolke gelöscht, auf dem Gerät unverändert: Kopie entfernen
        case entfernen
    }

    /// Was mit einer Datei zu tun ist. `lokal` = Änderungszeit auf dem Gerät (nil = nicht da), `server` = ETag in der Wolke (nil = nicht da).
    public static func aktion(lokal: Date?, eintrag: Eintrag?, server: String?) -> Aktion {
        guard let e = eintrag else {
            guard lokal != nil else { return .nichts }
            return server == nil ? .hochladen : .konflikt
        }
        guard let l = lokal else { return .vergessen }
        let geraetNeu = l.timeIntervalSince(e.lokal) > 1
        guard let s = server else { return geraetNeu ? .hochladen : .entfernen }
        let wolkeNeu = s != e.etag
        switch (geraetNeu, wolkeNeu) {
        case (true, true): return .konflikt
        case (true, false): return .hochladen
        case (false, true): return .herunterladen
        default: return .nichts
        }
    }

    /// „Ordner/Plan.pdf“ → „Ordner/Plan (iPhone).pdf“
    public static func konfliktName(_ pfad: String, geraet: String = "iPhone") -> String {
        let n = pfad as NSString
        let ext = n.pathExtension, basis = (n.lastPathComponent as NSString).deletingPathExtension
        let name = basis + " (\(geraet))" + (ext.isEmpty ? "" : "." + ext)
        let ordner = n.deletingLastPathComponent
        return ordner.isEmpty ? name : ordner + "/" + name
    }

    /// Freier Name in einem Ordner: „Foto.jpg“ → „Foto 2.jpg“, wenn es den schon gibt
    public static func freierName(_ name: String, belegt: Set<String>) -> String {
        guard belegt.contains(name) else { return name }
        let ext = (name as NSString).pathExtension, basis = (name as NSString).deletingPathExtension
        var i = 2
        while belegt.contains(basis + " \(i)" + (ext.isEmpty ? "" : "." + ext)) { i += 1 }
        return basis + " \(i)" + (ext.isEmpty ? "" : "." + ext)
    }

    /// Ordner eines Pfads („A/B/c.pdf“ → „A/B“, „c.pdf“ → „“)
    public static func ordner(_ pfad: String) -> String { pfad.split(separator: "/").dropLast().joined(separator: "/") }
}
