import Foundation

/// Pausenbelegung der Fußballplätze: „blau“ = Fußballplatz an der Turnhalle, „bunt“ = Platz bei Haus 1 (ehemals Steinplatz).
/// Grundlage ist der Fußball-Kalender der Schule (Link in den Einstellungen); sagt er für einen Tag nichts, gilt der Aushang.
/// Gleiche Regeln wie in DammTable (Termine.kt).
public enum FussballPlan {
    public struct Belegung: Hashable, Sendable {
        public var pause: Int
        public var platz: String
        /// 0 = VSK
        public var jahrgaenge: Set<Int>
        public var maedchen = false
        public init(_ pause: Int, _ platz: String, _ jahrgaenge: Set<Int>, maedchen: Bool = false) {
            self.pause = pause; self.platz = platz; self.jahrgaenge = jahrgaenge; self.maedchen = maedchen
        }

        /// „Jahrgang 3“, „VSK + 1“, „alle“
        public var klassen: String {
            if jahrgaenge == [0, 1, 2, 3, 4] { return "alle" }
            let j = jahrgaenge.sorted().map { $0 == 0 ? "VSK" : "\($0)" }
            return j.count == 1 && j[0] != "VSK" ? "Jahrgang \(j[0])" : j.joined(separator: " + ")
        }
        public var platzName: String { platz == "bunt" ? "Haus 1 (bunt)" : "Turnhalle (blau)" }
    }

    /// Aushang „ab November 2026“; Index 0 = Montag
    public static let aushang: [[Belegung]] = [
        [Belegung(1, "bunt", [1, 0]), Belegung(2, "bunt", [1, 2], maedchen: true), Belegung(1, "blau", [3]), Belegung(2, "blau", [4])],
        [Belegung(1, "bunt", [3, 4], maedchen: true), Belegung(2, "bunt", [4]), Belegung(1, "blau", [1, 0]), Belegung(2, "blau", [2])],
        [Belegung(1, "bunt", [4]), Belegung(2, "bunt", [2]), Belegung(1, "blau", [3]), Belegung(2, "blau", [3, 4], maedchen: true)],
        [Belegung(1, "bunt", [2]), Belegung(2, "bunt", [3]), Belegung(1, "blau", [4]), Belegung(2, "blau", [1, 0])],
        [Belegung(1, "bunt", [1, 0]), Belegung(2, "bunt", [3]), Belegung(1, "blau", [2]), Belegung(2, "blau", [1, 2], maedchen: true)],
    ]

    /// „2a“ → 2, „VSKb“ → 0
    public static func jahrgang(_ klasse: String) -> Int? {
        let k = klasse.trimmingCharacters(in: .whitespaces).lowercased()
        if k.hasPrefix("vsk") { return 0 }
        return k.first?.wholeNumberValue.flatMap { (1...4).contains($0) ? $0 : nil }
    }

    /// Kalendertitel wie „2. Pause Jahrgang 4 bunt“ oder „Jahrgang 1 / VSK blau Mädchen“; „kein“/„gesperrt“/„fällt aus“ = kein Fußball
    public static func belegung(aus titel: String) -> Belegung? {
        let t = titel.lowercased()
        if ["kein", "gesperrt", "fällt", "faellt", "ausfall"].contains(where: t.contains) { return nil }
        let pauseMuster = #"([12])\s*\.\s*pause"#
        let pause = t.range(of: pauseMuster, options: .regularExpression).flatMap { t[$0].first?.wholeNumberValue } ?? 1
        let ohne = t.replacingOccurrences(of: pauseMuster, with: "", options: .regularExpression)
        var jg = Set<Int>()
        let re = try! NSRegularExpression(pattern: #"(?<![\d.:])([1-4])(?![\d.:])"#)
        for m in re.matches(in: ohne, range: NSRange(ohne.startIndex..., in: ohne)) {
            if let r = Range(m.range(at: 1), in: ohne), let z = Int(ohne[r]) { jg.insert(z) }
        }
        if t.contains("vsk") { jg.insert(0) }
        return Belegung(pause, t.contains("bunt") || t.contains("stein") ? "bunt" : "blau", jg.isEmpty ? [0, 1, 2, 3, 4] : jg,
                        maedchen: t.contains("mädchen") || t.contains("maedchen"))
    }

    /// Alle Belegungen eines Tages, nach Pause und Platz (blau vor bunt). [kalender] = Titel des Tages aus dem Kalender; nil/leer = Aushang
    public static func tag(_ datum: Date, kalender: [String]?) -> [Belegung] {
        let w = Zeit.kalender.component(.weekday, from: datum) // 1 = Sonntag
        guard (2...6).contains(w) else { return [] }
        let b = kalender.flatMap { $0.isEmpty ? nil : $0.compactMap { belegung(aus: $0) } } ?? aushang[w - 2]
        var gesehen = Set<Belegung>()
        return b.sorted { ($0.pause, $0.platz) < ($1.pause, $1.platz) }.filter { gesehen.insert($0).inserted }
    }

    /// Kalender (ICS) → ISO-Tag → Titel
    public static func kalender(_ ics: String, ab: Date = Date()) -> [String: [String]] {
        Dictionary(grouping: SchulKalender.termine(ics, ab: ab, tage: 21), by: \.datum).mapValues { $0.map(\.titel) }
    }
}
