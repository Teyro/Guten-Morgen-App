import Foundation

/// Chat über den Matrix-Server der Schule (IServ-Messenger, Element): Anmeldung mit den IServ-Zugangsdaten,
/// Räume mit Nachrichten über /sync, Antworten, Reaktionen, Bearbeiten/Löschen, Anhänge, Einladungen und neue Direktchats.
/// shortcut: keine Ende-zu-Ende-Verschlüsselung – nachrüsten, wenn die Schule E2EE erzwingt.
public struct Matrix: Sendable {
    public static let server = "https://s5586.schuldock.de"
    public var token: String
    /// eigene Matrix-ID (@benutzer:server)
    public var ich: String

    public init(token: String, ich: String) { self.token = token; self.ich = ich }

    public struct Nachricht: Hashable, Identifiable, Sendable, Codable {
        public var id: String
        public var absender: String
        public var text: String
        public var zeit: Date
        public var verschluesselt = false
        /// Bild, Video, Audio oder Datei (dann ist [text] nur Beschriftung bzw. „📷 Foto“)
        public var anhang: Anhang?
        /// Antwort auf diese Nachricht (Event-ID), leer = keine Antwort
        public var antwortAuf = ""
        public var bearbeitet = false
        public var reaktionen: [Reaktion] = []

        /// Emoji → Absender, in der Reihenfolge des ersten Auftretens
        public var reaktionenGruppiert: [ReaktionGruppe] {
            var r: [ReaktionGruppe] = []
            for x in reaktionen {
                if let i = r.firstIndex(where: { $0.emoji == x.emoji }) { r[i].wer.append(x.absender) } else { r.append(ReaktionGruppe(emoji: x.emoji, wer: [x.absender])) }
            }
            return r
        }
    }

    public struct ReaktionGruppe: Hashable, Sendable {
        public var emoji: String
        public var wer: [String]
    }

    public struct Reaktion: Hashable, Sendable, Codable {
        public var id: String
        public var absender: String
        public var emoji: String
    }

    /// Jemand aus dem Verzeichnis des Chat-Servers (Kollegium, Eltern)
    public struct Person: Hashable, Identifiable, Sendable, Codable {
        public var id: String
        public var name: String
        public var bild = ""
        public init(id: String, name: String, bild: String = "") { self.id = id; self.name = name; self.bild = bild }
    }

    public struct Anhang: Hashable, Sendable, Codable {
        public enum Art: String, Sendable, Codable { case bild, video, audio, datei }
        public var art: Art
        public var mxc: String
        public var name: String
        /// eigener Text zum Anhang (nicht nur der Dateiname)
        public var beschriftung = ""
        public var breite = 0, hoehe = 0
        /// Vorschaubild (bei Videos)
        public var vorschau = ""
        public init(art: Art, mxc: String, name: String, beschriftung: String = "", breite: Int = 0, hoehe: Int = 0, vorschau: String = "") {
            self.art = art; self.mxc = mxc; self.name = name; self.beschriftung = beschriftung; self.breite = breite; self.hoehe = hoehe; self.vorschau = vorschau
        }
    }

    public struct Raum: Hashable, Identifiable, Sendable, Codable {
        public var id: String
        public var titel = ""
        /// Matrix-ID → Anzeigename
        public var namen: [String: String] = [:]
        /// andere Mitglieder (für Direktchats ohne Raumnamen)
        public var helden: [String] = []
        public var ungelesen = 0
        /// angepinnt = Favorit (Tag „m.favourite“, gleich wie in Element)
        public var angepinnt = false
        public var verschluesselt = false
        public var nachrichten: [Nachricht] = []
        /// Matrix-ID → Profilbild (mxc://…); [avatar] = Bild des Raums
        public var bilder: [String: String] = [:]
        public var avatar = ""
        /// Einladung, noch nicht angenommen ([einlader] = wer einlädt)
        public var einladung = false
        public var einlader = ""
        /// Direktchat mit dieser Person (aus „m.direct“, wie Element)
        public var partner = ""
        /// Merkzeichen für ältere Nachrichten (leer = Anfang erreicht oder unbekannt)
        public var vorher = ""
        /// wer gerade tippt (ohne mich)
        public var tippen: [String] = []

        public init(id: String) { self.id = id }

