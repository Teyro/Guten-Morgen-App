import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Nextcloud der Schule über WebDAV: Ordner auflisten und Dateien laden (z. B. die Fußballplatz-Pläne in „DammAPP“).
public struct Nextcloud: Sendable {
    public var server: String
    public var benutzer: String
    public var passwort: String
    /// Nextcloud-Kennung für die Pfade (/dav/files/<kennung>/) – bei der IServ-Anmeldung (SAML) oft anders als der Login-Name
    public var kennung: String?
    public init(server: String, benutzer: String, passwort: String, kennung: String? = nil) {
        self.server = server; self.benutzer = benutzer; self.passwort = passwort; self.kennung = kennung
    }
    private var pfadName: String { kennung.flatMap { $0.isEmpty ? nil : $0 } ?? benutzer }

    public struct Datei: Hashable, Sendable, Codable {
        public var name: String
        public var etag: String
        public var groesse: Int
        public var ordner: Bool
        /// Pfad ab der eigenen Wurzel („DammAPP/Plan.pdf“), Änderungszeit – fehlen in alten Zwischenspeichern
        public var pfad: String? = nil
        public var geaendert: Date? = nil
        public init(name: String, etag: String, groesse: Int, ordner: Bool, pfad: String? = nil, geaendert: Date? = nil) {
            self.name = name; self.etag = etag; self.groesse = groesse; self.ordner = ordner; self.pfad = pfad; self.geaendert = geaendert
        }
    }

    public enum Fehler: LocalizedError {
        case text(String)
        /// HTTP 404: Datei/Ordner gibt es (noch) nicht
        case fehlt(String)
        public var errorDescription: String? {
            switch self { case .text(let t): t; case .fehlt(let was): "Nextcloud: \(was) fehlt." }
        }
    }

    /// WebDAV-Adresse einer Datei/eines Ordners (Ordnernamen mit Umlauten werden kodiert)
    func url(_ pfad: String) -> URL? {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.hasPrefix("http") { s = "https://" + s }
        let kodiert = { (t: String) in t.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? t }
        let marke = "/remote.php/dav/files/"
        // Volle WebDAV-Adresse samt Datenordner („…/remote.php/dav/files/<ID>/NAS/cleverTouch/App Daten“) – wie bei DammAPP Android
        if let r = s.range(of: marke) {
            let basis = s[r.upperBound...].split(separator: "/").map { kodiert(String($0).removingPercentEncoding ?? String($0)) }
            return URL(string: String(s[..<r.lowerBound]) + marke + (basis + pfad.split(separator: "/").map { kodiert(String($0)) }).joined(separator: "/"))
        }
        let teile = ([pfadName] + pfad.split(separator: "/").map(String.init)).map(kodiert)
        return URL(string: s + marke + teile.joined(separator: "/"))
    }

