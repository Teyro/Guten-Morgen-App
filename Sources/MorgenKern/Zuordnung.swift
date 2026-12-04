import Foundation

/// Gruppen für die Abwesenheiten (Lehrkräfte, Erzieher/PdF, VSK 1, 2a …) und wer zu welcher Gruppe gehört.
/// Liegt für alle Geräte in der Nextcloud der Schule (DammAPP/zuordnung.json) – so muss nicht jede Kollegin alles von Hand zuordnen.
public struct Zuordnung: Codable, Equatable, Sendable {
    /// Reihenfolge = Reihenfolge in der Liste
    public var gruppen: [String]
    /// Name (klein) → Gruppe
    public var personen: [String: String]

    public init(gruppen: [String] = Zuordnung.vorgabe, personen: [String: String] = [:]) { self.gruppen = gruppen; self.personen = personen }

    public static let datei = "DammAPP/zuordnung.json"
    public static let vorgabe = ["Lehrkräfte", "Erzieher/PdF", "Schulbegleitung", "VSK 1", "VSK 2",
                                 "1a", "1b", "1c", "2a", "2b", "2c", "3a", "3b", "3c", "4a", "4b", "4c"]

    /// Gruppe umbenennen – alle Personen ziehen mit
    public mutating func umbenennen(_ alt: String, _ neu: String) {
        let neu = neu.trimmingCharacters(in: .whitespaces)
        guard !neu.isEmpty, alt != neu else { return }
        if let i = gruppen.firstIndex(of: alt) { gruppen[i] = neu } else if !gruppen.contains(neu) { gruppen.append(neu) }
        if gruppen.filter({ $0 == neu }).count > 1, let j = gruppen.lastIndex(of: neu) { gruppen.remove(at: j) } // auf eine bestehende umbenannt
        for (k, g) in personen where g == alt { personen[k] = neu }
    }

    /// Gruppe löschen – ihre Personen sind dann wieder ohne Zuordnung (bzw. in ihrer IServ-Klasse)
    public mutating func loeschen(_ g: String) {
        gruppen.removeAll { $0 == g }
        personen = personen.filter { $0.value != g }
    }

    /// Erster Abgleich: die Nextcloud gewinnt, eigene Gruppen und Zuordnungen kommen dazu; danach gilt die Nextcloud
    public static func zusammen(nextcloud: Zuordnung?, lokal: Zuordnung, ersterAbgleich: Bool) -> Zuordnung {
        guard let n = nextcloud else { return lokal } // Datei fehlt noch: eigener Stand wird der erste
        guard ersterAbgleich else { return n }
        return Zuordnung(gruppen: n.gruppen + lokal.gruppen.filter { !n.gruppen.contains($0) }, personen: n.personen.merging(lokal.personen) { a, _ in a })
    }

    public static func lesen(_ d: Data) -> Zuordnung? { try? JSONDecoder().decode(Zuordnung.self, from: d) }
    public func daten() -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return (try? e.encode(self)) ?? Data("{}".utf8)
    }
}
