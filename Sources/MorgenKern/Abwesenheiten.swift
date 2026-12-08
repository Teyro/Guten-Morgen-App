import Foundation

/// Eine Abwesenheit aus IServ (nur zur Anzeige – keine Statistik je Kind, kein Export)
public struct Abwesenheit: Codable, Hashable, Sendable {
    public var name: String
    public var klasse: String
    public var von: String        // ISO-Tag
    public var bis: String
    public var art: String        // unentschuldigt, entschuldigt, krank, beurlaubt, ohne, sonstig
    public var stunden: String    // „8–10 Uhr“ oder Stundenangabe (leer = ganztägig)
    /// Wann die Meldung in IServ eingegangen ist („2026-11-23T07:12“) – nur, wenn der Export es enthält
    public var gemeldet: String?
    public init(name: String, klasse: String, von: String, bis: String, art: String, stunden: String = "", gemeldet: String? = nil) {
        self.name = name; self.klasse = klasse; self.von = von; self.bis = bis; self.art = art; self.stunden = stunden; self.gemeldet = gemeldet
    }
    /// Nur einzelne Stunden an einem Tag
    public var stundenweise: Bool { !stunden.isEmpty && von == bis }
}

public struct AbwesenheitenStand: Codable, Hashable, Sendable {
    public var eintraege: [Abwesenheit]
    public var stand: Date
    /// Spaltenköpfe der Quelle – zur Diagnose, falls die Meldezeit fehlt
    public var spalten: [String]?
    public init(eintraege: [Abwesenheit], stand: Date = Date(), spalten: [String]? = nil) { self.eintraege = eintraege; self.stand = stand; self.spalten = spalten }
}

public enum Abwesenheiten {
    public static let modulKandidaten = ["/iserv/absence", "/iserv/absence/", "/iserv/dsa-absence", "/iserv/dsa/absence"]
    public static let modulMuster = "abwesen|absence|krankmeld|fehlzeit"
    /// Nur Einträge rund um heute behalten (ein Export kann das ganze Schuljahr enthalten)
    public static let fensterTage = 21
    public static let arten: [String: (emoji: String, wort: String)] = [
        "unentschuldigt": ("🤒", "unentschuldigt"), "entschuldigt": ("✅", "entschuldigt"), "krank": ("🤒", "krank"),
        "beurlaubt": ("🏖️", "beurlaubt"), "ohne": ("❓", "ohne Info"), "sonstig": ("📌", "abwesend"),
    ]

    /// Laden: bekannte Quelle direkt, sonst erkunden. Rückgabe mit (ggf. neuer) Quelle zum Merken.
    public static func laden(_ s: IServ, quelle: IServQuelle?) async throws -> (AbwesenheitenStand, IServQuelle) {
        if let q = quelle {
            let seite = try await s.lade(q)
            if let l = lesen(seite, spalten: q.spalten) { return (AbwesenheitenStand(eintraege: imFenster(l), spalten: kopf(seite, spalten: q.spalten)), q) }
        }
        guard let (q, l) = try await s.erkunde(muster: modulMuster, kandidaten: modulKandidaten, lesen: { lesen($0, spalten: $1) }) else {
            throw IServFehler.nichtGefunden("Abwesenheiten-Daten nicht gefunden.")
        }
        return (AbwesenheitenStand(eintraege: imFenster(l)), q)
    }

    static func imFenster(_ l: [Abwesenheit], heute: Date = Date()) -> [Abwesenheit] {
        let k = Zeit.kalender
        let min = Zeit.iso(k.date(byAdding: .day, value: -fensterTage, to: heute)!), max = Zeit.iso(k.date(byAdding: .day, value: fensterTage, to: heute)!)
        return l.filter { $0.bis >= min && $0.von <= max }
    }

    // MARK: Lesen (JSON-Tabellen, CSV, HTML)