    func anfrage(_ u: URL, methode: String = "GET") -> URLRequest {
        var r = URLRequest(url: u, timeoutInterval: 30)
        r.httpMethod = methode
        r.setValue("Basic " + Data("\(benutzer):\(passwort)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        return r
    }

    static func pruefen(_ a: URLResponse, _ was: String) throws {
        let c = (a as? HTTPURLResponse)?.statusCode ?? 0
        if c == 401 { throw Fehler.text("Nextcloud: App-Passwort falsch.") }
        if c == 404 { throw Fehler.fehlt(was) }
        guard (200..<300).contains(c) else { throw Fehler.text("Nextcloud nicht erreichbar (HTTP \(c)).") }
    }

    /// Inhalt eines Ordners (ohne den Ordner selbst)
    public func liste(_ pfad: String) async throws -> [Datei] {
        guard let u = url(pfad) else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
        var r = anfrage(u, methode: "PROPFIND")
        r.setValue("1", forHTTPHeaderField: "Depth")
        r.httpBody = Data(#"<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:getetag/><d:getcontentlength/><d:resourcetype/><d:getlastmodified/></d:prop></d:propfind>"#.utf8)
        let (d, a) = try await URLSession.shared.data(for: r)
        try Self.pruefen(a, "Ordner „\(pfad)“")
        return Self.lesen(String(decoding: d, as: UTF8.self))
    }

    /// PROPFIND-Antwort → Dateien (der erste Eintrag ist der Ordner selbst; bei der Suche gibt es ihn nicht)
    static func lesen(_ xml: String, mitErstem: Bool = false) -> [Datei] {
        guard let re = try? NSRegularExpression(pattern: #"<(?:d|D):response>([\s\S]*?)</(?:d|D):response>"#) else { return [] }
        let ns = xml as NSString
        return re.matches(in: xml, range: NSRange(location: 0, length: ns.length)).dropFirst(mitErstem ? 0 : 1).compactMap { m in
            let r = ns.substring(with: m.range(at: 1))
            guard let href = HTML.erster(#"<(?:d|D):href>([\s\S]*?)</"#, r) else { return nil }
            let name = (href.removingPercentEncoding ?? href).split(separator: "/").last.map(String.init) ?? ""
            let etag = HTML.entities(HTML.erster(#"<(?:d|D):getetag>([\s\S]*?)</"#, r) ?? "").replacingOccurrences(of: "\"", with: "")
            let groesse = Int(HTML.erster(#"<(?:d|D):getcontentlength>(\d+)</"#, r) ?? "") ?? 0
            let geaendert = HTML.erster(#"<(?:d|D):getlastmodified>([\s\S]*?)</"#, r).flatMap { Self.httpDatum.date(from: $0) }
            return Datei(name: name, etag: etag, groesse: groesse, ordner: r.contains("collection"), pfad: Self.relativ(href), geaendert: geaendert)
        }
    }

    /// „Mon, 07 Dec 2026 09:46:06 GMT“
    static let httpDatum: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"; return f
    }()

    /// href → Pfad ab der eigenen Wurzel: „/remote.php/dav/files/clevertouch/A%20B/c.pdf“ → „A B/c.pdf“
    static func relativ(_ href: String) -> String? {
        let h = href.removingPercentEncoding ?? href
        guard let r = h.range(of: "/dav/files/") else { return nil }
        return h[r.upperBound...].split(separator: "/").dropFirst().joined(separator: "/")
    }

    /// Dateien und Ordner unterhalb von `pfad` (alle Ebenen), deren Name `text` enthält – WebDAV-SEARCH der Nextcloud
    public func suchen(_ text: String, in pfad: String = "", hoechstens: Int = 100) async throws -> [Datei] {
        guard let basis = url("")?.absoluteString, let r0 = basis.range(of: "/remote.php/dav/"), let u = URL(string: String(basis[..<r0.upperBound])) else {
            throw Fehler.text("Nextcloud-Adresse ungültig.")
        }
        var r = anfrage(u, methode: "SEARCH")
        r.setValue("text/xml", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(Self.suchAnfrage(text, benutzer: pfadName, pfad: pfad, hoechstens: hoechstens).utf8)
        let (d, a) = try await URLSession.shared.data(for: r)
        try Self.pruefen(a, "Suche")
        return Self.lesen(String(decoding: d, as: UTF8.self), mitErstem: true).filter { $0.pfad != pfad }
    }

    static func suchAnfrage(_ text: String, benutzer: String, pfad: String, hoechstens: Int) -> String {
        func xml(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        let scope = (["/files", benutzer] + pfad.split(separator: "/").map(String.init)).joined(separator: "/")
        return """
        <?xml version="1.0" encoding="UTF-8"?><d:searchrequest xmlns:d="DAV:"><d:basicsearch>\
        <d:select><d:prop><d:getetag/><d:getcontentlength/><d:resourcetype/><d:getlastmodified/></d:prop></d:select>\
        <d:from><d:scope><d:href>\(xml(scope))</d:href><d:depth>infinity</d:depth></d:scope></d:from>\
        <d:where><d:like><d:prop><d:displayname/></d:prop><d:literal>%\(xml(text.trimmingCharacters(in: .whitespaces)))%</d:literal></d:like></d:where>\
        <d:orderby/><d:limit><d:nresults>\(hoechstens)</d:nresults></d:limit></d:basicsearch></d:searchrequest>
        """
    }

    /// Große Dateien direkt auf die Platte laden (ersetzt `ziel`)
    public func herunterladen(_ pfad: String, nach ziel: URL) async throws {
        guard let u = url(pfad) else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
        let (tmp, a) = try await URLSession.shared.download(for: anfrage(u))
        try Self.pruefen(a, "„\(pfad)“")
        let fm = FileManager.default
        try fm.createDirectory(at: ziel.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: ziel)
        try fm.moveItem(at: tmp, to: ziel)
    }

    /// Vorschaubild (für Bilder, PDFs, Videos – die Nextcloud rechnet es)
    public func vorschau(_ pfad: String, groesse: Int = 128) async throws -> Data {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.hasPrefix("http") { s = "https://" + s }
        var k = URLComponents(string: s + "/index.php/core/preview.png")
        k?.queryItems = [.init(name: "file", value: "/" + pfad), .init(name: "x", value: "\(groesse)"), .init(name: "y", value: "\(groesse)"), .init(name: "a", value: "1")]
        guard let u = k?.url else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
        let (d, a) = try await URLSession.shared.data(for: anfrage(u))
        try Self.pruefen(a, "Vorschau")
        return d
    }

    private func rufe(_ p: String, _ methode: String, kopf: [String: String] = [:]) async throws -> Int {
        guard let u = url(p) else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
        var r = anfrage(u, methode: methode)
        for (k, v) in kopf { r.setValue(v, forHTTPHeaderField: k) }
        return ((try await URLSession.shared.data(for: r)).1 as? HTTPURLResponse)?.statusCode ?? 0
    }

    /// Ordner anlegen, fehlende Ebenen darüber gleich mit
    public func ordnerAnlegen(_ pfad: String) async throws {
        let teile = pfad.split(separator: "/").map(String.init)
        for i in teile.indices {
            let c = try await rufe(teile[...i].joined(separator: "/") + "/", "MKCOL")
            if i == teile.count - 1, ![201, 405].contains(c) { throw Fehler.text(c == 401 ? "Nextcloud: App-Passwort falsch." : "Ordner anlegen: HTTP \(c)") }
        }
    }

    /// Datei oder Ordner (mit Inhalt) löschen
    public func loeschen(_ pfad: String) async throws {
        let c = try await rufe(pfad, "DELETE")
        guard [200, 204, 404].contains(c) else { throw Fehler.text(c == 401 ? "Nextcloud: App-Passwort falsch." : "Löschen: HTTP \(c)") }
    }

    /// Umbenennen/Verschieben; ein vorhandenes Ziel wird nicht überschrieben
    public func verschieben(_ von: String, nach: String) async throws {
        guard let ziel = url(nach)?.absoluteString else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
        let c = try await rufe(von, "MOVE", kopf: ["Destination": ziel, "Overwrite": "F"])
        if c == 412 { throw Fehler.text("„\((nach as NSString).lastPathComponent)“ gibt es dort schon.") }
        guard [201, 204].contains(c) else { throw Fehler.text(c == 401 ? "Nextcloud: App-Passwort falsch." : "Umbenennen: HTTP \(c)") }
    }

    /// Datei laden
    public func laden(_ pfad: String) async throws -> Data {
        guard let u = url(pfad) else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
        let (d, a) = try await URLSession.shared.data(for: anfrage(u))
        try Self.pruefen(a, "„\(pfad)“")
        return d
    }

    /// Datei ablegen: erst in die eigene Wurzel, dann an ihren Platz verschieben
    /// (eingebundene Schuldock-Ordner lehnen die Zwischendateien eines direkten PUT ab – wie im DammTable-Exporter)
    public func ablegen(_ pfad: String, _ daten: Data, typ: String = "application/json") async throws {
        func rufe(_ p: String, _ methode: String, kopf: [String: String] = [:], koerper: Data? = nil) async throws -> Int {
            guard let u = url(p) else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
            var r = anfrage(u, methode: methode)
            for (k, v) in kopf { r.setValue(v, forHTTPHeaderField: k) }
            r.httpBody = koerper
            return ((try await URLSession.shared.data(for: r)).1 as? HTTPURLResponse)?.statusCode ?? 0
        }
        let teile = pfad.split(separator: "/").map(String.init)
        if teile.count > 1 {
            let m = try await rufe(teile.dropLast().joined(separator: "/") + "/", "MKCOL")
            guard [201, 405].contains(m) else { throw Fehler.text(m == 401 ? "Nextcloud: App-Passwort falsch." : "Nextcloud-Ordner: HTTP \(m)") }
        }
        let tmp = "ablage-\(Int(Date().timeIntervalSince1970))-\(teile.last ?? "datei")"
        let p = try await rufe(tmp, "PUT", kopf: ["Content-Type": typ], koerper: daten)
        guard [200, 201, 204].contains(p) else { throw Fehler.text(p == 401 ? "Nextcloud: App-Passwort falsch." : "Hochladen: HTTP \(p)") }
        guard let ziel = url(pfad)?.absoluteString else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
        let v = try await rufe(tmp, "MOVE", kopf: ["Destination": ziel, "Overwrite": "T"])
        guard [201, 204].contains(v) else { _ = try? await rufe(tmp, "DELETE"); throw Fehler.text("Verschieben: HTTP \(v)") }
    }

    /// Ordner der Fußballplatz-Pläne
    public static let planOrdner = "DammAPP"

    /// Lesbarer Name: „Fußballplatz_Haus1_Pausenbelegung.pdf“ → „Haus 1“, „…_TH_…“ → „Turnhalle“
    public static func planName(_ datei: String) -> String {
        var n = (datei as NSString).deletingPathExtension
        for weg in ["Fußballplatz", "Fussballplatz", "Pausenbelegung"] { n = n.replacingOccurrences(of: weg, with: "", options: .caseInsensitive) }
        n = n.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        n = n.replacingOccurrences(of: #"(?i)^haus\s*(\d)"#, with: "Haus $1", options: .regularExpression)
        if n.uppercased() == "TH" { n = "Turnhalle" }
        return n.isEmpty ? datei : n
    }
}

// MARK: Anmeldung wie die Nextcloud-App (Login Flow v2): im Browser mit IServ anmelden, die App bekommt ein eigenes App-Passwort

extension Nextcloud {
    public struct Anmeldung: Codable, Equatable, Sendable {
        public var server: String
        public var benutzer: String
        public var kennung: String
        public var passwort: String
        public init(server: String, benutzer: String, kennung: String, passwort: String) {
            self.server = server; self.benutzer = benutzer; self.kennung = kennung; self.passwort = passwort
        }
        public var zugang: Nextcloud { Nextcloud(server: server, benutzer: benutzer, passwort: passwort, kennung: kennung) }
    }

    /// Die Schul-Nextcloud liegt bei Schuldock neben IServ: „s5586.schuldock.de“ → „https://cloudfiles.s5586.schuldock.de“
    public static func cloudServer(_ eingetragen: String, iserv: String) -> String {
        func host(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? "" : (URL(string: t.hasPrefix("http") ? t : "https://" + t)?.host ?? "").lowercased()
        }
        if eingetragen.contains("/remote.php/") { return eingetragen.trimmingCharacters(in: .whitespacesAndNewlines) }   // volle WebDAV-Adresse bleibt
        let h = host(eingetragen), i = host(iserv)
        if h.hasPrefix("cloudfiles.") { return "https://" + h }
        if h.hasSuffix("schuldock.de") { return "https://cloudfiles." + h }
        if h.isEmpty && i.hasSuffix("schuldock.de") { return "https://cloudfiles." + i }
        return eingetragen.trimmingCharacters(in: .whitespacesAndNewlines)   // eine andere, eigene Nextcloud bleibt
    }

    public struct Anmeldestart: Sendable { public var seite: URL; public var token: String; public var abfrage: URL }

    /// Schritt 1: Anmeldeseite holen (im Browser öffnen). [name] steht in der Nextcloud bei „Geräte & Sitzungen“.
    public static func anmeldungStarten(server: String, name: String) async throws -> Anmeldestart {
        var s = server; while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s + "/index.php/login/v2") else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
        var r = URLRequest(url: u, timeoutInterval: 20); r.httpMethod = "POST"; r.setValue(name, forHTTPHeaderField: "User-Agent")
        let (d, a) = try await URLSession.shared.data(for: r)
        try pruefen(a, "Anmeldung")
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let poll = j["poll"] as? [String: Any],
              let seite = (j["login"] as? String).flatMap(URL.init(string:)), let token = poll["token"] as? String,
              let abfrage = (poll["endpoint"] as? String).flatMap(URL.init(string:)) else { throw Fehler.text("Nextcloud: Anmeldung nicht möglich.") }
        return Anmeldestart(seite: seite, token: token, abfrage: abfrage)
    }

    /// Schritt 2: warten, bis im Browser angemeldet ist (höchstens 10 Minuten; abbrechen über die Task)
    public static func anmeldungAbwarten(_ st: Anmeldestart) async throws -> Anmeldung {
        for _ in 0..<300 {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            var r = URLRequest(url: st.abfrage, timeoutInterval: 20); r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(("token=" + (st.token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? st.token)).utf8)
            guard let (d, a) = try? await URLSession.shared.data(for: r), (a as? HTTPURLResponse)?.statusCode == 200 else { continue }
            guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: String], let server = j["server"],
                  let login = j["loginName"], let pw = j["appPassword"] else { throw Fehler.text("Nextcloud: Antwort unverständlich.") }
            let kennung = (try? await Nextcloud(server: server, benutzer: login, passwort: pw).eigeneKennung()) ?? login
            return Anmeldung(server: server, benutzer: login, kennung: kennung, passwort: pw)
        }
        throw Fehler.text("Anmeldung abgelaufen – bitte noch einmal.")
    }

    /// Eigene Nextcloud-Kennung (OCS cloud/user → id)
    public func eigeneKennung() async throws -> String {
        var s = server; while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s + "/ocs/v2.php/cloud/user?format=json") else { throw Fehler.text("Nextcloud-Adresse ungültig.") }
        var r = anfrage(u); r.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
        let (d, a) = try await URLSession.shared.data(for: r)
        try Self.pruefen(a, "Benutzer")
        return try Self.kennungLesen(d)
    }

    static func kennungLesen(_ d: Data) throws -> String {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let o = j["ocs"] as? [String: Any],
              let data = o["data"] as? [String: Any], let id = data["id"] as? String, !id.isEmpty else { throw Fehler.text("Nextcloud: Benutzer unbekannt.") }
        return id
    }

    /// Abmelden: App-Passwort auf dem Server löschen (Fehler egal)
    public func abmelden() async {
        var s = server; while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s + "/ocs/v2.php/core/apppassword") else { return }
        var r = anfrage(u, methode: "DELETE"); r.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
        _ = try? await URLSession.shared.data(for: r)
    }
}
