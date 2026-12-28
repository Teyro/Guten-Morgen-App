import Foundation

/// Kürzel-Tabelle: Kürzel → Name, für neue Kolleginnen und Kollegen. Angezeigt wird das Kürzel fett, der Rest des Namens normal:
/// „STA“ + „Stake“ → **Sta**ke. Liegt für alle Geräte (iOS, Android) in der Nextcloud der Schule.
public enum Kuerzel {
    public static let datei = "DammAPP/kuerzel.json"

    /// Name in normaler Schreibweise, fett der Teil, der zum Kürzel passt: „STA“ + „Stake“ → **Sta**ke,
    /// „HO“ + „Sonja Hoffmann“ → Sonja **Ho**ffmann (Anfang des Nachnamens zuerst). Passt nichts: **HO** (Sonja Hoffmann)
    public static func teile(_ k: String, _ tabelle: [String: String]) -> (vor: String, fett: String, nach: String) {
        guard let name = name(k, tabelle) else { return ("", k, "") }
        let ns = name as NSString
        // Wortanfänge, der letzte (Nachname) zuerst
        var anfaenge: [Int] = []
        for i in 0..<ns.length where i == 0 || " -".contains(ns.substring(with: NSRange(location: i - 1, length: 1))) { anfaenge.append(i) }
        for i in anfaenge.reversed() where i + (k as NSString).length <= ns.length {
            let stueck = ns.substring(with: NSRange(location: i, length: (k as NSString).length))
            if stueck.caseInsensitiveCompare(k) == .orderedSame {
                return (ns.substring(to: i), stueck, ns.substring(from: i + (k as NSString).length))
            }
        }
        return ("", k, " (\(name))")
    }

    public static func name(_ k: String, _ tabelle: [String: String]) -> String? {
        let n = tabelle[k] ?? tabelle.first { $0.key.caseInsensitiveCompare(k) == .orderedSame }?.value
        return n.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    public static func fett(_ k: String, _ tabelle: [String: String]) -> AttributedString {
        let (v, f, n) = teile(k, tabelle)
        var a = AttributedString(f)
        a.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString(v) + a + AttributedString(n)
    }

    // einmal gebaut – die Ansicht ruft ersetzt() bei jedem Neuzeichnen auf
    nonisolated(unsafe) private static let wort = try? NSRegularExpression(pattern: #"(?<![\p{L}])\p{L}{2,5}(?![\p{L}])"#)

    /// Freier Text („Aufteilung 2a: STA, Mey“): jedes groß geschriebene Wort, das als Kürzel in der Tabelle steht, wird ergänzt.
    /// Klein geschriebene Wörter („die“) bleiben, auch wenn es ein gleich lautendes Kürzel gibt.
    public static func ersetzt(_ text: String, _ tabelle: [String: String]) -> AttributedString {
        guard !tabelle.isEmpty, let re = wort else { return AttributedString(text) }
        let ns = text as NSString
        var aus = AttributedString(), pos = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let wort = ns.substring(with: m.range)
            // „STA“ und „Sta“ gelten, „sta“ mitten im Satz nicht
            let gross = wort == wort.uppercased() || wort == wort.prefix(1).uppercased() + wort.dropFirst().lowercased()
            let treffer = tabelle[wort] != nil || (gross && name(wort, tabelle) != nil)
            guard treffer else { continue }
            aus += AttributedString(ns.substring(with: NSRange(location: pos, length: m.range.location - pos)))
            aus += fett(wort, tabelle)
            pos = m.range.location + m.range.length
        }
        return aus + AttributedString(ns.substring(from: pos))
    }

    /// Abgleich: beim ersten Mal werden eigene Einträge ergänzt (die der Nextcloud gewinnen), danach gilt die Nextcloud
    public static func zusammen(nextcloud: [String: String], lokal: [String: String], ersterAbgleich: Bool) -> [String: String] {
        ersterAbgleich ? nextcloud.merging(lokal) { n, _ in n } : nextcloud
    }

    /// Wirft bei unlesbarem Inhalt – als „leer“ gelesen, würde die nächste Änderung die Tabelle der Schule überschreiben
    public static func lesen(_ d: Data) throws -> [String: String] { try d.isEmpty ? [:] : JSONDecoder().decode([String: String].self, from: d) }
    public static func daten(_ t: [String: String]) -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return (try? e.encode(t)) ?? Data("{}".utf8)
    }
}