    public static func lesen(_ s: IServ.Seite, spalten: [String]) -> [Abwesenheit]? {
        let body = s.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.typ.lowercased().contains("json") || body.hasPrefix("{") || body.hasPrefix("[") {
            guard let j = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else { return nil }
            let zeilen = (j as? [[Any]]) ?? ((j as? [String: Any]).flatMap { ($0["data"] ?? $0["aaData"] ?? $0["rows"]) as? [[Any]] })
            if let z = zeilen, !spalten.isEmpty {
                let tab = [spalten] + z.map { $0.map { c in HTML.text((c as? String) ?? ((c as? [String: Any])?["display"] as? String) ?? "\(c)") } }
                return ausTabelle(tab)
            }
            if let o = j as? [String: Any], let d = o["data"] as? [Any], d.isEmpty { return [] }
            return nil
        }
        if s.typ.lowercased().contains("csv") || body.range(of: #"^[^<\n]*(name|schüler)[^<\n]*[;,\t][^<\n]*\n"#, options: [.regularExpression, .caseInsensitive]) != nil {
            if let c = ausCSV(body) { return c }
        }
        let t = HTML.tabellen(body).flatMap { ausTabelle($0.map(\.zellen)) ?? [] }
        return t.isEmpty ? nil : t
    }

    /// Spaltenköpfe einer Quelle (JSON: aus der Modulseite, CSV: erste Zeile, HTML: erste Tabellenzeile)
    public static func kopf(_ s: IServ.Seite, spalten: [String]) -> [String] {
        if !spalten.isEmpty { return spalten }
        let body = s.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if let z = HTML.csv(body).first, z.count > 1, !body.hasPrefix("<") { return z }
        return HTML.tabellen(body).first?.first?.zellen ?? []
    }

    /// Spalte mit dem Zeitpunkt der Meldung: „Erstellt am“, nicht „Erstellt von“ – bevorzugt eine, in der Uhrzeiten stehen
    static func meldeIndex(_ kopf: [String], _ zeilen: [[String]], ausser: Int?) -> Int? {
        let kandidaten = kopf.indices.filter { i in
            i != ausser && kopf[i].range(of: meldeSpalte, options: [.regularExpression, .caseInsensitive]) != nil
                && kopf[i].range(of: #"\bvon\b|durch|\bby\b|benutzer|person|name"#, options: [.regularExpression, .caseInsensitive]) == nil
        }
        return kandidaten.first { i in zeilen.dropFirst().prefix(30).contains { i < $0.count && $0[i].range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) != nil } }
            ?? kandidaten.first
    }

    /// Beginn der Abwesenheit – nie die Spalte der Meldung („Erstellt von“, „Meldezeit“)
    static func vonSpalte(_ kopf: [String], _ m: String) -> Int? {
        kopf.firstIndex { $0.range(of: m, options: .regularExpression) != nil && $0.range(of: meldeSpalte, options: .regularExpression) == nil }
    }

    /// Zu spät gemeldet: am ersten Fehltag ab [grenze] („06:30“) oder erst danach – vorher (auch am Vorabend) ist in Ordnung
    public static func zuSpaet(_ a: Abwesenheit, grenze: String = "06:30") -> Bool {
        guard let g = a.gemeldet, g.count >= 16 else { return false }
        let tag = String(g.prefix(10)), uhr = String(g.suffix(5))
        return tag > a.von || (tag == a.von && uhr >= grenze)
    }

