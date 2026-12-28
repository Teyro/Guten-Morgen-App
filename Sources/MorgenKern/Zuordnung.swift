import Foundation

/// Gruppen für die Abwesenheiten (Lehrkräfte, Erzieher/PTF, VSK 1, 2a …) und wer zu welcher Gruppe gehört.
/// Liegt für alle Geräte in der Nextcloud der Schule (DammAPP/zuordnung.json) – so muss nicht jede Kollegin alles von Hand zuordnen.
public struct Zuordnung: Codable, Equatable, Sendable {
    /// Reihenfolge = Reihenfolge in der Liste
    public var gruppen: [String]
    /// Name (klein) → Gruppe
    public var personen: [String: String]

    public init(gruppen: [String] = Zuordnung.vorgabe, personen: [String: String] = [:]) { self.gruppen = gruppen; self.personen = personen }

    public static let datei = "DammAPP/zuordnung.json"
    public static let vorgabe = ["Lehrkräfte", "Erzieher/PTF", "Schulbegleitung",
                                 "1a", "1b", "1c", "2a", "2b", "2c", "3a", "3b", "3c", "4a", "4b", "4c", "VSK 1", "VSK 2"]

    /// Oberbegriff fürs Menü: „2b“ → „Klasse 2“, „VSK 1“ → „VSK“, sonst nil (steht dann direkt im Menü)
    public static func oberbegriff(_ g: String) -> String? {
        let t = g.trimmingCharacters(in: .whitespaces)
        if t.lowercased().hasPrefix("vs") { return "VSK" }
        guard let r = t.range(of: #"^\d+\s*[A-Za-zÄÖÜäöü]"#, options: .regularExpression) else { return nil }
        return "Klasse " + t[r].prefix { $0.isNumber }
    }

    /// Zweistufiges Menü in der Reihenfolge der Liste: (Titel, Gruppen) – eine Gruppe ohne Oberbegriff steht allein mit sich selbst als Titel
    public static func menue(_ gruppen: [String]) -> [(titel: String, gruppen: [String])] {
        var aus: [(titel: String, gruppen: [String])] = []
        for g in gruppen {
            let t = oberbegriff(g) ?? g
            if let i = aus.firstIndex(where: { $0.titel == t }) { aus[i].gruppen.append(g) } else { aus.append((t, [g])) }
        }
        return aus
    }

    /// Gruppe umbenennen – alle Personen ziehen mit
    public mutating func umbenennen(_ alt: String, _ neu: String) {
        let neu = neu.trimmingCharacters(in: .whitespaces)
        guard !neu.isEmpty, alt != neu else { return }
        if let i = gruppen.firstIndex(of: alt) { gruppen[i] = neu } else if !gruppen.contains(neu) { gruppen.append(neu) }
        if gruppen.filter({ $0 == neu }).count > 1, let j = gruppen.lastIndex(of: neu) { gruppen.remove(at: j) } // auf eine bestehende umbenannt
        for (k, g) in personen where g == alt { personen[k] = neu }
    }

    /// Alte Schreibweisen korrigieren (26.12.5/26.12.6 hieß es fälschlich „Erzieher/PdF“) – auch in der Datei der Nextcloud
    public var bereinigt: Zuordnung {
        let alt = "Erzieher/PdF", neu = "Erzieher/PTF"
        guard gruppen.contains(alt) || personen.values.contains(alt) else { return self }
        var z = self
        if z.gruppen.contains(alt) { z.umbenennen(alt, neu) } else { for (k, g) in z.personen where g == alt { z.personen[k] = neu } }
        return z
    }

    /// Gruppe löschen – ihre Personen sind dann wieder ohne Zuordnung (bzw. in ihrer IServ-Klasse)
    public mutating func loeschen(_ g: String) {
        gruppen.removeAll { $0 == g }
        personen = personen.filter { $0.value != g }
    }

    /// Erster Abgleich: die Nextcloud gewinnt, eigene Gruppen und Zuordnungen kommen dazu; danach gilt die Nextcloud
    public static func zusammen(nextcloud: Zuordnung?, lokal: Zuordnung, ersterAbgleich: Bool) -> Zuordnung {
        guard let n = nextcloud else { return lokal.bereinigt } // Datei fehlt noch: eigener Stand wird der erste
        guard ersterAbgleich else { return n.bereinigt }
        return Zuordnung(gruppen: n.gruppen + lokal.gruppen.filter { !n.gruppen.contains($0) }, personen: n.personen.merging(lokal.personen) { a, _ in a }).bereinigt
    }

    /// Wirft bei unlesbarem Inhalt (nil = leere Datei) – sonst überschriebe der eigene Stand die Gruppen der Schule
    public static func lesen(_ d: Data) throws -> Zuordnung? { try d.isEmpty ? nil : JSONDecoder().decode(Zuordnung.self, from: d) }
    public func daten() -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return (try? e.encode(self)) ?? Data("{}".utf8)
    }
}
