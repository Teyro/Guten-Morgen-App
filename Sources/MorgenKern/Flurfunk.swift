import Foundation

/// Experimentell: der Flurfunk-Chat als Frühwarnung für den Vertretungsplan. Morgens (Mo–Fr, 7:30–9:30) melden sich dort
/// Kranke, es wird nach Vertretung gefragt, jemand übernimmt, und meist kommt ein Foto des Plans. Aus jeder Nachricht wird
/// – mit einfachen Regeln, ohne KI und ohne dass etwas das Gerät verlässt – ein Hinweis mit Art, Klassen und Stunden.
public enum Flurfunk {
    public enum Art: String, CaseIterable, Sendable {
        case krank, frage, vertretung, plan, info
        public var name: String {
            switch self {
            case .krank: "Krankmeldung"; case .frage: "Sucht Vertretung"; case .vertretung: "Übernimmt / Änderung"
            case .plan: "Vertretungsplan"; case .info: "Hinweis"
            }
        }
        public var symbol: String {
            switch self {
            case .krank: "🤒"; case .frage: "🙋"; case .vertretung: "🔁"; case .plan: "📋"; case .info: "💬"
            }
        }
    }

    public struct Hinweis: Hashable, Identifiable, Sendable {
        public var id: String
        public var art: Art
        public var text: String
        public var wer: String
        public var zeit: Date
        public var klassen: [String] = []
        public var stunden: [Int] = []
        /// nennt mich (Kürzel/Name) oder eine meiner Klassen
        public var meins = false
        /// Foto/PDF des Plans (mxc://…)
        public var bild = ""
    }

    /// Mo–Fr zwischen [von] und [bis] (Minuten seit Mitternacht), Vorgabe 7:30–9:30
    public static func imFenster(_ d: Date, von: Int = 450, bis: Int = 570) -> Bool {
        let k = Zeit.kalender, w = k.component(.weekday, from: d)
        let m = k.component(.hour, from: d) * 60 + k.component(.minute, from: d)
        return (2...6).contains(w) && m >= von && m <= bis
    }

    private static func treffer(_ t: String, _ muster: String) -> Bool { t.range(of: muster, options: [.regularExpression, .caseInsensitive]) != nil }

    /// „2c“, „4 a“, „VSK 1“ → [„2c“, „4a“, „vsk1“]
    public static func klassen(_ t: String) -> [String] {
        let re = try! NSRegularExpression(pattern: #"\b(vsk\s?[12ab]|[1-4]\s?[a-d])\b"#, options: .caseInsensitive)
        var r: [String] = []
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            guard let b = Range(m.range(at: 1), in: t) else { continue }
            let k = t[b].lowercased().replacingOccurrences(of: " ", with: "")
            if !r.contains(k) { r.append(k) }
        }
        return r
    }

