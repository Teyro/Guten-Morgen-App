import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Untis-Sicherung vom iPhone: liest WebUntis komplett aus (wie DammTable `werkzeuge/untis-sicherung.mjs`, gleiches Format)
/// und legt `Untis/untis-plan.json` in die Nextcloud der Schule. Nur GutenMorgen, werktags einmal zwischen 5 und 7 Uhr.
public extension Untis {
    /// Anmelden mit Link/QR, Benutzer und Schlüssel (sonst Passwort)
    internal static func oeffnen(link: String, schule: String, benutzer: String, passwort: String, schluessel: String) async throws -> Sitzung {
        let q = qr(link)
        guard let z = q.map({ (basis: $0.basis, schule: $0.schule) }) ?? server(url: link, schule: schule) else { throw Fehler.text("WebUntis ist nicht eingerichtet.") }
        let s = try Sitzung(basis: z.basis, schule: z.schule)
        let nutzer = (q?.benutzer).flatMap { $0.isEmpty ? nil : $0 } ?? benutzer.trimmingCharacters(in: .whitespaces)
        let geheim = (q?.schluessel).flatMap { $0.isEmpty ? nil : $0 } ?? schluessel
        if !geheim.isEmpty { _ = try await s.anmeldenMitSchluessel(benutzer: nutzer, schluessel: geheim) }
        else { _ = try await s.rufe("authenticate", ["user": nutzer, "password": passwort, "client": "GutenMorgen"]) }
        return s
    }

    /// Ist jetzt ein Lauf fällig? Mo–Fr, 5:00–6:59, heute noch nicht
    static func sicherungFaellig(jetzt: Date = Date(), zuletzt: String) -> Bool {
        let k = Zeit.kalender
        let wt = k.component(.weekday, from: jetzt), h = k.component(.hour, from: jetzt)
        return (2...6).contains(wt) && (5..<7).contains(h) && zuletzt != Zeit.iso(jetzt)
    }

    /// Komplette Sicherung als JSON (diese und nächste Woche, alle Klassen und Lehrkräfte, Pausenaufsichten)
    static func sicherungErstellen(link: String, schule: String, benutzer: String, passwort: String, schluessel: String, jetzt: Date = Date()) async throws -> Data {
        let s = try await oeffnen(link: link, schule: schule, benutzer: benutzer, passwort: passwort, schluessel: schluessel)
        defer { Task { _ = try? await s.rufe("logout") } }
        func liste(_ m: String) async -> [[String: Any]] { ((try? await s.rufe(m)) as? [[String: Any]]) ?? [] }
        func text(_ o: [String: Any], _ k: String) -> String { o[k] as? String ?? "" }
        func zahl(_ o: [String: Any], _ k: String) -> Int { (o[k] as? NSNumber)?.intValue ?? 0 }
        func uhr(_ z: Int) -> String { String(format: "%02d:%02d", z / 100, z % 100) }

        let raster = try await s.rufe("getTimegridUnits") as? [[String: Any]] ?? []
        let klassen = try await s.rufe("getKlassen") as? [[String: Any]] ?? []
        let lehrer = await liste("getTeachers"), faecher = await liste("getSubjects"), raeume = await liste("getRooms"), ferien = await liste("getHolidays")
        let jahr = (try? await s.rufe("getCurrentSchoolyear")) as? [String: Any]

        let k = Zeit.kalender
        var montag = k.date(from: k.dateComponents([.yearForWeekOfYear, .weekOfYear], from: jetzt)) ?? jetzt
        if [1, 7].contains(k.component(.weekday, from: jetzt)) { montag = k.date(byAdding: .day, value: 7, to: montag) ?? montag }
        let bis = k.date(byAdding: .day, value: 11, to: montag) ?? montag
        let felder = ["id", "name", "longname"]
        func plan(_ typ: Int, _ id: Int) async -> [[String: Any]] {
            let o: [String: Any] = ["element": ["id": id, "type": typ], "startDate": Untis.zahl(montag), "endDate": Untis.zahl(bis),
                                    "showInfo": true, "showSubstText": true, "showLsText": true,
                                    "klasseFields": felder, "teacherFields": felder, "subjectFields": felder, "roomFields": felder]
            return ((try? await s.rufe("getTimetable", ["options": o])) as? [[String: Any]] ?? []).map(sicherungStunde)
        }
        var pk: [String: Any] = [:], pl: [String: Any] = [:], stunden = 0
        // kleine Pause je Abruf, damit WebUntis die vielen Anfragen nicht drosselt (wie im Exporter)
        for kl in klassen { let p = await plan(1, zahl(kl, "id")); stunden += p.count; pk[text(kl, "name")] = p; try? await Task.sleep(for: .milliseconds(60)) }
        for l in lehrer { pl[text(l, "name")] = await plan(2, zahl(l, "id")); try? await Task.sleep(for: .milliseconds(60)) }
        // Schutz: lieber nichts hochladen als eine leere Sicherung über die gute legen
        guard !klassen.isEmpty, stunden > 0 else { throw Fehler.text("WebUntis lieferte keine Stunden – Sicherung nicht überschrieben.") }

        let stempel = ISO8601DateFormatter()
        let tag: (Date) -> String = { Zeit.iso($0) }
        func paar(_ l: [[String: Any]]) -> [[String: String]] { l.map { ["name": text($0, "name"), "lang": text($0, "longName")] } }
        var o: [String: Any] = ["version": 1, "erstellt": stempel.string(from: Date()), "schule": s.schule, "quelle": "GutenMorgen"]
        o["zeitraum"] = ["von": tag(montag), "bis": tag(bis)]
        o["raster"] = raster.map { t -> [String: Any] in
            let e: [[String: String]] = (t["timeUnits"] as? [[String: Any]] ?? []).map { ["name": text($0, "name"), "von": uhr(zahl($0, "startTime")), "bis": uhr(zahl($0, "endTime"))] }
            return ["tag": zahl(t, "day"), "einheiten": e]
        }
        o["klassen"] = paar(klassen)
        o["lehrer"] = lehrer.map { l -> [String: String] in ["name": text(l, "name"), "lang": [text(l, "foreName"), text(l, "longName")].filter { !$0.isEmpty }.joined(separator: " ")] }
        o["faecher"] = paar(faecher)
        o["raeume"] = paar(raeume)
        o["ferien"] = ferien.map { f -> [String: String] in ["name": text(f, "longName").isEmpty ? text(f, "name") : text(f, "longName"), "von": iso(zahl(f, "startDate")), "bis": iso(zahl(f, "endDate"))] }
        o["plaene"] = ["klassen": pk, "lehrer": pl]
        o["aufsichten"] = await aufsichten(s, lehrer: lehrer.map { (text($0, "name"), zahl($0, "id")) }, von: tag(montag), bis: tag(bis))
        if let j = jahr { o["schuljahr"] = ["name": text(j, "name"), "von": iso(zahl(j, "startDate")), "bis": iso(zahl(j, "endDate"))] } else { o["schuljahr"] = NSNull() }
        return try JSONSerialization.data(withJSONObject: o)
    }