        /// die andere Person im Direktchat (sonst leer)
        public var gegenueber: String { !partner.isEmpty ? partner : helden.count == 1 ? helden[0] : "" }
        public var gruppe: Bool { gegenueber.isEmpty && (helden.count > 1 || !titel.isEmpty) }

        /// Bild für die Liste: Raumbild, im Direktchat das der anderen Person
        public var bild: String { avatar.isEmpty && !gegenueber.isEmpty ? bilder[gegenueber] ?? "" : avatar }

        public var name: String {
            if !titel.isEmpty { return titel }
            if !gegenueber.isEmpty { return name(von: gegenueber) }
            let h = helden.map { namen[$0] ?? Matrix.lokal($0) }
            return h.isEmpty ? (einlader.isEmpty ? "Chat" : name(von: einlader)) : h.joined(separator: ", ")
        }
        public func name(von id: String) -> String { namen[id] ?? Matrix.lokal(id) }
        public var letzte: Date { nachrichten.last?.zeit ?? .distantPast }
    }

    public enum Fehler: LocalizedError {
        case anmeldung, server(Int, String)
        public var errorDescription: String? {
            switch self {
            case .anmeldung: "Anmeldung am Chat fehlgeschlagen – IServ-Benutzername und Passwort prüfen."
            case .server(let s, let t): "Chat-Server antwortet nicht (HTTP \(s))\(t.isEmpty ? "" : ": \(t)")."
            }
        }
    }

    /// „@vorname.name:s5586.schuldock.de“ → „vorname.name“
    public static func lokal(_ id: String) -> String {
        String(id.dropFirst(id.hasPrefix("@") ? 1 : 0).split(separator: ":").first ?? "")
    }