    /// Tabelle (erste Zeile = Kopf) mit Spalten Name/Klasse/Von/Bis/Art
    static func ausTabelle(_ zeilen: [[String]]) -> [Abwesenheit]? {
        guard zeilen.count >= 2 else { return nil }
        let kopf = zeilen[0].map { $0.lowercased() }
        func sp(_ m: String) -> Int? { kopf.firstIndex { $0.range(of: m, options: .regularExpression) != nil } }
        guard let sName = sp("name|schüler|schueler|kind"), let sVon = vonSpalte(kopf, "von|beginn|start|datum|zeitraum|zeit|tag") else { return nil }
        let sKlasse = sp("klasse|lerngruppe"), sBis = sp("bis|ende"), sArt = sp("art|grund|typ|status|kategorie"), sStd = sp("stunde")
        let sGem = meldeIndex(zeilen[0], zeilen, ausser: sVon)
        return zeilen.dropFirst().compactMap { z -> Abwesenheit? in
            guard z.count > max(sName, sVon) else { return nil }
            let daten = HTML.alle(#"(\d{1,2}\.\d{1,2}\.(?:\d{2,4})?)"#, z[sVon])
            guard let von = datum(daten.first ?? z[sVon]), !z[sName].isEmpty else { return nil }
            let bis = sBis.flatMap { $0 < z.count ? datum(z[$0]) : nil } ?? (daten.count > 1 ? datum(daten[1]) : nil) ?? von
            return Abwesenheit(name: HTML.nameSchoen(z[sName]), klasse: sKlasse.map { $0 < z.count ? z[$0] : "" } ?? "", von: von, bis: bis,
                               art: art(sArt.map { $0 < z.count ? z[$0] : "" } ?? ""), stunden: sStd.map { $0 < z.count ? z[$0] : "" } ?? uhrzeit(z[sVon]),
                               gemeldet: sGem.flatMap { $0 < z.count ? zeitpunkt(z[$0]) : nil })
        }
    }

    /// CSV-Export (IServ Hamburg: /iserv/absence/.csv). Leere Liste ist ein echtes Ergebnis.
    static func ausCSV(_ body: String) -> [Abwesenheit]? {
        let zeilen = HTML.csv(body)
        guard let kopf = zeilen.first?.map({ $0.lowercased() }) else { return nil }
        func sp(_ m: String) -> Int? { kopf.firstIndex { $0.range(of: m, options: .regularExpression) != nil } }
        let sVor = sp("^vorname"), sNach = sp("^nachname|^familienname"), sName = sp("name|schüler|schueler")
        guard sName != nil || sNach != nil, let sVon = vonSpalte(kopf, "von|beginn|start|zeitraum|abwesenheitszeit|datum") else { return nil }
        let sKlasse = sp("klasse|lerngruppe"), sBis = sp("bis|ende"), sArt = sp("art|grund|typ|status|kategorie|entschuldig"), sStd = sp("stunde")
        let sGem = meldeIndex(zeilen[0], zeilen, ausser: sVon)
        let sAkt = sGem == nil ? sp("aktualisiert|geändert|geaendert") : nil
        func f(_ z: [String], _ i: Int?) -> String { i.map { $0 < z.count ? z[$0] : "" } ?? "" }
        return zeilen.dropFirst().compactMap { z -> Abwesenheit? in
            let daten = HTML.alle(#"(\d{1,2}\.\d{1,2}\.(?:\d{2,4})?|\d{4}-\d{2}-\d{2})"#, f(z, sVon))
            let name = sNach != nil ? [f(z, sVor), f(z, sNach)].filter { !$0.isEmpty }.joined(separator: " ") : HTML.nameSchoen(f(z, sName))
            guard let von = daten.first.flatMap({ datum($0) }), !name.isEmpty else { return nil }
            let bis = (sBis != nil ? datum(f(z, sBis)) : nil) ?? (daten.count > 1 ? datum(daten[1]) : nil) ?? von
            return Abwesenheit(name: name, klasse: f(z, sKlasse), von: von, bis: bis, art: art(f(z, sArt)), stunden: sStd != nil ? f(z, sStd) : uhrzeit(f(z, sVon)),
                               gemeldet: sGem != nil ? zeitpunkt(f(z, sGem)) : sAkt != nil ? ausAktualisiert(f(z, sAkt), art: art(f(z, sArt)), von: von) : nil)
        }
    }

    /// IServ Hamburg exportiert nur „Aktualisiert am“ – das ist die Meldezeit, solange niemand den Eintrag nachbearbeitet hat
    /// (das Büro setzt später „entschuldigt“ und überschreibt die Zeit). Verlässlich also: noch unentschuldigt,
    /// oder vor 8 Uhr am ersten Fehltag bzw. früher (Vorabend). Sonst lieber nichts – die Detailseite kann es noch liefern.
    static func ausAktualisiert(_ wert: String, art: String, von: String) -> String? {
        guard let z = zeitpunkt(wert) else { return nil }
        return art == "unentschuldigt" || z <= von + "T08:00" ? z : nil
    }

    /// Spalte mit dem Zeitpunkt der Meldung (IServ: „Erstellt“, „Gemeldet am“, „Erfasst“ …)
    static let meldeSpalte = "erstellt|gemeldet|erfasst|eingetragen|angelegt|eingegangen|meldezeit|meldung am|created"

    /// „23.11.2026 07:12“ / „2026-11-23 07:12:00“ → „2026-11-23T07:12“ (ohne Uhrzeit: nil – dann lieber nichts zeigen)
    static func zeitpunkt(_ s: String) -> String? {
        guard let tag = datum(s), let u = HTML.erster(#"(\d{1,2}:\d{2})"#, s) else { return nil }
        let t = u.split(separator: ":")
        return String(format: "%@T%02d:%@", tag, Int(t[0]) ?? 0, String(t[1]))
    }

    /// „gemeldet um 07:12 Uhr“ (heute) bzw. „gemeldet Mo, 23.11. um 18:40 Uhr“
    public static func gemeldetText(_ a: Abwesenheit, heute: Date = Date()) -> String? {
        guard let g = a.gemeldet, g.count >= 16, let tag = Zeit.tag(String(g.prefix(10))) else { return nil }
        let uhr = String(g.suffix(5))
        if Zeit.kalender.isDate(tag, inSameDayAs: heute) { return "gemeldet um \(uhr) Uhr" }
        let wt = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"][Zeit.kalender.component(.weekday, from: tag) - 1]
        let k = Zeit.kalender.dateComponents([.day, .month], from: tag)
        return String(format: "gemeldet %@, %02d.%02d. um %@ Uhr", wt, k.day ?? 0, k.month ?? 0, uhr)
    }

    /// „12.10.2026“, „12.10.“, „2026-10-12…“ → ISO-Tag
    public static func datum(_ s: String, jahr: Int? = nil) -> String? {
        if let iso = HTML.erster(#"(\d{4}-\d{2}-\d{2})"#, s) { return iso }
        guard let r = s.range(of: #"(\d{1,2})\.(\d{1,2})\.(\d{2,4})?"#, options: .regularExpression) else { return nil }
        let teile = s[r].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard teile.count >= 2, let t = Int(teile[0]), let m = Int(teile[1]), (1...31).contains(t), (1...12).contains(m) else { return nil }
        var j = teile.count > 2 ? Int(teile[2]) ?? 0 : 0
        if j == 0 { j = jahr ?? Zeit.kalender.component(.year, from: Date()) } else if j < 100 { j += 2000 }
        return String(format: "%04d-%02d-%02d", j, m, t)
    }

    public static func art(_ s: String) -> String {
        let t = s.lowercased()
        if t.contains("unentsch") { return "unentschuldigt" }
        if t.contains("entschuldigt") { return "entschuldigt" }
        if t.range(of: "krank|sick|ill", options: .regularExpression) != nil { return "krank" }
        if t.range(of: "beurlaub|urlaub|leave|befrei|antrag", options: .regularExpression) != nil { return "beurlaubt" }
        if t.range(of: "ohne|unbekannt|unknown|missing|keine info|offen", options: .regularExpression) != nil { return "ohne" }
        return "sonstig"
    }

    /// „12.10.2026 (08:00 - 10:00)“ → „8–10 Uhr“
    static func uhrzeit(_ s: String) -> String {
        guard let r = s.range(of: #"\((\d{1,2}):(\d{2})\s*[-–]\s*(\d{1,2}):(\d{2})\)"#, options: .regularExpression) else { return "" }
        let z = s[r].components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
        guard z.count == 4 else { return "" }
        func t(_ h: String, _ m: String) -> String { "\(Int(h) ?? 0)" + (m == "00" ? "" : ":\(m)") }
        return "\(t(z[0], z[1]))–\(t(z[2], z[3])) Uhr"
    }

    // MARK: Auswertung

    /// Wer fehlt am Zieltag: Filter nach Klassen (leer = alle), dieselbe Person nur einmal, ganztägig zuerst, dann Art und Name
    /// Ausgegraut? (Name steht in [aus], ohne Groß/Klein und Leerzeichen am Rand)
    /// Schlüssel für die Zuordnung von Hand
    public static func gruppenSchluessel(_ a: Abwesenheit) -> String { a.name.trimmingCharacters(in: .whitespaces).lowercased() }

    /// Gruppe eines Eintrags: von Hand zugeordnet, sonst die Klasse aus IServ, sonst „Ohne Zuordnung“
    public static func gruppe(_ a: Abwesenheit, _ zuordnung: [String: String]) -> String {
        if let g = zuordnung[gruppenSchluessel(a)], !g.isEmpty { return g }
        let k = a.klasse.trimmingCharacters(in: .whitespaces)
        return k.isEmpty ? ohneZuordnung : k
    }
    public static let ohneZuordnung = "Ohne Zuordnung"

    /// Nach Gruppen sortiert: Klassen in natürlicher Reihenfolge (2a, 2b, 10a), dann Lehrkräfte und Sonstiges, „Ohne Zuordnung“ zuletzt
    /// [reihenfolge]: die Gruppenliste – diese Gruppen kommen in genau dieser Reihenfolge zuerst
    public static func gruppiert(_ l: [Abwesenheit], _ zuordnung: [String: String], reihenfolge: [String] = []) -> [(gruppe: String, eintraege: [Abwesenheit])] {
        let g = Dictionary(grouping: l) { gruppe($0, zuordnung) }
        func rang(_ n: String) -> (Int, String) {
            if let i = reihenfolge.firstIndex(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) { return (-1, String(format: "%04d", i)) }
            if n == ohneZuordnung { return (3, n) }
            if n.range(of: #"^\d"#, options: .regularExpression) != nil { return (0, n) }
            if n.lowercased().hasPrefix("lehr") { return (1, n) }
            return (2, n)
        }
        return g.keys.sorted { a, b in
            let (x, y) = (rang(a), rang(b))
            return x.0 != y.0 ? x.0 < y.0 : x.1.localizedStandardCompare(y.1) == .orderedAscending
        }.map { ($0, g[$0]!.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) }
    }

    public static func ausgegraut(_ a: Abwesenheit, _ aus: [String]) -> Bool {
        let n = a.name.trimmingCharacters(in: .whitespaces).lowercased()
        return aus.contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == n }
    }

    /// Personen in einer Plan-Zeile: „Wa+Hoff (8:30-12:15)“ = 2
    static func personen(_ liste: [String]) -> Int {
        liste.reduce(0) { n, t in
            n + max(1, t.components(separatedBy: "(")[0].split(whereSeparator: { "+&".contains($0) }).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count)
        }
    }

    /// Zahl oben in der Kachel: morgens die Meldungen aus IServ (ohne Ausgegraute); ist der Vertretungsplan für den Tag da,
    /// dessen „Es fehlen“ plus „Außer Haus“ – „7 + 2“ / „krank + außer Haus“.
    public static func zahl(_ liste: [Abwesenheit], aus: [String], plan: VertretungsPlan?, ziel: Date) -> (zahl: String, text: String) {
        if let p = plan, p.datum == Zeit.iso(ziel), !p.fehlen.isEmpty || !p.ausserListe.isEmpty {
            let k = personen(p.fehlen), a = personen(p.ausserListe)
            return a > 0 ? ("\(k) + \(a)", "krank + außer Haus") : ("\(k)", "krank")
        }
        let n = liste.filter { !ausgegraut($0, aus) }.count
        return ("\(n)", "abwesend")
    }

    public static func amTag(_ l: [Abwesenheit], ziel: Date, klassen: [String] = []) -> [Abwesenheit] {
        let z = Zeit.iso(ziel)
        let filter = klassen.map { $0.lowercased().replacingOccurrences(of: " ", with: "") }.filter { !$0.isEmpty }
        let rang = ["unentschuldigt": 0, "krank": 1, "ohne": 2, "beurlaubt": 3, "entschuldigt": 4, "sonstig": 5]
        var gesehen = Set<String>()
        return l.filter { $0.von <= z && z <= $0.bis }
            .filter { e in filter.isEmpty || filter.contains(e.klasse.lowercased().replacingOccurrences(of: " ", with: "")) }
            .filter { gesehen.insert($0.name).inserted }
            .sorted { a, b in
                (a.stundenweise ? 1 : 0, rang[a.art] ?? 5, a.name) < (b.stundenweise ? 1 : 0, rang[b.art] ?? 5, b.name)
            }
    }

    /// „seit Mo“, „bis Fr“, „ab morgen da“ oder die Uhrzeit bei einzelnen Stunden
    public static func zeitText(_ e: Abwesenheit, ziel: Date, jetzt: Date = Date()) -> String {
        let k = Zeit.kalender
        let wt = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]
        guard let von = Zeit.tag(e.von), let bis = Zeit.tag(e.bis) else { return "" }
        let z = Zeit.iso(ziel)
        var teile: [String] = []
        func kurz(_ d: Date, _ tage: Int) -> String { tage < 7 ? wt[k.component(.weekday, from: d) - 1] : "\(k.component(.day, from: d)).\(k.component(.month, from: d))." }
        if e.von < z { teile.append("seit " + kurz(von, Int((ziel.timeIntervalSince(von) / 86400).rounded()))) }
        if e.bis == z {
            if !teile.isEmpty {
                var zurueck = k.date(byAdding: .day, value: 1, to: ziel)!
                while [1, 7].contains(k.component(.weekday, from: zurueck)) { zurueck = k.date(byAdding: .day, value: 1, to: zurueck)! }
                teile.append(k.isDate(zurueck, inSameDayAs: k.date(byAdding: .day, value: 1, to: jetzt)!) ? "ab morgen da" : "ab \(wt[k.component(.weekday, from: zurueck) - 1]) da")
            } else if !e.stunden.isEmpty { teile.append(e.stunden) }
        } else {
            teile.append("bis " + kurz(bis, Int((bis.timeIntervalSince(ziel) / 86400).rounded())))
        }
        return teile.joined(separator: " · ")
    }

    /// Sichtschutz: nur Vorname + Initiale („Mia K.“)
    public static func kurzName(_ n: String) -> String {
        let t = n.split(separator: " ")
        return t.count > 1 ? "\(t[0]) \(t.last!.prefix(1))." : n
    }
}

// MARK: Meldezeit aus den Detailseiten („Erstellt am 30.11.2026 05:46“) – der Export enthält sie nicht

public extension Abwesenheiten {
    /// Was eine Detailseite verrät; einmal gelesen, wird sie gemerkt (die Erstellzeit ändert sich nie)
    struct Detail: Codable, Hashable, Sendable {
        public var name: String
        public var von: String
        public var gemeldet: String?
        public init(name: String, von: String, gemeldet: String?) { self.name = name; self.von = von; self.gemeldet = gemeldet }
    }

    /// Links auf einzelne Abwesenheiten (…/absence/123, …/show/abc-…) aus einer Liste, einer Datenantwort oder einem Skript
    static func detailLinks(_ body: String, von: String) -> [String] {
        let muster = #"(?:href=["']|["'])((?:https?://[^"'\s<>]+)?/iserv/[^"'\s<>]*(?:absence|abwesen)[^"'\s<>]*/(?:show/|view/|detail/)?[0-9a-f-]{1,40})/?["']"#
        var gesehen = Set<String>()
        let body = body.replacingOccurrences(of: "\\/", with: "/")   // JSON schreibt \/ statt /
        return HTML.alle(muster, body).map { HTML.absolut(HTML.entities($0).replacingOccurrences(of: "\\/", with: "/"), von: von) }
            .filter { !IServ.aendert($0) && $0.range(of: #"export|csv|\.json"#, options: [.regularExpression, .caseInsensitive]) == nil && gesehen.insert($0).inserted }
    }

    /// Text direkt nach einer Beschriftung („Erstellt am“ → „30.11.2026 05:46“) – egal ob dt/dd, th/td, label/div
    static func wert(nach beschriftung: String, _ html: String) -> String? {
        guard let r = html.range(of: #">\s*"# + beschriftung + #"\s*:?\s*<"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        // ab dem „<“ hinter der Beschriftung: der nächste nicht leere Textknoten ist der Wert
        let rest = String(html[html.index(before: r.upperBound)...].prefix(3000))
        for t in HTML.alle(#">([^<]+)<"#, rest) {
            let w = HTML.entities(t).trimmingCharacters(in: .whitespacesAndNewlines)
            if !w.isEmpty { return w }
        }
        return nil
    }

    /// Detailseite lesen: Name, erster Tag, Meldezeit („Erstellt am“, sonst „Erstellt von … am …“ im Protokoll)
    static func ausDetail(_ html: String) -> Detail? {
        guard let name = wert(nach: "Name", html), let von = (wert(nach: "Abwesenheitszeit", html) ?? wert(nach: "Zeitraum", html) ?? wert(nach: "Beginn", html)).flatMap({ datum($0) }) else { return nil }
        let gemeldet = wert(nach: "Erstellt am", html).flatMap { zeitpunkt($0) }
            ?? HTML.erster(#"Erstellt von[^<]{0,80}?am\s+(\d{1,2}\.\d{1,2}\.\d{4}\s+\d{1,2}:\d{2})"#, HTML.text(html)).flatMap { zeitpunkt($0) }
        return Detail(name: HTML.nameSchoen(name), von: von, gemeldet: gemeldet)
    }

    /// Fehlende Meldezeiten aus den Detailseiten ergänzen. [bekannt] = schon gelesene Seiten (URL → Detail), wird ergänzt zurückgegeben.
    /// Höchstens [max] neue Seiten je Lauf – der Rest kommt beim nächsten Mal.
    static func meldezeitenErgaenzen(_ s: IServ, quelle: IServQuelle, liste: [Abwesenheit], bekannt: [String: Detail], max: Int = 40) async -> ([Abwesenheit], [String: Detail], String) {
        func zuordnen(_ b: [String: Detail]) -> [Abwesenheit] {
            liste.map { a -> Abwesenheit in
                guard a.gemeldet == nil, let d = b.values.first(where: { $0.von == a.von && gleicherName($0.name, a.name) && $0.gemeldet != nil }) else { return a }
                var x = a; x.gemeldet = d.gemeldet; return x
            }
        }
        // schon gelesene Detailseiten zuerst – oft fehlt dann gar nichts mehr
        let vorher = zuordnen(bekannt)
        guard vorher.contains(where: { $0.gemeldet == nil }) else { return (vorher, bekannt, "") }
        var links: [String] = [], ids: [String] = [], daten: [String] = []
        func sammeln(_ seite: IServ.Seite) {
            links += detailLinks(seite.body, von: seite.url)
            ids += detailIDs(seite.body)
            daten += IServ.datenKandidaten(seite.body, von: seite.url)
        }
        if let seite = try? await s.lade(quelle) { sammeln(seite) }
        // die Modulseite (Liste mit Links), wenn die Quelle eine Daten- oder CSV-Adresse ist
        for u in [quelle.referer, s.basis + "/iserv/absence"] where !u.isEmpty && links.isEmpty {
            if let seite = try? await s.hole(u) { sammeln(seite) }
        }
        // Liste kommt per DataTables nach: Datenadressen der Modulseite nach Links bzw. Kennungen durchsuchen
        for u in daten.prefix(6) where links.isEmpty && u != quelle.url && u.range(of: "export|csv", options: .caseInsensitive) == nil {
            if let seite = try? await s.hole(u, kopf: ["Accept": "application/json, text/html;q=0.8", "X-Requested-With": "XMLHttpRequest"]) { sammeln(seite) }
        }
        // nur Kennungen: die übliche Detailadresse ausprobieren
        let geraten = links.isEmpty
        if geraten {
            var gesehen = Set<String>()
            links = ids.filter { gesehen.insert($0).inserted }.flatMap { [s.basis + "/iserv/absence/\($0)", s.basis + "/iserv/absence/show/\($0)"] }
        }
        var b = bekannt, neu = 0, gelesen = 0
        var verworfen = Set<Bool>()   // Muster „…/show/“ vs. ohne: das, was nicht klappt, nicht weiter probieren
        for l in links where b[l] == nil && neu < max {
            let art = l.contains("/show/")
            if verworfen.contains(art) { continue }
            neu += 1
            if let seite = try? await s.hole(l), seite.status < 400, let d = ausDetail(seite.body) { b[l] = d; gelesen += 1 }
            else if geraten && gelesen == 0 && neu >= 2 { verworfen.insert(art) }
        }
        let info = "Detailseiten: \(links.count) gefunden, \(gelesen) neu gelesen, \(b.count) gemerkt"
        return (zuordnen(b), b, info)
    }

    /// Kennungen von Einträgen in einer Datenantwort (DataTables: DT_RowId, id, uuid)
    static func detailIDs(_ body: String) -> [String] {
        let id = #"(?:row_)?([0-9a-f]{8}-[0-9a-f-]{27}|\d{1,9})"#
        // JSON (DataTables) oder HTML-Zeilen: data-id/data-row-id, Auswahlkästchen <input type="checkbox" … value="…">
        return HTML.alle(#""(?:DT_RowId|id|uuid)"\s*:\s*"?"# + id + #""?"#, body)
            + HTML.alle(#"data-(?:id|row-id|uuid|entity-id)=["']"# + id + #"["']"#, body)
            + HTML.alle(#"<input[^>]*type=["']checkbox["'][^>]*value=["']"# + id + #"["']"#, body)
    }

    /// „Warnholtz-Kettel, Lisa“ = „Lisa Warnholtz-Kettel“
    static func gleicherName(_ a: String, _ b: String) -> Bool {
        func w(_ s: String) -> Set<String> { Set(s.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "-" }).map(String.init)) }
        return !w(a).isEmpty && w(a) == w(b)
    }
}