    /// Eine Stunde im Format der Sicherung
    static func sicherungStunde(_ s: [String: Any]) -> [String: Any] {
        func namen(_ f: String, original: Bool = false) -> [String] {
            (s[f] as? [[String: Any]] ?? []).compactMap { (original ? $0["orgname"] as? String : nil) ?? $0["name"] as? String }
        }
        func z(_ k: String) -> Int { (s[k] as? NSNumber)?.intValue ?? 0 }
        var o: [String: Any] = ["datum": iso(z("date")), "von": String(format: "%02d:%02d", z("startTime") / 100, z("startTime") % 100),
                                "bis": String(format: "%02d:%02d", z("endTime") / 100, z("endTime") % 100),
                                "klassen": namen("kl"), "faecher": namen("su"), "lehrer": namen("te"), "raeume": namen("ro")]
        if (s["te"] as? [[String: Any]] ?? []).contains(where: { $0["orgname"] != nil }) { o["lehrerVorher"] = namen("te", original: true) }
        for (von, nach) in [("code", "code"), ("lstext", "text"), ("substText", "vertretung"), ("info", "info")] {
            if let t = s[von] as? String, !t.isEmpty { o[nach] = t }
        }
        return o
    }

    /// Pausenaufsichten aus der REST-Ansicht von WebUntis (wie im Exporter); klappt das nicht, bleibt es leer
    private static func aufsichten(_ s: Sitzung, lehrer: [(String, Int)], von: String, bis: String) async -> [String: Any] {
        var aus: [String: [[String: String]]] = [:]
        guard let tu = URL(string: s.basis + "/WebUntis/api/token/new"),
              let t = try? await s.netz.data(from: tu), (t.1 as? HTTPURLResponse)?.statusCode == 200,
              let jwt = String(data: t.0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return [:] }
        for (i, (name, id)) in lehrer.enumerated() {
            guard let u = URL(string: s.basis + "/WebUntis/api/rest/view/v1/timetable/entries?start=\(von)&end=\(bis)&format=4&resourceType=TEACHER&resources=\(id)&periodTypes=&timetableType=STANDARD") else { continue }
            var r = URLRequest(url: u, timeoutInterval: 20)
            r.setValue("Bearer " + jwt, forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let a = try? await s.netz.data(for: r), (a.1 as? HTTPURLResponse)?.statusCode == 200,
                  let o = try? JSONSerialization.jsonObject(with: a.0) as? [String: Any] else { if i == 0 { return [:] }; continue }
            for tag in o["days"] as? [[String: Any]] ?? [] {
                for e in tag["gridEntries"] as? [[String: Any]] ?? [] {
                    let typ = (e["type"] as? String) ?? (e["entryType"] as? String) ?? ""
                    guard typ.range(of: "break|supervision|aufsicht", options: [.regularExpression, .caseInsensitive]) != nil else { continue }
                    let pos = e.keys.filter { $0.hasPrefix("position") }.sorted().flatMap { e[$0] as? [[String: Any]] ?? [] }.map { ($0["current"] as? [String: Any]) ?? $0 }
                    let bereich = pos.filter { !(($0["type"] as? String) ?? "").lowercased().contains("teacher") }
                        .compactMap { ($0["longName"] ?? $0["displayName"] ?? $0["shortName"]) as? String }.first
                        ?? (e["name"] as? String) ?? (e["lessonText"] as? String) ?? "Aufsicht"
                    let dauer = e["duration"] as? [String: Any] ?? [:]
                    let start = (dauer["start"] as? String) ?? (tag["date"] as? String) ?? "", ende = dauer["end"] as? String ?? ""
                    func zeit(_ x: String) -> String { x.count >= 16 ? String(x.dropFirst(11).prefix(5)) : "" }
                    aus[name, default: []].append(["datum": String(start.prefix(10)), "von": zeit(start), "bis": zeit(ende), "bereich": bereich])
                }
            }
        }
        return aus
    }
}