    /// „Christian Normann-Admin“ → („Christian Normann“, true) – IServ hängt Admin-Konten „-Admin“ an
    public static func ohneAdmin(_ name: String) -> (name: String, admin: Bool) {
        let t = name.trimmingCharacters(in: .whitespaces)
        guard let r = t.range(of: #"[\s-]+admin$"#, options: [.regularExpression, .caseInsensitive]), r.lowerBound > t.startIndex else { return (name, false) }
        return (String(t[..<r.lowerBound]).trimmingCharacters(in: .whitespaces), true)
    }

    /// Benutzername zum Anzeigen – nil, wenn es nur eine technische Kennung ist (UUID oder Nummer wie bei Schuldock)
    public static func lesbareKennung(_ id: String) -> String? {
        let l = lokal(id)
        return l.range(of: #"^([0-9a-f]{8}-[0-9a-f-]{20,}|[0-9]+)$"#, options: [.regularExpression, .caseInsensitive]) == nil ? l : nil
    }

    /// Eingabe als Kennung: „@name:server“ bleibt, eine Nummer oder ein Benutzername ohne Leerzeichen bekommt den eigenen Server
    public static func kennung(_ text: String, ich: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        if t.hasPrefix("@"), t.contains(":") { return t }
        guard t.count >= 3, t.range(of: #"^[a-z0-9._=\-]+$"#, options: .regularExpression) != nil, let server = ich.split(separator: ":", maxSplits: 1).last, ich.contains(":") else { return nil }
        return "@\(t):\(server)"
    }

    // MARK: Netz

    static func anfrage(_ pfad: String, methode: String = "GET", token: String? = nil, koerper: [String: Any]? = nil, frist: TimeInterval = 30) async throws -> [String: Any] {
        var r = URLRequest(url: URL(string: server + pfad)!, timeoutInterval: frist)
        r.httpMethod = methode
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let koerper { r.httpBody = try JSONSerialization.data(withJSONObject: koerper); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (d, a) = try await URLSession.shared.data(for: r)
        let s = (a as? HTTPURLResponse)?.statusCode ?? 0
        let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        // 403 mit Token = in diesem Raum nicht erlaubt, die Anmeldung gilt weiter (fällt unten in den Server-Fehler)
        if s == 401 || (s == 403 && token == nil) { throw Fehler.anmeldung }
        guard (200..<300).contains(s) else { throw Fehler.server(s, j["error"] as? String ?? "") }
        return j
    }

    /// IServ-Login ist oft die E-Mail (Schuldock-SSO), der Chat kennt meist nur den Namen davor → nacheinander probieren
    public static func kennungen(_ benutzer: String) -> [[String: String]] {
        let b = benutzer.trimmingCharacters(in: .whitespaces).lowercased()
        guard let at = b.firstIndex(of: "@"), !b.hasPrefix("@") else { return [["type": "m.id.user", "user": b]] }
        return [["type": "m.id.user", "user": String(b[..<at])], ["type": "m.id.thirdparty", "medium": "email", "address": b], ["type": "m.id.user", "user": b]]
    }

    public static func anmelden(benutzer: String, passwort: String) async throws -> Matrix {
        for k in kennungen(benutzer) {
            let j: [String: Any]
            do {
                j = try await anfrage("/_matrix/client/v3/login", methode: "POST", koerper: [
                    "type": "m.login.password", "identifier": k,
                    "password": passwort, "initial_device_display_name": Marke.schule ? "DammAPP" : "GutenMorgen"])
            } catch Fehler.anmeldung { continue } // nur falsche Kennung → nächste; Netzfehler durchreichen
            if let t = j["access_token"] as? String, let u = j["user_id"] as? String { return Matrix(token: t, ich: u) }
        }
        throw Fehler.anmeldung
    }

    /// Ein /sync: [seit] leer = erster Abruf (je Raum die letzten 30 Nachrichten), [warten] ms Long-Poll
    public func sync(seit: String, warten: Int = 0) async throws -> [String: Any] {
        let filter = #"{"room":{"timeline":{"limit":30},"state":{"lazy_load_members":true}}}"#
        var q = "filter=" + filter.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! + "&timeout=\(warten)"
        if !seit.isEmpty { q += "&since=" + seit.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }
        return try await Self.anfrage("/_matrix/client/v3/sync?" + q, token: token, frist: TimeInterval(warten / 1000 + 30))
    }

    static func txn() -> String { "dm\(Int(Date().timeIntervalSince1970 * 1000))\(Int.random(in: 100...999))" }

    func schicken(_ raum: String, _ typ: String, _ inhalt: [String: Any]) async throws {
        _ = try await Self.anfrage("/_matrix/client/v3/rooms/\(Self.pfad(raum))/send/\(typ)/\(Self.txn())", methode: "PUT", token: token, koerper: inhalt)
    }

    /// Text senden; [antwortAuf] = Event-ID der Nachricht, auf die geantwortet wird
    public func senden(raum: String, text: String, antwortAuf: String = "") async throws {
        var c: [String: Any] = ["msgtype": "m.text", "body": text]
        if !antwortAuf.isEmpty { c["m.relates_to"] = ["m.in_reply_to": ["event_id": antwortAuf]] }
        try await schicken(raum, "m.room.message", c)
    }

    /// Eigene Nachricht ändern (wie „Bearbeiten“ in Element)
    public func bearbeiten(raum: String, event: String, text: String) async throws {
        try await schicken(raum, "m.room.message", ["msgtype": "m.text", "body": "* " + text,
            "m.new_content": ["msgtype": "m.text", "body": text], "m.relates_to": ["rel_type": "m.replace", "event_id": event]])
    }

    /// Nachricht oder Reaktion löschen (Redaction)
    public func loeschen(raum: String, event: String) async throws {
        _ = try await Self.anfrage("/_matrix/client/v3/rooms/\(Self.pfad(raum))/redact/\(Self.pfad(event))/\(Self.txn())", methode: "PUT", token: token, koerper: [:])
    }

    public func reagieren(raum: String, event: String, emoji: String) async throws {
        try await schicken(raum, "m.reaction", ["m.relates_to": ["rel_type": "m.annotation", "event_id": event, "key": emoji]])
    }

    /// „tippt …“ bei den anderen anzeigen
    public func tippt(raum: String, _ an: Bool) async {
        _ = try? await Self.anfrage("/_matrix/client/v3/rooms/\(Self.pfad(raum))/typing/\(Self.pfad(ich))", methode: "PUT", token: token,
                                    koerper: an ? ["typing": true, "timeout": 8000] : ["typing": false])
    }

    /// Datei hochladen → mxc://…
    public func hochladen(_ daten: Data, name: String, typ: String) async throws -> String {
        var r = URLRequest(url: URL(string: Self.server + "/_matrix/media/v3/upload?filename=" + Self.pfad(name))!, timeoutInterval: 120)
        r.httpMethod = "POST"
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue(typ, forHTTPHeaderField: "Content-Type")
        let (d, a) = try await URLSession.shared.upload(for: r, from: daten)
        let s = (a as? HTTPURLResponse)?.statusCode ?? 0
        let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        guard (200..<300).contains(s), let u = j["content_uri"] as? String else { throw Fehler.server(s, j["error"] as? String ?? "") }
        return u
    }

    /// Foto/Video/Datei senden (erst hochladen, dann als Nachricht)
    public func anhangSenden(raum: String, daten: Data, name: String, typ: String, breite: Int = 0, hoehe: Int = 0) async throws {
        let mxc = try await hochladen(daten, name: name, typ: typ)
        let art = typ.hasPrefix("image/") ? "m.image" : typ.hasPrefix("video/") ? "m.video" : typ.hasPrefix("audio/") ? "m.audio" : "m.file"
        var info: [String: Any] = ["mimetype": typ, "size": daten.count]
        if breite > 0 { info["w"] = breite; info["h"] = hoehe }
        try await schicken(raum, "m.room.message", ["msgtype": art, "body": name, "url": mxc, "info": info])
    }

    /// Ältere Nachrichten eines Raums (rückwärts ab [von])
    public func aelter(raum: String, von: String, anzahl: Int = 40) async throws -> [String: Any] {
        let f = #"{"lazy_load_members":true}"#.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        return try await Self.anfrage("/_matrix/client/v3/rooms/\(Self.pfad(raum))/messages?dir=b&limit=\(anzahl)&filter=\(f)" + (von.isEmpty ? "" : "&from=" + Self.pfad(von)), token: token)
    }

    /// Einladung annehmen / ablehnen (bzw. Raum verlassen)
    public func beitreten(raum: String) async throws { _ = try await Self.anfrage("/_matrix/client/v3/join/\(Self.pfad(raum))", methode: "POST", token: token, koerper: [:]) }
    public func verlassen(raum: String) async throws { _ = try await Self.anfrage("/_matrix/client/v3/rooms/\(Self.pfad(raum))/leave", methode: "POST", token: token, koerper: [:]) }

    /// Personen im Verzeichnis des Chat-Servers suchen (Name oder Benutzername)
    public func personen(_ text: String) async throws -> [Person] {
        let j = try await Self.anfrage("/_matrix/client/v3/user_directory/search", methode: "POST", token: token, koerper: ["search_term": text, "limit": 50])
        return (j["results"] as? [[String: Any]] ?? []).compactMap { p in
            guard let id = p["user_id"] as? String, id != ich else { return nil }
            return Person(id: id, name: p["display_name"] as? String ?? Matrix.lokal(id), bild: p["avatar_url"] as? String ?? "")
        }
    }

    /// Alle, die in einem Raum sind (Anzeigename, Bild) – IServ lässt die Verzeichnissuche oft nur wenige finden
    public func mitglieder(_ raum: String) async throws -> [Person] {
        let j = try await Self.anfrage("/_matrix/client/v3/rooms/\(Self.pfad(raum))/joined_members", token: token)
        return (j["joined"] as? [String: Any] ?? [:]).compactMap { id, w in
            guard id != ich else { return nil }
            let p = w as? [String: Any] ?? [:]
            return Person(id: id, name: p["display_name"] as? String ?? Matrix.lokal(id), bild: p["avatar_url"] as? String ?? "")
        }
    }

    /// Passt [p] zur Suche? Jedes Wort muss am Anfang eines Namensteils oder im Benutzernamen stehen
    public static func passt(_ p: Person, _ suche: String) -> Bool {
        let teile = (p.name + " " + lokal(p.id).replacingOccurrences(of: #"[._-]"#, with: " ", options: .regularExpression)).lowercased().split(whereSeparator: \.isWhitespace)
        return suche.lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { w in teile.contains { $0.hasPrefix(w) } }
    }

    /// Profil (Anzeigename, Bild) – wenn der Raum es nicht mitliefert
    public func profil(_ id: String) async -> Person? {
        guard let j = try? await Self.anfrage("/_matrix/client/v3/profile/\(Self.pfad(id))", token: token) else { return nil }
        return Person(id: id, name: j["displayname"] as? String ?? Matrix.lokal(id), bild: j["avatar_url"] as? String ?? "")
    }

    /// Neuen Direktchat anlegen und (wie Element) in „m.direct“ eintragen; [direkt] = bisherige Liste
    public func direktChat(mit id: String, direkt: [String: [String]]) async throws -> String {
        let j = try await Self.anfrage("/_matrix/client/v3/createRoom", methode: "POST", token: token,
                                       koerper: ["is_direct": true, "invite": [id], "preset": "trusted_private_chat"])
        guard let raum = j["room_id"] as? String else { throw Fehler.server(0, "Kein Raum") }
        var d = direkt; d[id, default: []].append(raum)
        _ = try? await Self.anfrage("/_matrix/client/v3/user/\(Self.pfad(ich))/account_data/m.direct", methode: "PUT", token: token, koerper: d)
        return raum
    }

    /// Gelesen bis [event] (Lesebestätigung + Marker)
    public func gelesen(raum: String, event: String) async {
        _ = try? await Self.anfrage("/_matrix/client/v3/rooms/\(Self.pfad(raum))/read_markers", methode: "POST", token: token,
                                    koerper: ["m.fully_read": event, "m.read": event])
    }

    /// Anpinnen = Favorit in Matrix (erscheint auch in Element oben)
    public func anpinnen(raum: String, _ an: Bool) async throws {
        _ = try await Self.anfrage("/_matrix/client/v3/user/\(Self.pfad(ich))/rooms/\(Self.pfad(raum))/tags/m.favourite", methode: an ? "PUT" : "DELETE", token: token, koerper: an ? ["order": 0.5] : nil)
    }

    public func abmelden() async { _ = try? await Self.anfrage("/_matrix/client/v3/logout", methode: "POST", token: token, koerper: [:]) }

    /// mxc://server/id → Pfad zum (angemeldeten) Laden; [groesse] > 0 = Vorschaubild
    public static func medienPfad(_ mxc: String, groesse: Int = 0) -> String? {
        let t = mxc.split(separator: "/", omittingEmptySubsequences: true)
        guard mxc.hasPrefix("mxc://"), t.count == 3 else { return nil }
        let s = pfad(String(t[1])), id = pfad(String(t[2]))
        return groesse > 0 ? "/_matrix/client/v1/media/thumbnail/\(s)/\(id)?width=\(groesse)&height=\(groesse)&method=scale"
                           : "/_matrix/client/v1/media/download/\(s)/\(id)"
    }

    /// Bild/Datei laden (mit Anmeldung, wie Element)
    /// Bild/Datei laden. Reihenfolge: v1 (angemeldet) Vorschau → v1 ganz → alter v3-Weg; http(s)-Adressen direkt.
    /// Manche Profilbilder kommen nur über einen dieser Wege (z. B. kein Vorschaubild für das Format).
    public func medien(_ mxc: String, groesse: Int = 0) async throws -> Data {
        if mxc.hasPrefix("http"), let u = URL(string: mxc) { return try await laden(u) }
        guard Self.medienPfad(mxc, groesse: groesse) != nil else { throw Fehler.server(0, "keine mxc-Adresse") }
        var wege: [String] = []
        if groesse > 0 { wege.append(Self.medienPfad(mxc, groesse: groesse)!) }
        wege.append(Self.medienPfad(mxc)!)
        let alt = wege.map { $0.replacingOccurrences(of: "/_matrix/client/v1/media/", with: "/_matrix/media/v3/") }
        var letzter: Error = Fehler.server(0, "")
        for p in wege + alt {
            do { return try await laden(URL(string: Self.server + p)!) } catch { letzter = error }
        }
        throw letzter
    }

    private func laden(_ u: URL) async throws -> Data {
        var r = URLRequest(url: u, timeoutInterval: 60)
        if u.absoluteString.hasPrefix(Self.server) { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (d, a) = try await URLSession.shared.data(for: r)
        let s = (a as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(s) else { throw Fehler.server(s, "") }
        return d
    }

    /// Profil wie [profil], aber mit Fehlertext (für die Diagnose)
    public func profilMitFehler(_ id: String) async -> (Person?, String) {
        do {
            let j = try await Self.anfrage("/_matrix/client/v3/profile/\(Self.pfad(id))", token: token)
            return (Person(id: id, name: j["displayname"] as? String ?? Matrix.lokal(id), bild: j["avatar_url"] as? String ?? ""), "")
        } catch { return (nil, error.localizedDescription) }
    }

    /// Anhang aus dem Inhalt einer Nachricht (msgtype m.image/m.video/m.audio/m.file)
    static func anhang(_ c: [String: Any]) -> Anhang? {
        let art: Anhang.Art
        switch c["msgtype"] as? String {
        case "m.image", "m.sticker": art = .bild
        case "m.video": art = .video
        case "m.audio": art = .audio
        case "m.file": art = .datei
        default: return nil
        }
        // shortcut: verschlüsselte Anhänge (content.file) werden nicht entschlüsselt – nur angezeigt, dass es einen gibt
        guard let mxc = c["url"] as? String ?? (c["file"] as? [String: Any])?["url"] as? String else { return nil }
        let body = c["body"] as? String ?? "", datei = c["filename"] as? String ?? ""
        let info = c["info"] as? [String: Any] ?? [:]
        return Anhang(art: art, mxc: mxc, name: datei.isEmpty ? body : datei, beschriftung: !datei.isEmpty && body != datei ? body : "",
                      breite: (info["w"] as? NSNumber)?.intValue ?? 0, hoehe: (info["h"] as? NSNumber)?.intValue ?? 0,
                      vorschau: info["thumbnail_url"] as? String ?? "")
    }

    /// Kurzer Text für Liste, Suche und Mitteilungen
    public static func anhangText(_ a: Anhang) -> String {
        if !a.beschriftung.isEmpty { return a.beschriftung }
        switch a.art {
        case .bild: return "📷 Foto"
        case .video: return "🎬 Video"
        case .audio: return "🎤 Sprachnachricht"
        case .datei: return "📎 " + a.name
        }
    }

    static func pfad(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }

    // MARK: Lesen

    /// Angepinnte oben, sonst neueste zuerst
    public static func sortiert(_ r: [Raum]) -> [Raum] { r.sorted { ($0.angepinnt ? 1 : 0, $0.letzte) > ($1.angepinnt ? 1 : 0, $1.letzte) } }

    /// Suche in Chat-Namen und Nachrichten (Groß-/Kleinschreibung egal)
    public static func suchen(_ r: [Raum], _ text: String) -> [Raum] {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return r }
        return r.filter { $0.name.localizedCaseInsensitiveContains(t) || $0.nachrichten.contains { $0.text.localizedCaseInsensitiveContains(t) } }
    }

    /// „m.direct“ aus einem /sync (Person → Direktchats), nil = nicht dabei
    public static func direkt(_ j: [String: Any]) -> [String: [String]]? {
        let e = ((j["account_data"] as? [String: Any])?["events"] as? [[String: Any]] ?? []).last { $0["type"] as? String == "m.direct" }
        return e.map { ($0["content"] as? [String: Any] ?? [:]).compactMapValues { $0 as? [String] } }
    }

    /// Antwort von /sync in die bekannten Räume einarbeiten; liefert die Räume (neueste zuerst) und das Merkzeichen für den nächsten Abruf.
    /// [direkt] = Direktchats aus „m.direct“ (Person → Räume)
    public static func einarbeiten(_ j: [String: Any], in alt: [Raum], ich: String = "", direkt: [String: [String]] = [:]) -> (raeume: [Raum], weiter: String) {
        var raeume = Dictionary(alt.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rooms = j["rooms"] as? [String: Any] ?? [:]
        for id in (rooms["leave"] as? [String: Any] ?? [:]).keys { raeume[id] = nil }
        // Einladungen: nur „gestrippter“ Zustand (Name, wer einlädt)
        for (id, wert) in rooms["invite"] as? [String: Any] ?? [:] {
            var raum = raeume[id] ?? Raum(id: id)
            raum.einladung = true
            for e in ((wert as? [String: Any])?["invite_state"] as? [String: Any])?["events"] as? [[String: Any]] ?? [] {
                ereignis(e, in: &raum)
                if e["type"] as? String == "m.room.member", e["state_key"] as? String == ich, let s = e["sender"] as? String { raum.einlader = s }
            }
            if raum.nachrichten.isEmpty {
                let wer = raum.einlader.isEmpty ? "Jemand" : raum.name(von: raum.einlader)
                raum.nachrichten = [Nachricht(id: "einladung-" + id, absender: raum.einlader, text: "\(wer) lädt dich in den Chat ein", zeit: Date())]
            }
            raeume[id] = raum
        }
        for (id, wert) in rooms["join"] as? [String: Any] ?? [:] {
            guard let r = wert as? [String: Any] else { continue }
            var raum = raeume[id] ?? Raum(id: id)
            if raum.einladung { raum.einladung = false; raum.nachrichten = [] }
            let tl = r["timeline"] as? [String: Any] ?? [:]
            if tl["limited"] as? Bool == true || raum.vorher.isEmpty { raum.vorher = tl["prev_batch"] as? String ?? raum.vorher }
            if tl["limited"] as? Bool == true { raum.nachrichten = [] } // Lücke: nur das Neue zeigen (Älteres per Nachladen)
            for e in ((r["state"] as? [String: Any])?["events"] as? [[String: Any]] ?? []) + (tl["events"] as? [[String: Any]] ?? []) {
                ereignis(e, in: &raum)
            }
            for e in (r["account_data"] as? [String: Any])?["events"] as? [[String: Any]] ?? [] where e["type"] as? String == "m.tag" {
                raum.angepinnt = ((e["content"] as? [String: Any])?["tags"] as? [String: Any])?["m.favourite"] != nil
            }
            for e in (r["ephemeral"] as? [String: Any])?["events"] as? [[String: Any]] ?? [] where e["type"] as? String == "m.typing" {
                raum.tippen = ((e["content"] as? [String: Any])?["user_ids"] as? [String] ?? []).filter { $0 != ich }
            }
            if let h = (r["summary"] as? [String: Any])?["m.heroes"] as? [String] { raum.helden = h }
            if let u = (r["unread_notifications"] as? [String: Any])?["notification_count"] as? Int { raum.ungelesen = u }
            raum.nachrichten = Array(raum.nachrichten.suffix(1000))
            raeume[id] = raum
        }
        // Direktchats: Partner aus „m.direct“ (sonst bleibt nur m.heroes – fehlt bei manchen Räumen)
        for (person, liste) in direkt { for id in liste where raeume[id] != nil { raeume[id]!.partner = person } }
        return (sortiert(Array(raeume.values)), j["next_batch"] as? String ?? "")
    }

    /// Antwort von /messages (ältere Nachrichten) vorne an den Raum hängen
    public static func aelterEinarbeiten(_ j: [String: Any], in raum: inout Raum) {
        var alt = raum
        alt.nachrichten = []
        for e in j["state"] as? [[String: Any]] ?? [] { ereignis(e, in: &alt) }
        for e in (j["chunk"] as? [[String: Any]] ?? []).reversed() { ereignis(e, in: &alt) }
        raum.namen.merge(alt.namen) { a, _ in a }
        raum.bilder.merge(alt.bilder) { a, _ in a }
        let bekannt = Set(raum.nachrichten.map(\.id))
        raum.nachrichten = alt.nachrichten.filter { !bekannt.contains($0.id) } + raum.nachrichten
        raum.vorher = j["end"] as? String ?? "" // fehlt = Anfang erreicht
    }

    /// Antwort-Zitat alter Clients („> <@x> …“ + Leerzeile) vorne abschneiden
    public static func ohneZitat(_ t: String) -> String {
        guard t.hasPrefix(">") else { return t }
        let z = t.components(separatedBy: "\n")
        guard let i = z.firstIndex(where: { !$0.hasPrefix(">") }) else { return t }
        return z[i...].drop { $0.isEmpty }.joined(separator: "\n")
    }

    /// Ein Ereignis in den Raum einarbeiten: Zustand (Name, Bild, Mitglieder), Nachricht, Bearbeitung, Reaktion, Löschung
    public static func ereignis(_ e: [String: Any], in raum: inout Raum) {
        let typ = e["type"] as? String ?? "", inhalt = e["content"] as? [String: Any] ?? [:]
        let bezug = inhalt["m.relates_to"] as? [String: Any] ?? [:]
        switch typ {
        case "m.room.name": raum.titel = inhalt["name"] as? String ?? ""
        case "m.room.encryption": raum.verschluesselt = true
        case "m.room.avatar": raum.avatar = inhalt["url"] as? String ?? ""
        case "m.room.member":
            if let k = e["state_key"] as? String {
                if let n = inhalt["displayname"] as? String, !n.isEmpty { raum.namen[k] = n }
                if let a = inhalt["avatar_url"] as? String { raum.bilder[k] = a }
            }
        case "m.reaction":
            guard bezug["rel_type"] as? String == "m.annotation", let ziel = bezug["event_id"] as? String, let emoji = bezug["key"] as? String,
                  let eid = e["event_id"] as? String, let i = raum.nachrichten.firstIndex(where: { $0.id == ziel }),
                  !raum.nachrichten[i].reaktionen.contains(where: { $0.id == eid }) else { return }
            raum.nachrichten[i].reaktionen.append(Reaktion(id: eid, absender: e["sender"] as? String ?? "", emoji: emoji))
        case "m.room.redaction":
            guard let ziel = e["redacts"] as? String ?? inhalt["redacts"] as? String else { return }
            raum.nachrichten.removeAll { $0.id == ziel }
            for i in raum.nachrichten.indices { raum.nachrichten[i].reaktionen.removeAll { $0.id == ziel } }
        case "m.room.message", "m.room.encrypted":
            guard let eid = e["event_id"] as? String, !raum.nachrichten.contains(where: { $0.id == eid }) else { return }
            if bezug["rel_type"] as? String == "m.replace" {
                guard let ziel = bezug["event_id"] as? String, let neu = inhalt["m.new_content"] as? [String: Any],
                      let i = raum.nachrichten.firstIndex(where: { $0.id == ziel }), raum.nachrichten[i].absender == e["sender"] as? String else { return }
                let a = anhang(neu)
                raum.nachrichten[i].text = a.map(anhangText) ?? (neu["body"] as? String ?? raum.nachrichten[i].text)
                if a != nil { raum.nachrichten[i].anhang = a }
                raum.nachrichten[i].bearbeitet = true
                return
            }
            let enc = typ == "m.room.encrypted"
            let anhang = enc ? nil : anhang(inhalt)
            let antwort = (bezug["m.in_reply_to"] as? [String: Any])?["event_id"] as? String ?? ""
            let body = inhalt["body"] as? String ?? ""
            let text = enc ? "🔒 Verschlüsselte Nachricht – nur in Element/IServ lesbar" : anhang.map(anhangText) ?? (antwort.isEmpty ? body : ohneZitat(body))
            guard !text.isEmpty else { return } // gelöscht
            let ms = (e["origin_server_ts"] as? NSNumber)?.doubleValue ?? 0
            var n = Nachricht(id: eid, absender: e["sender"] as? String ?? "", text: text, zeit: Date(timeIntervalSince1970: ms / 1000), verschluesselt: enc, anhang: anhang)
            n.antwortAuf = antwort
            raum.nachrichten.append(n)
        default: break
        }
    }
}

/// Zwischenspeicher des Chats: Räume mit Nachrichten und das Merkzeichen des letzten /sync – beim Öffnen sofort da,
/// danach holt der Server nur noch das Neue. Gehört zu einem Konto ([ich]); ein anderes Konto verwirft ihn.
public struct ChatSpeicher: Codable, Sendable {
    public static let version = 1
    public var version = ChatSpeicher.version
    public var ich: String
    public var weiter: String
    public var direkt: [String: [String]]
    public var raeume: [Matrix.Raum]
    /// nachgeladene Profile (Name, Bild) einzelner Personen
    public var profile: [String: Matrix.Person]
    public init(ich: String, weiter: String, direkt: [String: [String]], raeume: [Matrix.Raum], profile: [String: Matrix.Person] = [:]) {
        self.ich = ich; self.weiter = weiter; self.direkt = direkt; self.profile = profile
        // je Raum die letzten 150 Nachrichten reichen zum Anzeigen; Einladungen nicht (kommen beim nächsten Sync wieder)
        self.raeume = raeume.filter { !$0.einladung }.map { var r = $0; r.nachrichten = Array(r.nachrichten.suffix(150)); r.tippen = []; return r }
    }

    public static func lesen(_ u: URL, ich: String) -> ChatSpeicher? {
        guard let d = try? Data(contentsOf: u), let s = try? JSONDecoder().decode(ChatSpeicher.self, from: d),
              s.version == version, s.ich == ich || ich.isEmpty else { return nil }
        return s
    }

    public func schreiben(_ u: URL) { if let d = try? JSONEncoder().encode(self) { try? d.write(to: u, options: .atomic) } }
}