    /// „3. Std“, „3./4. Stunde“, „1.-3. Stunde“, „erste Stunde“ → Stundennummern
    public static func stunden(_ t: String) -> [Int] {
        var r = Set<Int>()
        let re = try! NSRegularExpression(pattern: #"([0-8])\s*\.\s*(?:(?:-|–|bis|/|\+|und|u\.)\s*([0-8])\s*\.\s*)?(?:std|stunde|h\b)"#, options: .caseInsensitive)
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            guard let a = Range(m.range(at: 1), in: t).flatMap({ Int(t[$0]) }) else { continue }
            let b = Range(m.range(at: 2), in: t).flatMap { Int(t[$0]) } ?? a
            if b >= a && b - a < 7 { r.formUnion(a...b) } else { r.insert(a); r.insert(b) }
        }
        let worte = ["erste": 1, "ersten": 1, "zweite": 2, "zweiten": 2, "dritte": 3, "dritten": 3, "vierte": 4, "vierten": 4, "fünfte": 5, "fünften": 5, "sechste": 6, "sechsten": 6]
        for (w, z) in worte where treffer(t, #"\b"# + w + #"\s+(std|stunde)"#) { r.insert(z) }
        return r.sorted()
    }

    /// Art einer Nachricht; nil = Plauderei („Guten Morgen“, „Danke“) ohne Klasse und Stunde
    public static func art(_ t: String, anhang: Matrix.Anhang?) -> Art? {
        if let a = anhang, a.art == .bild || a.name.lowercased().hasSuffix(".pdf") { return .plan }
        if treffer(t, #"vertretungsplan|v-?plan|\bplan (ist|hängt|kommt)"#) { return .plan }
        if treffer(t, #"kann jemand|könnte jemand|wer kann|wer könnte|hat jemand|braucht jemand|suche (jemand|vertretung)|brauche (jemand|vertretung|hilfe)"#) { return .frage }
        // „wieder da“ zählt mit, damit eine frühere Krankmeldung aufgehoben werden kann
        if treffer(t, #"wieder\s+(da|gesund|fit)|doch\s+da|kommt\s+doch"#) { return .krank }
        if treffer(t, #"krank|erkrankt|\bfehle\b|fällt aus|bin (heute )?(nicht da|raus)|kann heute nicht|arzt|fieber|migräne|magen|bleibe? zu ?hause|kind ist krank|\bAU\b"#) { return .krank }
        if treffer(t, #"übernehm|vertret|spring\w* ein|mach(e)? ich|nehme ich|bin ich (drin|da)|gehe ich|aufgeteilt|aufteilen|zusammengelegt|tausch"#) { return .vertretung }
        return klassen(t).isEmpty && stunden(t).isEmpty ? nil : .info
    }

    /// Kürzel (genau, als eigenes Wort), Namen (Groß-/Kleinschreibung egal) und eigene Klassen
    public static func meins(_ t: String, kuerzel: [String], namen: [String], klassen meine: [String]) -> Bool {
        for k in kuerzel where k.count >= 2 && t.range(of: #"\b"# + NSRegularExpression.escapedPattern(for: k) + #"\b"#, options: .regularExpression) != nil { return true }
        for n in namen where n.count >= 3 && treffer(t, #"\b"# + NSRegularExpression.escapedPattern(for: n) + #"\b"#) { return true }
        let k = klassen(t)
        return meine.contains { k.contains($0.lowercased().replacingOccurrences(of: " ", with: "")) }
    }

    public static func hinweis(_ n: Matrix.Nachricht, wer: String, kuerzel: [String] = [], namen: [String] = [], klassen meine: [String] = []) -> Hinweis? {
        let t = n.anhang?.beschriftung.isEmpty == false ? n.anhang!.beschriftung : n.text
        guard !n.verschluesselt, let a = art(t, anhang: n.anhang) else { return nil }
        return Hinweis(id: n.id, art: a, text: t, wer: wer, zeit: n.zeit, klassen: klassen(t), stunden: stunden(t),
                       meins: meins(t, kuerzel: kuerzel, namen: namen, klassen: meine), bild: a == .plan ? (n.anhang?.art == .bild ? n.anhang!.mxc : "") : "")
    }

    /// Was sich aus mehreren Wochen Flurfunk lernen lässt
    public struct Auswertung: Sendable {
        public var tage = 0
        public var nachrichten = 0
        public var jeArt: [Art: Int] = [:]
        /// typische Uhrzeit (Median) des ersten Plan-Fotos bzw. der ersten Krankmeldung des Tages
        public var planUm: String?
        public var krankUm: String?
        /// Klassen, die am häufigsten genannt werden
        public var klassen: [(String, Int)] = []
        /// Stunden, die am häufigsten betroffen sind
        public var stunden: [(Int, Int)] = []
        /// Tage, an denen der Plan nach einer Krankmeldung noch einmal kam (Nachtrag)
        public var nachtraege = 0
        public var meins = 0
        public var beispiele: [Hinweis] = []
    }

    public static func auswerten(_ h: [Hinweis], nachrichten: Int) -> Auswertung {
        let k = Zeit.kalender
        var a = Auswertung()
        a.nachrichten = nachrichten
        let jeTag = Dictionary(grouping: h) { Zeit.iso($0.zeit) }
        a.tage = jeTag.count
        for x in h { a.jeArt[x.art, default: 0] += 1 }
        func median(_ art: Art) -> String? {
            let m = jeTag.values.compactMap { $0.filter { $0.art == art }.map(\.zeit).min() }
                .map { k.component(.hour, from: $0) * 60 + k.component(.minute, from: $0) }.sorted()
            guard !m.isEmpty else { return nil }
            let x = m[m.count / 2]
            return String(format: "%d:%02d", x / 60, x % 60)
        }
        a.planUm = median(.plan); a.krankUm = median(.krank)
        var kl: [String: Int] = [:], st: [Int: Int] = [:]
        for x in h { x.klassen.forEach { kl[$0, default: 0] += 1 }; x.stunden.forEach { st[$0, default: 0] += 1 } }
        a.klassen = kl.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(6).map { ($0.key, $0.value) }
        a.stunden = st.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(4).map { ($0.key, $0.value) }
        a.nachtraege = jeTag.values.filter { $0.filter { $0.art == .plan }.count > 1 }.count
        a.meins = h.filter(\.meins).count
        // Beispiele: je Art die zwei neuesten, die Klasse oder Stunde nennen (sonst die neuesten)
        for art in Art.allCases {
            let l = h.filter { $0.art == art }.sorted { $0.zeit > $1.zeit }
            a.beispiele += Array((l.filter { !$0.klassen.isEmpty || !$0.stunden.isEmpty } + l).reduce(into: [Hinweis]()) { r, x in if !r.contains(x) { r.append(x) } }.prefix(2))
        }
        return a
    }

    /// Nachrichten eines Raums rückwärts laden, bis [bis] erreicht ist (höchstens [max] Seiten à 100)
    public static func verlauf(_ m: Matrix, raum: String, bis: Date, max: Int = 40) async throws -> Matrix.Raum {
        var r = Matrix.Raum(id: raum)
        var von = ""
        for _ in 0..<max {
            let j = try await m.aelter(raum: raum, von: von, anzahl: 100)
            Matrix.aelterEinarbeiten(j, in: &r)
            von = r.vorher
            if von.isEmpty || (r.nachrichten.first?.zeit ?? .distantPast) < bis { break }
        }
        r.nachrichten.removeAll { $0.zeit < bis }
        return r
    }

    /// Raum mit diesem Namen unter den eigenen Räumen finden (ein kleiner /sync ohne Nachrichten)
    public static func raumSuchen(_ m: Matrix, name: String) async throws -> String? {
        let f = #"{"room":{"timeline":{"limit":0},"state":{"types":["m.room.name"]},"ephemeral":{"types":[]}},"presence":{"types":[]}}"#
        let j = try await Matrix.anfrage("/_matrix/client/v3/sync?timeout=0&filter=" + f.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!, token: m.token, frist: 60)
        let join = (j["rooms"] as? [String: Any])?["join"] as? [String: Any] ?? [:]
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        var gefunden: String?
        for (id, w) in join {
            let titel = (((w as? [String: Any])?["state"] as? [String: Any])?["events"] as? [[String: Any]] ?? [])
                .first { $0["type"] as? String == "m.room.name" }.flatMap { ($0["content"] as? [String: Any])?["name"] as? String }?.lowercased() ?? ""
            if titel == n { return id }
            if gefunden == nil && titel.contains(n) { gefunden = id }
        }
        return gefunden
    }

    // MARK: Neues aus dem Flurfunk

    static let keinName: Set<String> = ["ich", "sie", "er", "es", "die", "der", "das", "wer", "heute", "morgen", "klasse", "kind", "mein", "meine", "unser",
                                        "unsere", "jemand", "leider", "auch", "noch", "frau", "herr", "hallo", "guten", "liebe", "info", "kollege", "kollegin",
                                        "schüler", "schülerin", "mama", "papa", "mutter", "vater", "tochter", "sohn", "wir", "ihr", "man", "alle", "keiner"]
    private static let verb = #"(?:ist|hat\s+sich|hat|fehlt|fällt|meldet\s+sich|bleibt|kommt)"#

    private static func erster(_ muster: String, _ t: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: muster) else { return nil }
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            if let r = Range(m.range(at: 1), in: t), !keinName.contains(t[r].lowercased()) { return String(t[r]) }
        }
        return nil
    }

    /// Wer ist krank? „Beutel hat sich krankgemeldet“, „Frau Kurz fällt heute aus“, „BEU krank“ → die genannte Person;
    /// „bin krank“, „ich fehle heute“ → wer schreibt. nil bei Fragen, anderen Tagen, Kindern oder wenn niemand erkennbar ist.
    public static func krankePerson(_ t: String, absender: String) -> String? {
        // Plausibilität: Rückfragen, andere Tage und Kinder sind keine Krankmeldung aus dem Kollegium
        if t.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") { return nil }
        if treffer(t, #"\b(morgen|gestern|nächste woche|übermorgen)\b"#) && !treffer(t, #"\bheute\b"#) { return nil }
        if treffer(t, #"\b(kind(er)?|schüler(in|innen)?|tochter|sohn)\b[^.!?\n]{0,25}krank"#) && !treffer(t, #"\b(mein|meine)\s+(kind|tochter|sohn)\b"#) { return nil }
        if treffer(t, #"\b(nicht\s+(mehr\s+)?krank|wieder\s+(da|gesund|fit)|doch\s+da)\b"#) { return nil }
        if let p = erster(#"(?:(?:Frau|Herr|Fr\.|Hr\.)\s+)?([A-ZÄÖÜ][A-Za-zÄÖÜäöüß-]{1,20})\s+"# + verb + #"\b[^.!?\n]{0,30}?(?:krank|fehlt|aus\b|nicht)"#, t) { return p }
        if let p = erster(#"^\s*([A-ZÄÖÜ][A-Za-zÄÖÜäöü]{1,3})\s*(?::|-|–)?\s*krank"#, t) { return p }
        // „mein Kind ist krank“ → wer schreibt fehlt (Kinderkrank)
        if treffer(t, #"\b(ich|bin|mich|fehle|mir|mein(e)?\s+(kind|tochter|sohn))\b"#) { return absender }
        return nil
    }

    /// „Beutel ist wieder da“, „Kurz kommt doch“ → wer wieder da ist (hebt eine frühere Krankmeldung auf)
    public static func wiederDa(_ t: String, absender: String) -> String? {
        guard treffer(t, #"\b(wieder\s+(da|gesund|fit)|doch\s+da|kommt\s+doch|nicht\s+(mehr\s+)?krank)\b"#) else { return nil }
        return erster(#"([A-ZÄÖÜ][A-Za-zÄÖÜäöüß-]{1,20})\s+(?:ist|kommt|bin)\b"#, t) ?? (treffer(t, #"\b(ich|bin)\b"#) ? absender : nil)
    }

    /// Schreibt hier jemand aus der Vertretungsplanung? [planer] = Vornamen bzw. Namen („Yvonne, Louise, Sonja“)
    public static func istPlanung(_ wer: String, _ planer: [String]) -> Bool {
        let w = wer.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        return planer.contains { p in
            let t = p.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
            return !t.isEmpty && t.allSatisfy { w.contains($0) }
        }
    }

    public static func planer(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Steht [person] schon im Plan? Vergleich über Kürzel und Kürzel-Tabelle (Name → Kürzel)
    public static func imPlan(_ person: String, fehlen: [String], kollegium: [String: String]) -> Bool {
        let p = person.lowercased()
        return fehlen.contains { k in
            let n = (Kuerzel.name(k, kollegium) ?? "").lowercased()
            return k.lowercased() == p || n.split(separator: " ").contains { $0 == Substring(p) } || (!n.isEmpty && n == p)
        }
    }

    /// Kennen wir die Person? (Kürzel oder ein Namensteil aus der Kürzel-Tabelle)
    public static func bekannt(_ person: String, kollegium: [String: String]) -> Bool {
        let p = person.lowercased()
        return kollegium.contains { k, n in k.lowercased() == p || n.lowercased().split(separator: " ").contains { $0 == Substring(p) } || n.lowercased() == p }
    }

    public struct Neues: Sendable {
        public struct Krank: Hashable, Sendable {
            public var person: String; public var zeit: Date; public var wer: String; public var imPlan: Bool; public var text: String
            /// von der Vertretungsplanung gemeldet oder bestätigt
            public var vonPlanung = false
            /// Gewicht 0…5: Planung +2, bekannte Person +1, selbst gemeldet +1, eindeutiges Wort („krankgemeldet“, „fällt aus“) +1
            public var gewicht = 1
            public var sicher: Bool { gewicht >= 3 }
        }
        public var krank: [Krank] = []
        public var wiederDa: [String] = []
        public var aenderungen: [Hinweis] = []
        public var plan: Hinweis?
        public var leer: Bool { krank.isEmpty && aenderungen.isEmpty && plan == nil }
        public var nachtraeglich: [Krank] { krank.filter { !$0.imPlan } }
    }

    public static func neues(_ h: [Hinweis], fehlen: [String], kollegium: [String: String], planer: [String] = []) -> Neues {
        var n = Neues()
        for x in h.sorted(by: { $0.zeit < $1.zeit }) {
            let planung = istPlanung(x.wer, planer)
            if let p = wiederDa(x.text, absender: x.wer) {
                n.krank.removeAll { $0.person.lowercased() == p.lowercased() }
                n.wiederDa.append(p); continue
            }
            switch x.art {
            case .krank:
                guard let p = krankePerson(x.text, absender: x.wer) else { continue }
                let selbst = p == x.wer, kennt = bekannt(p, kollegium: kollegium)
                // Plausibilität: mit Kürzel-Tabelle nur bekannte Namen – außer selbst gemeldet oder von der Planung
                if !kollegium.isEmpty && !kennt && !selbst && !planung { continue }
                var g = (planung ? 2 : 0) + (kennt ? 1 : 0) + (selbst ? 1 : 0)
                if treffer(x.text, #"krankgemeldet|krank gemeldet|fällt\s+(heute\s+)?aus|ist\s+(heute\s+)?krank|bin\s+(heute\s+)?krank|\bAU\b"#) { g += 1 }
                if let i = n.krank.firstIndex(where: { $0.person.lowercased() == p.lowercased() }) {
                    // zweite Meldung zur selben Person: bestätigt (Planung zählt mit)
                    n.krank[i].gewicht = min(5, max(n.krank[i].gewicht, g) + 1)
                    if planung { n.krank[i].vonPlanung = true }
                    continue
                }
                n.krank.append(.init(person: p, zeit: x.zeit, wer: x.wer, imPlan: imPlan(p, fehlen: fehlen, kollegium: kollegium), text: x.text,
                                     vonPlanung: planung, gewicht: min(5, g)))
            case .vertretung, .frage: n.aenderungen.append(x)
            case .plan: n.plan = x
            case .info: if planung { n.aenderungen.append(x) }   // Hinweise der Planung sind immer wichtig
            }
        }
        // nachträglich und sicher zuerst, dann nach Zeit
        n.krank.sort { ($0.imPlan ? 1 : 0, -$0.gewicht, $0.zeit) < ($1.imPlan ? 1 : 0, -$1.gewicht, $1.zeit) }
        return n
    }

    /// Hinweise aus einem geladenen Raum (Zeitfenster, ohne Plauderei), neueste zuletzt
    public static func hinweise(_ r: Matrix.Raum, fenster: Bool = true, kuerzel: [String], namen: [String], klassen: [String]) -> [Hinweis] {
        r.nachrichten.filter { !fenster || imFenster($0.zeit) }
            .compactMap { hinweis($0, wer: r.name(von: $0.absender), kuerzel: kuerzel, namen: namen, klassen: klassen) }
    }
}
