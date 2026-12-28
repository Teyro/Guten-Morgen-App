import SwiftUI
import QuickLook
import PhotosUI
import UniformTypeIdentifiers
import MorgenKern

/// Chat (Matrix/Element der Schule) – angemeldet mit den IServ-Zugangsdaten, aktuell gehalten per Long-Poll, solange der Chat offen ist.
@MainActor @Observable final class ChatModell {
    static let shared = ChatModell()
    var raeume: [Matrix.Raum] = []
    var fehler = ""
    var laedt = false
    /// Person → Direktchats („m.direct“, wie Element)
    var direkt: [String: [String]] = [:]
    /// Profile, die der Raum nicht mitliefert (Profilbilder einzelner Personen)
    var profile: [String: Matrix.Person] = [:]
    /// Von Hand gesetzte Profilbilder (nur auf diesem Gerät): Person → Stand (Zeitstempel, damit der Bildspeicher das neue Bild nimmt)
    var eigeneBilder: [String: Int] = (UserDefaults.standard.dictionary(forKey: "chatEigeneBilder") as? [String: Int]) ?? [:]
    /// mxc → warum das Bild nicht kam (für die Diagnose)
    var bildFehler: [String: String] = [:]
    private var matrix: Matrix?
    private var weiter = ""
    private var schleife: Task<Void, Never>?
    @ObservationIgnored private let bilder = NSCache<NSString, UIImage>()
    @ObservationIgnored private var gefragt = Set<String>()
    @ObservationIgnored private var getipptAm = Date.distantPast
    @ObservationIgnored private var gesichertAm = Date.distantPast

    nonisolated private static var ordner: URL {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("chat", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    nonisolated private static var speicherDatei: URL { ordner.appendingPathComponent("raeume.json") }

    /// Letzten Stand sofort zeigen (bevor der Server antwortet); danach holt /sync nur das Neue
    private func ausSpeicher(ich: String) {
        guard raeume.isEmpty, let s = ChatSpeicher.lesen(Self.speicherDatei, ich: ich) else { return }
        raeume = Matrix.sortiert(s.raeume); weiter = s.weiter; direkt = s.direkt
        profile.merge(s.profile) { a, _ in a }
        gefragt.formUnion(s.profile.keys)
    }

    /// Höchstens alle 10 Sekunden (oder [sofort]) auf die Platte
    func sichern(sofort: Bool = false) {
        guard let m = matrix, !weiter.isEmpty, sofort || Date().timeIntervalSince(gesichertAm) > 10 else { return }
        gesichertAm = Date()
        let s = ChatSpeicher(ich: m.ich, weiter: weiter, direkt: direkt, raeume: raeume, profile: profile)
        let ziel = Self.speicherDatei
        Task.detached(priority: .utility) { s.schreiben(ziel) }
    }

    var ich: String { matrix?.ich ?? "" }
    var ungelesen: Int { raeume.reduce(0) { $0 + $1.ungelesen } }
    var angemeldet: Bool { matrix != nil }

    /// Anmelden (Token bleibt im Schlüsselbund) und Abrufe starten
    func start(_ kern: Kern) {
        guard schleife == nil, !kern.vorschau else { return }
        schleife = Task {
            while !Task.isCancelled {
                do {
                    guard let m = try await anmelden(kern) else { break }
                    ausSpeicher(ich: m.ich)
                    laedt = raeume.isEmpty
                    let j = try await m.sync(seit: weiter, warten: weiter.isEmpty ? 0 : 25_000)
                    if let d = Matrix.direkt(j) { direkt = d }
                    (raeume, weiter) = Matrix.einarbeiten(j, in: raeume, ich: m.ich, direkt: direkt)
                    fehler = ""; laedt = false
                    // schon im offenen Chat gesehen – nicht später noch einmal als Mitteilung (im Hintergrund meldet der Melder)
                    if UIApplication.shared.applicationState == .active { MorgenAblage.defaults.set(weiter, forKey: "chatWeiter") }
                    profileNachladen()
                    sichern()
                } catch Matrix.Fehler.anmeldung where matrix != nil {
                    // Token abgelaufen → neu anmelden; das alte Merkzeichen gilt dann nicht mehr
                    matrix = nil; weiter = ""; Schluesselbund.speichern("", "matrix"); try? FileManager.default.removeItem(at: Self.speicherDatei)
                } catch Matrix.Fehler.anmeldung {
                    fehler = Matrix.Fehler.anmeldung.localizedDescription; break // falsche Daten nicht wiederholen (Kontosperre)
                } catch is CancellationError { break
                } catch {
                    if (error as? URLError)?.code == .cancelled { break }
                    fehler = error.localizedDescription; laedt = false
                    try? await Task.sleep(for: .seconds(10))
                }
            }
            laedt = false; schleife = nil
        }
    }

    /// Gemerktes Token oder neu anmelden; nil = IServ fehlt (Fehler steht dann in [fehler])
    func anmelden(_ kern: Kern) async throws -> Matrix? {
        if matrix == nil, let s = Schluesselbund.lesen("matrix"), let tab = s.firstIndex(of: "\t") {
            matrix = Matrix(token: String(s[s.index(after: tab)...]), ich: String(s[..<tab]))
        }
        if let matrix { return matrix }
        let b = kern.einstellungen.iservBenutzer, p = kern.iservPasswort
        guard !b.isEmpty, !p.isEmpty else { fehler = "Bitte zuerst IServ in den Einstellungen einrichten – der Chat nutzt dieselbe Anmeldung."; return nil }
        laedt = true
        let m = try await Matrix.anmelden(benutzer: b, passwort: p)
        matrix = m; Schluesselbund.speichern(m.ich + "\t" + m.token, "matrix")
        kern.speichern(); await kern.widgetUebergeben() // Widget braucht das Token für Mitteilungen
        return m
    }

    /// Nur für die Bildschirmfotos der CI (GM_ANSICHT=chat): Beispiel-Chats, drei davon angepinnt
    func vorschauFuellen() {
        raeume = ["Flurfunk", "Haus 2", "Mia Muster", "Elternrat", "Sonja Hoffmann", "Jahrgang 3", "Ganztag"].enumerated().map { i, t in
            var r = Matrix.Raum(id: "!v\(i)"); r.titel = t; r.angepinnt = i < 3; r.ungelesen = i == 1 || i == 4 ? 2 : 0; return r
        }
    }

    func stop() { sichern(sofort: true); schleife?.cancel(); schleife = nil }

    var matrixJetzt: Matrix? { matrix }

    /// Profilbild/Name für Personen holen, die der Raum ohne Bild liefert (Direktchats, Absender in Gruppen)
    private func profileNachladen() {
        guard let m = matrix else { return }
        var ids = Set<String>()
        for r in raeume {
            if !r.gegenueber.isEmpty { ids.insert(r.gegenueber) }
            if !r.einlader.isEmpty { ids.insert(r.einlader) }
            for n in r.nachrichten.suffix(40) where n.absender != m.ich { ids.insert(n.absender) }
        }
        let fehlen = ids.filter { id in !gefragt.contains(id) && !raeume.contains { ($0.bilder[id] ?? "").isEmpty == false } }
        guard !fehlen.isEmpty else { return }
        gefragt.formUnion(fehlen)
        Task {
            for id in fehlen.prefix(60) { if let p = await m.profil(id) { profile[id] = p } }
        }
    }

    nonisolated private static func eigeneDatei(_ id: String) -> URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("chat-bilder", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u.appendingPathComponent(id.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined() + ".jpg")
    }
    /// Pseudo-Adresse für ein von Hand gesetztes Bild – läuft durch dieselben Ansichten wie mxc-Bilder
    func eigenesBild(_ id: String) -> String? { eigeneBilder[id].map { "eigen://\($0)/\(id)" } }
    /// Foto (verkleinert auf 512 px) als Profilbild dieser Person merken
    func setzeEigenesBild(_ id: String, daten: Data) -> Bool {
        guard let b = UIImage(data: daten) else { fehler = "Das Foto ließ sich nicht lesen."; return false }
        let seite: CGFloat = 512, f = min(1, seite / max(b.size.width, b.size.height))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1 // 512 Pixel, nicht 512 Punkte × Bildschirmfaktor
        let klein = UIGraphicsImageRenderer(size: CGSize(width: b.size.width * f, height: b.size.height * f), format: format).image { _ in b.draw(in: CGRect(x: 0, y: 0, width: b.size.width * f, height: b.size.height * f)) }
        guard let jpg = klein.jpegData(compressionQuality: 0.85), (try? jpg.write(to: Self.eigeneDatei(id), options: .atomic)) != nil else { fehler = "Das Bild ließ sich nicht speichern."; return false }
        eigeneBilder[id] = Int(Date().timeIntervalSince1970 * 1000)
        UserDefaults.standard.set(eigeneBilder, forKey: "chatEigeneBilder")
        return true
    }
    func entferneEigenesBild(_ id: String) {
        try? FileManager.default.removeItem(at: Self.eigeneDatei(id))
        eigeneBilder[id] = nil
        UserDefaults.standard.set(eigeneBilder, forKey: "chatEigeneBilder")
    }

    func bild(von id: String, in r: Matrix.Raum) -> String {
        if let e = eigenesBild(id) { return e }
        if let b = r.bilder[id], !b.isEmpty { return b }
        return profile[id]?.bild ?? ""
    }
    func name(von id: String, in r: Matrix.Raum) -> String { r.namen[id] ?? profile[id]?.name ?? Matrix.lokal(id) }
    func listenName(_ r: Matrix.Raum) -> String {
        r.titel.isEmpty && !r.gegenueber.isEmpty ? name(von: r.gegenueber, in: r) : r.name
    }
    func listenBild(_ r: Matrix.Raum) -> String {
        if !r.gegenueber.isEmpty, let e = eigenesBild(r.gegenueber) { return e }
        if !r.avatar.isEmpty { return r.avatar }
        let p = r.gegenueber.isEmpty ? r.einlader : r.gegenueber
        return p.isEmpty ? "" : bild(von: p, in: r)
    }

    /// Profil-/Vorschaubild (angemeldet geladen, im Speicher gemerkt)
    func bild(_ mxc: String, groesse: Int) async -> UIImage? {
        let k = "\(mxc)|\(groesse)" as NSString
        if let b = bilder.object(forKey: k) { return b }
        if mxc.hasPrefix("eigen://") {
            let id = String(mxc.dropFirst(8).drop { $0 != "/" }.dropFirst())
            let b = UIImage(contentsOfFile: Self.eigeneDatei(id).path)
            if let b { bilder.setObject(b, forKey: k) }
            return b
        }
        // Vorschaubilder (Profilbilder, Fotos im Verlauf) auch auf der Platte – mxc-Inhalte ändern sich nie
        let datei = Self.ordner.appendingPathComponent("b-" + (mxc.split(separator: "/").last.map(String.init) ?? "x") + "-\(groesse).bin")
        if groesse > 0, let d = try? Data(contentsOf: datei), let b = UIImage(data: d) { bilder.setObject(b, forKey: k); return b }
        guard let m = matrix else { return nil }
        let d: Data
        do { d = try await m.medien(mxc, groesse: groesse) } catch { bildFehler[mxc] = error.localizedDescription; return nil }
        guard let b = UIImage(data: d) else { bildFehler[mxc] = "kein lesbares Bild (\(d.count) Bytes)"; return nil }
        bildFehler[mxc] = nil
        bilder.setObject(b, forKey: k)
        if groesse > 0 { try? d.write(to: datei) }
        return b
    }

    /// Anhang ganz laden und als Datei ablegen (für die Vorschau / Teilen)
    func datei(_ a: Matrix.Anhang) async -> URL? {
        guard let m = matrix else { return nil }
        do {
            let d = try await m.medien(a.mxc)
            let name = a.name.replacingOccurrences(of: "/", with: "-")
            let u = FileManager.default.temporaryDirectory.appendingPathComponent(name.isEmpty ? "Anhang" : name)
            try d.write(to: u)
            return u
        } catch { fehler = error.localizedDescription; return nil }
    }

    private func versuch(_ f: @escaping (Matrix) async throws -> Void) async {
        guard let m = matrix else { return }
        do { try await f(m) } catch { fehler = error.localizedDescription }
    }

    func senden(_ text: String, an raum: String, antwortAuf: String = "") async {
        await versuch { try await $0.senden(raum: raum, text: text, antwortAuf: antwortAuf) }
    }
    func bearbeiten(_ n: Matrix.Nachricht, text: String, in raum: String) async {
        await versuch { try await $0.bearbeiten(raum: raum, event: n.id, text: text) }
    }
    func loeschen(_ n: Matrix.Nachricht, in raum: String) async {
        await versuch { try await $0.loeschen(raum: raum, event: n.id) }
    }
    /// Reaktion an/aus (eigene gleiche Reaktion wird zurückgenommen)
    func reagieren(_ emoji: String, auf n: Matrix.Nachricht, in raum: String) async {
        if let alt = n.reaktionen.first(where: { $0.absender == ich && $0.emoji == emoji }) {
            await versuch { try await $0.loeschen(raum: raum, event: alt.id) }
        } else {
            await versuch { try await $0.reagieren(raum: raum, event: n.id, emoji: emoji) }
        }
    }
    /// „tippt …“ höchstens alle 4 Sekunden senden
    func tippt(in raum: String, _ an: Bool) {
        guard let m = matrix, !an || Date().timeIntervalSince(getipptAm) > 4 else { return }
        getipptAm = an ? Date() : .distantPast
        Task { await m.tippt(raum: raum, an) }
    }
    func anhangSenden(_ d: Data, name: String, typ: String, breite: Int = 0, hoehe: Int = 0, an raum: String) async {
        await versuch { try await $0.anhangSenden(raum: raum, daten: d, name: name, typ: typ, breite: breite, hoehe: hoehe) }
    }

    /// Ältere Nachrichten vorne anhängen
    func aelterLaden(_ raumID: String) async {
        guard let m = matrix, let r = raeume.first(where: { $0.id == raumID }), !r.vorher.isEmpty else { return }
        do {
            let j = try await m.aelter(raum: raumID, von: r.vorher)
            guard let i = raeume.firstIndex(where: { $0.id == raumID }) else { return }
            Matrix.aelterEinarbeiten(j, in: &raeume[i])
        } catch { fehler = error.localizedDescription }
    }

    func annehmen(_ r: Matrix.Raum) async { await versuch { try await $0.beitreten(raum: r.id) } }
    func ablehnen(_ r: Matrix.Raum) async {
        await versuch { try await $0.verlassen(raum: r.id) }
        raeume.removeAll { $0.id == r.id }
    }

    /// Alle aus den eigenen Chats (Flurfunk, Gruppen …) – einmal je Sitzung geholt
    @ObservationIgnored private var bekannte: [Matrix.Person]?

    /// Personen suchen: unter den Mitgliedern der eigenen Chats (klappt immer) und im Verzeichnis des Chat-Servers
    func personen(_ text: String) async -> [Matrix.Person] {
        guard let m = matrix else { return [] }
        if bekannte == nil {
            // alle Chats gleichzeitig – nacheinander dauerte das bei vielen Chats mehrere Sekunden
            let ids = raeume.filter { !$0.einladung }.map(\.id)
            let alle = await withTaskGroup(of: [Matrix.Person].self) { g in
                for id in ids { g.addTask { (try? await m.mitglieder(id)) ?? [] } }
                return await g.reduce(into: [Matrix.Person]()) { $0 += $1 }
            }
            var gesehen = Set<String>()
            if !alle.isEmpty { bekannte = alle.filter { gesehen.insert($0.id).inserted } }
        }
        let lokal = (bekannte ?? []).filter { Matrix.passt($0, text) }
        var server: [Matrix.Person] = []
        do {
            server = try await m.personen(text)
            // Wie Element: findet der Server den ganzen Namen nicht, die Namensteile einzeln suchen und wieder filtern
            let woerter = text.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count >= 3 }
            if server.isEmpty && woerter.count > 1 {
                for w in woerter { server += ((try? await m.personen(w)) ?? []).filter { Matrix.passt($0, text) } }
            }
            fehler = ""
        } catch { if lokal.isEmpty { fehler = error.localizedDescription } }
        // Kennung direkt (Nummer oder @name:server): das Profil holen – findet auch, wen das Verzeichnis verschweigt
        if let id = Matrix.kennung(text, ich: m.ich), !server.contains(where: { $0.id == id }), let p = await m.profil(id) { server.insert(p, at: 0) }
        for p in lokal where !p.bild.isEmpty && profile[p.id] == nil { profile[p.id] = p }
        var gesehen = Set<String>()
        return (lokal + server).filter { $0.id != m.ich && gesehen.insert($0.id).inserted }.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// Direktchat mit [p] öffnen: vorhandenen nehmen, sonst neu anlegen; liefert die Raum-ID
    func chat(mit p: Matrix.Person) async -> String? {
        if let id = (direkt[p.id] ?? []).first(where: { id in raeume.contains { $0.id == id && !$0.einladung } })
            ?? raeume.first(where: { $0.gegenueber == p.id && !$0.einladung })?.id { return id }
        guard let m = matrix else { return nil }
        do {
            let id = try await m.direktChat(mit: p.id, direkt: direkt)
            direkt[p.id, default: []].append(id)
            profile[p.id] = p
            if !raeume.contains(where: { $0.id == id }) {
                var r = Matrix.Raum(id: id); r.partner = p.id; r.namen[p.id] = p.name; r.bilder[p.id] = p.bild
                raeume.insert(r, at: 0)
            }
            return id
        } catch { fehler = error.localizedDescription; return nil }
    }

    func anpinnen(_ r: Matrix.Raum) {
        guard let m = matrix, let i = raeume.firstIndex(where: { $0.id == r.id }) else { return }
        let an = !r.angepinnt
        raeume[i].angepinnt = an; raeume = Matrix.sortiert(raeume)
        Task {
            do { try await m.anpinnen(raum: r.id, an) } catch {
                fehler = error.localizedDescription
                if let j = raeume.firstIndex(where: { $0.id == r.id }) { raeume[j].angepinnt = !an; raeume = Matrix.sortiert(raeume) }
            }
        }
    }

    func gelesen(_ r: Matrix.Raum) {
        guard let m = matrix, let letzte = r.nachrichten.last, r.ungelesen > 0, !r.einladung else { return }
        if let i = raeume.firstIndex(where: { $0.id == r.id }) { raeume[i].ungelesen = 0 }
        Task { await m.gelesen(raum: r.id, event: letzte.id) }
    }
}

/// Liste der Chats wie in Nachrichten: rundes Bild, Name, letzte Nachricht, Zeit, blauer Punkt bei Ungelesenem
struct ChatListe: View {
    let kern: Kern
    @State private var chat = ChatModell.shared
    @State private var suche = ""
    @State private var neu = false
    @State private var offen: String?

    var body: some View {
        List {
            if !chat.fehler.isEmpty { Label(chat.fehler, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            let einladungen = chat.raeume.filter(\.einladung)
            if !einladungen.isEmpty {
                Section("Einladungen") {
                    ForEach(einladungen) { r in
                        HStack(spacing: 12) {
                            ChatBild(name: chat.listenName(r), mxc: chat.listenBild(r), gross: true)
                            VStack(alignment: .leading) {
                                Text(chat.listenName(r)).font(.headline).lineLimit(1)
                                Text(r.nachrichten.last?.text ?? "Einladung").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Button { Task { await chat.ablehnen(r) } } label: { Image(systemName: "xmark") }.buttonStyle(.bordered).tint(.red)
                            Button { Task { await chat.annehmen(r) } } label: { Image(systemName: "checkmark") }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            // wie in Nachrichten: angepinnte Chats als große Kreise oben, drei je Reihe (beim Suchen alle in der Liste)
            let angepinnt = suche.isEmpty ? chat.raeume.filter { $0.angepinnt && !$0.einladung } : []
            if !angepinnt.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 18) {
                    ForEach(angepinnt) { r in kreis(r) }
                }
                .padding(.vertical, 8)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 8, trailing: 12))
            }
            ForEach(Matrix.suchen(chat.raeume.filter { !$0.einladung && (!suche.isEmpty || !$0.angepinnt) }, suche)) { r in
                NavigationLink { ChatRaum(raumID: r.id, farben: kern.einstellungen.chatFarben ? kern.farbenPersonen : nil) } label: { zeile(r) }
                    .swipeActions(edge: .leading) {
                        Button { chat.anpinnen(r) } label: { Label(r.angepinnt ? "Loslösen" : "Anpinnen", systemImage: r.angepinnt ? "pin.slash.fill" : "pin.fill") }.tint(.orange)
                    }
                    .contextMenu {
                        Button { chat.anpinnen(r) } label: { Label(r.angepinnt ? "Loslösen" : "Anpinnen", systemImage: r.angepinnt ? "pin.slash" : "pin") }
                    }
            }
        }
        .listStyle(.plain)
        .searchable(text: $suche, prompt: "Suchen")
        .animation(.snappy, value: chat.raeume.map(\.id))
        .overlay { if chat.laedt && chat.raeume.isEmpty { ProgressView("Chats laden …") } else if chat.raeume.isEmpty && chat.fehler.isEmpty { ContentUnavailableView("Keine Chats", systemImage: "bubble.left.and.bubble.right") } }
        .navigationTitle("Chat")
        .navigationDestination(item: $offen) { id in ChatRaum(raumID: id, farben: kern.einstellungen.chatFarben ? kern.farbenPersonen : nil) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { neu = true } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("Neuer Chat").disabled(!chat.angemeldet)
            }
        }
        // Neuer Chat: schwebender Stift unten rechts (wie WhatsApp), in Liquid Glass
        .overlay(alignment: .bottomTrailing) {
            if chat.angemeldet {
                Button { neu = true } label: {
                    Image(systemName: "square.and.pencil").font(.title2.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 58, height: 58).glasKnopf(.green, 29)
                }
                .buttonStyle(.plain)
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .padding(.trailing, 20).padding(.bottom, 24)
                .accessibilityLabel("Neuer Chat")
            }
        }
        .sheet(isPresented: $neu) { NeuerChat { id in neu = false; offen = id } }
        .onAppear { chat.start(kern); Melder.chatGelesen() }
        .onDisappear { chat.sichern(sofort: true) }
    }

    /// Angepinnter Chat: großes rundes Bild, darunter der Name; Ungelesenes als blauer Punkt, „tippt …“ als Blase
    private func kreis(_ r: Matrix.Raum) -> some View {
        Button { offen = r.id } label: {
            VStack(spacing: 6) {
                ChatBild(name: chat.listenName(r), mxc: chat.listenBild(r), groesse: 92)
                    .overlay(alignment: .topLeading) {
                        if r.ungelesen > 0 { Circle().fill(.blue).frame(width: 16, height: 16).overlay(Circle().stroke(Color(.systemBackground), lineWidth: 3)).offset(x: 4, y: 4) }
                    }
                    .overlay(alignment: .topTrailing) {
                        if !r.tippen.isEmpty { Text("…").font(.caption.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 2).background(Color(.secondarySystemBackground), in: Capsule()).offset(x: 4, y: -2) }
                    }
                Text(chat.listenName(r)).font(.caption).foregroundStyle(r.ungelesen > 0 ? Color.primary : .secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button { chat.anpinnen(r) } label: { Label("Loslösen", systemImage: "pin.slash") } }
        .accessibilityLabel(chat.listenName(r) + (r.ungelesen > 0 ? ", ungelesen" : "") + ", angepinnt")
    }

    private func zeile(_ r: Matrix.Raum) -> some View {
        HStack(spacing: 12) {
            Circle().fill(r.ungelesen > 0 ? Color.blue : .clear).frame(width: 9, height: 9)
            ChatBild(name: chat.listenName(r), mxc: chat.listenBild(r), gross: true)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(chat.listenName(r)).font(.headline).lineLimit(1)
                    Spacer()
                    if let l = r.nachrichten.last { Text(ChatRaum.zeitKurz(l.zeit)).font(.subheadline).foregroundStyle(.secondary) }
                }
                Group {
                    if !r.tippen.isEmpty { Text("tippt …").italic() }
                    else { Text(r.nachrichten.last.map { (r.gruppe ? chat.name(von: $0.absender, in: r).split(separator: " ").first.map { "\($0): " } ?? "" : "") + $0.text } ?? "") }
                }
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Neuer Chat: Kollegium oder Eltern im Verzeichnis des Chat-Servers suchen – wie in IServ „Direktnachricht“ bzw. „Eltern von …“
struct NeuerChat: View {
    let geoeffnet: (String) -> Void
    @State private var chat = ChatModell.shared
    @State private var eltern = false
    @State private var suche = ""
    @State private var treffer: [Matrix.Person] = []
    @State private var sucht = false
    @State private var oeffnet: String?
    @Environment(\.dismiss) private var schliessen

    var body: some View {
        NavigationStack {
            List {
                Picker("Wen", selection: $eltern) {
                    Text("Kollegium").tag(false)
                    Text("Eltern").tag(true)
                }
                .pickerStyle(.segmented).listRowBackground(Color.clear)
                if sucht { HStack { Spacer(); ProgressView(); Spacer() } }
                ForEach(treffer) { p in
                    Button {
                        oeffnet = p.id
                        Task { if let id = await chat.chat(mit: p) { geoeffnet(id) }; oeffnet = nil }
                    } label: {
                        HStack(spacing: 12) {
                            ChatBild(name: p.name, mxc: p.bild, gross: true)
                            VStack(alignment: .leading) {
                                Text(p.name).font(.headline).foregroundStyle(Color.primary)
                                if let k = Matrix.lesbareKennung(p.id) { Text(k).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if oeffnet == p.id { ProgressView() } else { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(oeffnet != nil)
                }
                if !sucht && treffer.isEmpty && suche.count >= 2 {
                    Text(eltern ? "Niemand gefunden. Tipp den Namen des Kindes ein – so wie in IServ bei „Eltern von …“." : "Niemand gefunden.")
                        .foregroundStyle(.secondary)
                }
                if !chat.fehler.isEmpty { Label(chat.fehler, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            .searchable(text: $suche, placement: .navigationBarDrawer(displayMode: .always), prompt: eltern ? "Name des Kindes" : "Name oder Kürzel")
            .navigationTitle("Neuer Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { schliessen() } } }
            .task(id: "\(eltern)|\(suche)") { await suchen() }
        }
    }

    /// Eltern-Konten heißen in IServ „Eltern von <Kind>“ → in beiden Schreibweisen suchen und Eltern bzw. Kollegium trennen
    private func suchen() async {
        let t = suche.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { treffer = []; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        sucht = true; defer { sucht = false }
        var alle = await chat.personen(t)
        if eltern { alle += await chat.personen("Eltern von " + t) }
        var gesehen = Set<String>()
        alle = alle.filter { gesehen.insert($0.id).inserted }
        guard !Task.isCancelled else { return }
        let istEltern: (Matrix.Person) -> Bool = { $0.name.localizedCaseInsensitiveContains("eltern") || $0.id.localizedCaseInsensitiveContains("eltern") }
        let passend = alle.filter { eltern ? istEltern($0) : !istEltern($0) }
        // shortcut: unbekannt, wie IServ Eltern-Konten benennt – findet die Trennung nichts, alle zeigen
        treffer = passend.isEmpty ? alle : passend
    }
}

/// Profilbild; ohne Foto ein Kreis mit Initialen (grau oder in der Farbe der Person)
struct ChatBild: View {
    let name: String
    var mxc = ""
    var farbe: Color?
    var gross = false
    /// feste Größe in Punkten (z. B. 92 für angepinnte Chats); sonst 48 bzw. 28
    var groesse: CGFloat?
    var body: some View {
        let i = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        let g: CGFloat = groesse ?? (gross ? 48 : 28)
        Text(i.isEmpty ? "?" : i).font(groesse != nil ? .system(size: g * 0.36, weight: .semibold) : gross ? .headline : .caption2.weight(.semibold)).foregroundStyle(.white)
            .frame(width: g, height: g)
            .background(farbe.map { AnyShapeStyle($0.gradient) } ?? AnyShapeStyle(LinearGradient(colors: [Color(white: 0.66), Color(white: 0.52)], startPoint: .top, endPoint: .bottom)), in: Circle())
            .overlay { if !mxc.isEmpty { MatrixBild(mxc: mxc, groesse: g > 60 ? 256 : 96).frame(width: g, height: g).clipShape(Circle()) } }
    }
}

/// Bild vom Chat-Server (Vorschau in [groesse] Pixeln); solange es lädt: durchsichtig
struct MatrixBild: View {
    let mxc: String
    let groesse: Int
    var fuellen = true
    @State private var bild: UIImage?
    var body: some View {
        Group {
            if let bild { Image(uiImage: bild).resizable().aspectRatio(contentMode: fuellen ? .fill : .fit) } else { Color.clear }
        }
        // nach der Anmeldung noch einmal versuchen (aus dem Speicher gezeigt, bevor der Server da war)
        .task(id: "\(mxc)|\(ChatModell.shared.angemeldet)") { if bild == nil { bild = await ChatModell.shared.bild(mxc, groesse: groesse) } }
    }
}

/// Ein Gespräch im Stil von iMessage: eigene Blasen blau rechts, andere links, Antworten, Tapbacks, gläserne Eingabeleiste unten
struct ChatRaum: View {
    let raumID: String
    /// Name → #rrggbb (Edupool), nil = graue Blasen
    var farben: [String: String]?
    @State private var chat = ChatModell.shared
    @State private var vorschau: URL?
    @State private var laedtAnhang: String?
    @State private var laedtAelter = false
    @State private var antwort: Matrix.Nachricht?
    @State private var bearbeite: Matrix.Nachricht?
    @State private var weg: Matrix.Nachricht?
    @State private var fotoWahl = false
    @State private var fotos: [PhotosPickerItem] = []
    @State private var dateiWahl = false
    @State private var sendet = false
    @State private var info = false
    @State private var weiter: String?
    @Environment(\.colorScheme) private var schema
    @State private var text = ""
    @FocusState private var tippt: Bool

    static let tapbacks = ["👍", "❤️", "😂", "😮", "😢", "🙏"]
    private var raum: Matrix.Raum? { chat.raeume.first { $0.id == raumID } }

    var body: some View {
        ScrollViewReader { leser in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if let r = raum {
                        if !r.vorher.isEmpty && !r.einladung {
                            Button { Task { await aelter() } } label: {
                                if laedtAelter { ProgressView() } else { Label("Ältere Nachrichten", systemImage: "arrow.up.circle") }
                            }
                            .font(.footnote).padding(.vertical, 10)
                            .onAppear { if r.nachrichten.count < 15 { Task { await aelter() } } }
                        }
                        let l = r.nachrichten
                        ForEach(Array(l.enumerated()), id: \.element.id) { i, n in
                            let vorher = i > 0 ? l[i - 1] : nil, nachher = i + 1 < l.count ? l[i + 1] : nil
                            if vorher.map({ n.zeit.timeIntervalSince($0.zeit) > 3600 }) ?? true {
                                Text(Self.zeitLang(n.zeit)).font(.caption2).foregroundStyle(.secondary).padding(.top, 12).padding(.bottom, 4)
                            }
                            blase(n, raum: r, ersteVon: vorher?.absender != n.absender, letzteVon: nachher?.absender != n.absender).id(n.id)
                        }
                        if !r.tippen.isEmpty {
                            HStack {
                                Text(r.tippen.map { chat.name(von: $0, in: r).split(separator: " ").first.map(String.init) ?? "" }.joined(separator: ", ") + " tippt …")
                                    .font(.footnote).italic().foregroundStyle(.secondary)
                                    .padding(.horizontal, 13).padding(.vertical, 7)
                                    .background(Color(.systemGray6), in: Capsule())
                                Spacer()
                            }
                            .padding(.top, 6).id("tippen")
                            .transition(.opacity)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
                .animation(.snappy, value: raum?.tippen ?? [])
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: raum?.nachrichten.last?.id) { _, id in
                if let id { withAnimation { leser.scrollTo(id, anchor: .bottom) } }
                if let r = raum { chat.gelesen(r) }
            }
        }
        .safeAreaInset(edge: .bottom) { if raum?.einladung == true { einladung } else { eingabe } }
        .navigationTitle(raum.map(chat.listenName) ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let r = raum {
                ToolbarItem(placement: .principal) {
                    Button { info = true } label: {
                        HStack(spacing: 8) {
                            ChatBild(name: chat.listenName(r), mxc: chat.listenBild(r))
                            Text(chat.listenName(r)).font(.headline).lineLimit(1).foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear { if let r = raum { chat.gelesen(r) } }
        .sheet(isPresented: $info) { if let r = raum { NavigationStack { ChatInfo(raum: r) { id in info = false; if id != r.id { weiter = id } } } } }
        // aus den Mitgliedern heraus: Direktchat obendrauf öffnen
        .navigationDestination(item: $weiter) { id in ChatRaum(raumID: id, farben: farben) }
        .quickLookPreview($vorschau)
        .photosPicker(isPresented: $fotoWahl, selection: $fotos, maxSelectionCount: 10, matching: .any(of: [.images, .videos]))
        .onChange(of: fotos) { _, neu in guard !neu.isEmpty else { return }; let l = neu; fotos = []; Task { await fotosSenden(l) } }
        .fileImporter(isPresented: $dateiWahl, allowedContentTypes: [.item], allowsMultipleSelection: true) { e in
            if case .success(let urls) = e { Task { await dateienSenden(urls) } }
        }
        .confirmationDialog("Nachricht für alle löschen?", isPresented: Binding(get: { weg != nil }, set: { if !$0 { weg = nil } }), titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { if let n = weg { Task { await chat.loeschen(n, in: raumID) } }; weg = nil }
        }
    }

    private func aelter() async {
        guard !laedtAelter else { return }
        laedtAelter = true
        await chat.aelterLaden(raumID)
        laedtAelter = false
    }

    private func blase(_ n: Matrix.Nachricht, raum r: Matrix.Raum, ersteVon: Bool, letzteVon: Bool) -> some View {
        let eigen = n.absender == chat.ich
        let gruppe = r.gruppe
        let name = chat.name(von: n.absender, in: r)
        let farbe = eigen ? nil : farben.flatMap { Aufgaben.farbe(fuer: name, in: $0) }.map(FarbWahl.farbe)
        let hinten: AnyShapeStyle = eigen ? AnyShapeStyle(Color.blue.gradient) : farbe.map { AnyShapeStyle($0.opacity(schema == .dark ? 0.5 : 1)) } ?? AnyShapeStyle(Color(.systemGray5))
        return HStack(alignment: .bottom, spacing: 6) {
            if eigen { Spacer(minLength: 60) }
            else if gruppe { ChatBild(name: name, mxc: chat.bild(von: n.absender, in: r), farbe: farbe).opacity(letzteVon ? 1 : 0) }
            VStack(alignment: eigen ? .trailing : .leading, spacing: 2) {
                if gruppe && !eigen && ersteVon { Text(name).font(.caption).foregroundStyle(.secondary).padding(.leading, 12) }
                if !n.antwortAuf.isEmpty { zitat(n.antwortAuf, in: r, eigen: eigen) }
                Group {
                    if let a = n.anhang { anhang(a, eigen: eigen, hinten: hinten) }
                    if n.anhang == nil || !(n.anhang?.beschriftung.isEmpty ?? true) {
                        Text(n.text)
                            .italic(n.verschluesselt)
                            .foregroundStyle(eigen ? Color.white : Color.primary)
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .background(hinten, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                    }
                }
                .contextMenu { menue(n, eigen: eigen) }
                if !n.reaktionen.isEmpty { reaktionen(n, eigen: eigen) }
                if n.bearbeitet { Text("Bearbeitet").font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 8) }
            }
            if !eigen { Spacer(minLength: 60) }
        }
        .padding(.top, ersteVon ? 6 : 0)
    }

    @ViewBuilder private func menue(_ n: Matrix.Nachricht, eigen: Bool) -> some View {
        ControlGroup {
            ForEach(Self.tapbacks.prefix(4), id: \.self) { e in Button(e) { Task { await chat.reagieren(e, auf: n, in: raumID) } } }
        }
        Menu("Weitere Reaktionen") {
            ForEach(Self.tapbacks.dropFirst(4), id: \.self) { e in Button(e) { Task { await chat.reagieren(e, auf: n, in: raumID) } } }
        }
        Button { antwort = n; bearbeite = nil; tippt = true } label: { Label("Antworten", systemImage: "arrowshape.turn.up.left") }
        if n.anhang == nil { Button { UIPasteboard.general.string = n.text } label: { Label("Kopieren", systemImage: "doc.on.doc") } }
        if eigen && n.anhang == nil && !n.verschluesselt {
            Button { bearbeite = n; antwort = nil; text = n.text; tippt = true } label: { Label("Bearbeiten", systemImage: "pencil") }
        }
        if eigen { Button(role: .destructive) { weg = n } label: { Label("Löschen", systemImage: "trash") } }
    }

    /// Zitierte Nachricht über der Antwort (Tippen springt nicht – kurz und lesbar)
    private func zitat(_ id: String, in r: Matrix.Raum, eigen: Bool) -> some View {
        let z = r.nachrichten.first { $0.id == id }
        return HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.6)).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(z.map { chat.name(von: $0.absender, in: r) } ?? "Antwort").font(.caption2.weight(.semibold))
                Text(z?.text ?? "Ältere Nachricht").font(.caption).lineLimit(2)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func reaktionen(_ n: Matrix.Nachricht, eigen: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(n.reaktionenGruppiert, id: \.emoji) { g in
                let meine = g.wer.contains(chat.ich)
                Button { Task { await chat.reagieren(g.emoji, auf: n, in: raumID) } } label: {
                    Text(g.wer.count > 1 ? "\(g.emoji) \(g.wer.count)" : g.emoji).font(.footnote)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(meine ? Color.blue.opacity(0.25) : Color(.systemGray6), in: Capsule())
                        .overlay(Capsule().strokeBorder(meine ? Color.blue : .clear, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, -4)
    }

    /// Foto/Video als Bild in der Blase, Dateien und Sprachnachrichten als Zeile – Tippen öffnet die Vorschau (teilen, sichern)
    @ViewBuilder private func anhang(_ a: Matrix.Anhang, eigen: Bool, hinten: AnyShapeStyle) -> some View {
        let bild = a.art == .bild ? a.mxc : a.vorschau
        Button {
            guard laedtAnhang == nil else { return }
            laedtAnhang = a.mxc
            Task { vorschau = await chat.datei(a); laedtAnhang = nil }
        } label: {
            if !bild.isEmpty {
                let seiten = a.breite > 0 && a.hoehe > 0 ? CGFloat(a.breite) / CGFloat(a.hoehe) : 4 / 3
                MatrixBild(mxc: bild, groesse: 800)
                    .frame(width: seiten >= 1 ? 240 : 240 * seiten, height: seiten >= 1 ? 240 / seiten : 240)
                    .background(Color(.systemGray5))
                    .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                    .overlay { if a.art == .video { Image(systemName: "play.circle.fill").font(.system(size: 44)).foregroundStyle(.white).shadow(radius: 4) } }
            } else {
                Label(a.name.isEmpty ? Matrix.anhangText(a) : a.name, systemImage: a.art == .audio ? "waveform" : a.art == .video ? "film" : "doc.fill")
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .foregroundStyle(eigen ? Color.white : Color.primary)
                    .padding(.horizontal, 13).padding(.vertical, 10)
                    .background(hinten, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .overlay { if laedtAnhang == a.mxc { ProgressView() } }
    }

    private var einladung: some View {
        HStack(spacing: 12) {
            Button(role: .destructive) { Task { await chat.ablehnen(raum!) } } label: { Text("Ablehnen").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
            Button { Task { await chat.annehmen(raum!) } } label: { Text("Annehmen").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .padding(12)
        .glas(24)
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private var eingabe: some View {
        VStack(spacing: 6) {
            if let n = antwort ?? bearbeite, let r = raum {
                HStack(spacing: 8) {
                    Image(systemName: bearbeite != nil ? "pencil" : "arrowshape.turn.up.left").foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(bearbeite != nil ? "Bearbeiten" : "Antwort an \(chat.name(von: n.absender, in: r))").font(.caption.weight(.semibold))
                        Text(n.text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button { if bearbeite != nil { text = "" }; antwort = nil; bearbeite = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .glas(16)
            }
            HStack(alignment: .bottom, spacing: 8) {
                let gesperrt = raum?.verschluesselt == true
                Menu {
                    Button { fotoWahl = true } label: { Label("Fotos & Videos", systemImage: "photo.on.rectangle") }
                    Button { dateiWahl = true } label: { Label("Datei", systemImage: "doc") }
                } label: {
                    Group { if sendet { ProgressView() } else { Image(systemName: "plus").font(.body.weight(.semibold)) } }
                        .frame(width: 36, height: 36)
                }
                .glas(18)
                .disabled(gesperrt || sendet)
                TextField(gesperrt ? "Verschlüsselter Chat – nur in Element" : "Nachricht", text: $text, axis: .vertical)
                    .lineLimit(1...5).focused($tippt)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .glas(20)
                    .disabled(gesperrt)
                    .onChange(of: text) { _, t in chat.tippt(in: raumID, !t.isEmpty) }
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button { abschicken() } label: {
                        Image(systemName: bearbeite != nil ? "checkmark" : "arrow.up").font(.body.weight(.bold)).foregroundStyle(.white).frame(width: 36, height: 36)
                    }
                    .glasKnopf(.blue, 18)
                    .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .animation(.snappy, value: text.isEmpty)
        .animation(.snappy, value: (antwort ?? bearbeite)?.id)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func abschicken() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines); text = ""
        let a = antwort, b = bearbeite
        antwort = nil; bearbeite = nil
        chat.tippt(in: raumID, false)
        Task {
            if let b { await chat.bearbeiten(b, text: t, in: raumID) } else { await chat.senden(t, an: raumID, antwortAuf: a?.id ?? "") }
        }
    }

    /// Fotos als JPEG (HEIC kann nicht jeder öffnen), Videos wie sie sind
    private func fotosSenden(_ l: [PhotosPickerItem]) async {
        sendet = true; defer { sendet = false }
        for (i, f) in l.enumerated() {
            guard let d = try? await f.loadTransferable(type: Data.self) else { continue }
            if let b = UIImage(data: d), let jpg = b.jpegData(compressionQuality: 0.85) {
                await chat.anhangSenden(jpg, name: "Foto-\(i + 1).jpg", typ: "image/jpeg", breite: Int(b.size.width * b.scale), hoehe: Int(b.size.height * b.scale), an: raumID)
            } else {
                let typ = f.supportedContentTypes.first { $0.conforms(to: .movie) } ?? .mpeg4Movie
                await chat.anhangSenden(d, name: "Video-\(i + 1).\(typ.preferredFilenameExtension ?? "mp4")", typ: typ.preferredMIMEType ?? "video/mp4", an: raumID)
            }
        }
    }

    private func dateienSenden(_ urls: [URL]) async {
        sendet = true; defer { sendet = false }
        for u in urls {
            let zugriff = u.startAccessingSecurityScopedResource()
            defer { if zugriff { u.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: u) else { continue }
            let typ = UTType(filenameExtension: u.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            await chat.anhangSenden(d, name: u.lastPathComponent, typ: typ, an: raumID)
        }
    }

    static func zeitKurz(_ d: Date) -> String {
        let k = Calendar.current
        if k.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if k.isDateInYesterday(d) { return "Gestern" }
        return d.formatted(.dateTime.day().month(.twoDigits).year(.twoDigits))
    }
    static func zeitLang(_ d: Date) -> String {
        let k = Calendar.current
        let tag = k.isDateInToday(d) ? "Heute" : k.isDateInYesterday(d) ? "Gestern" : d.formatted(.dateTime.weekday(.wide).day().month(.wide))
        return tag + " " + d.formatted(date: .omitted, time: .shortened)
    }
}

/// Wer ist im Chat – mit Profilbild und, falls keins kommt, warum (Diagnose für fehlende Profilbilder)
/// Mitglieder eines Chats: alle vom Chat-Server (nicht nur, wer zuletzt geschrieben hat), alphabetisch, mit Bild und Suche.
/// Antippen öffnet den Direktchat. Die technischen Angaben stehen eingeklappt unten – für die Fehlersuche bei Profilbildern.
struct ChatInfo: View {
    let raum: Matrix.Raum
    var oeffne: (String) -> Void = { _ in }
    @State private var chat = ChatModell.shared
    @State private var mitglieder: [Matrix.Person]?
    @State private var suche = ""
    @State private var technik = false
    @State private var oeffnet: String?
    @State private var geprueft: [String: (Matrix.Person?, String)] = [:]
    /// Für wen gerade ein eigenes Profilbild ausgesucht wird
    @State private var bildFuer: String?
    @State private var fotoWahl = false
    @State private var foto: PhotosPickerItem?
    @Environment(\.dismiss) private var schliessen

    private var alle: [Matrix.Person] {
        (mitglieder ?? []).filter { $0.id != chat.ich }
            .map { p in Matrix.Person(id: p.id, name: p.name.isEmpty ? chat.name(von: p.id, in: raum) : p.name, bild: chat.eigenesBild(p.id) ?? (p.bild.isEmpty ? chat.bild(von: p.id, in: raum) : p.bild)) }
            .sorted { Matrix.ohneAdmin($0.name).name.localizedCaseInsensitiveCompare(Matrix.ohneAdmin($1.name).name) == .orderedAscending }
    }

    var body: some View {
        let liste = suche.isEmpty ? alle : alle.filter { Matrix.passt($0, suche) }
        List {
            Section {
                VStack(spacing: 8) {
                    ChatBild(name: chat.listenName(raum), mxc: chat.listenBild(raum), gross: true).scaleEffect(1.4).padding(.vertical, 10)
                    Text(chat.listenName(raum)).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                    Text(mitglieder == nil ? "Mitglieder laden …" : raum.gruppe ? "\(alle.count + 1) Mitglieder" : "Direktchat").foregroundStyle(.secondary)
                    if !raum.gegenueber.isEmpty {
                        HStack {
                            Button("Profilbild wählen …") { bildFuer = raum.gegenueber; fotoWahl = true }
                            if chat.eigenesBild(raum.gegenueber) != nil {
                                Button("Eigenes entfernen", role: .destructive) { chat.entferneEigenesBild(raum.gegenueber) }
                            }
                        }
                        .buttonStyle(.bordered).controlSize(.small).padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
            Section {
                if mitglieder == nil { HStack { Spacer(); ProgressView(); Spacer() } }
                ForEach(liste) { p in
                    let (name, admin) = Matrix.ohneAdmin(p.name)
                    Button {
                        oeffnet = p.id
                        Task { if let id = await chat.chat(mit: p) { oeffne(id) }; oeffnet = nil }
                    } label: {
                        HStack(spacing: 12) {
                            ChatBild(name: name, mxc: p.bild, gross: true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                                if let k = Matrix.lesbareKennung(p.id) { Text(k).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if admin { Text("Admin").font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2).background(Color.secondary.opacity(0.15), in: Capsule()) }
                            if oeffnet == p.id { ProgressView() } else { Image(systemName: "bubble.left").foregroundStyle(.tint) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(oeffnet != nil)
                    .contextMenu {
                        Button { bildFuer = p.id; fotoWahl = true } label: { Label("Eigenes Profilbild wählen …", systemImage: "person.crop.circle.badge.plus") }
                        if chat.eigenesBild(p.id) != nil {
                            Button(role: .destructive) { chat.entferneEigenesBild(p.id) } label: { Label("Eigenes Profilbild entfernen", systemImage: "person.crop.circle.badge.xmark") }
                        }
                    }
                    .accessibilityHint("Öffnet den Direktchat. Langes Drücken: eigenes Profilbild wählen")
                }
                if mitglieder != nil && liste.isEmpty { Text(suche.isEmpty ? "Keine weiteren Mitglieder." : "Niemand gefunden.").foregroundStyle(.secondary) }
                if !chat.fehler.isEmpty { Label(chat.fehler, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            } header: { if raum.gruppe { Text("Mitglieder") } }
            Section {
                DisclosureGroup("Technische Details", isExpanded: $technik) {
                    ForEach(liste.prefix(30)) { p in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Matrix.ohneAdmin(p.name).name).font(.caption.weight(.semibold))
                            Group {
                                Text(p.id)
                                Text("Im Raum: " + ((raum.bilder[p.id] ?? "").isEmpty ? "kein Bild" : raum.bilder[p.id]!))
                                if let g = geprueft[p.id] { Text("Profil: " + (g.0.map { $0.bild.isEmpty ? "kein Bild hinterlegt" : $0.bild } ?? "Fehler – \(g.1)")) }
                                if !p.bild.isEmpty, let f = chat.bildFehler[p.bild] { Text("Laden: \(f)").foregroundStyle(.orange) }
                            }
                            .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
                .onChange(of: technik) { _, an in
                    guard an, let m = chat.matrixJetzt else { return }
                    let ids = liste.prefix(30).map(\.id)
                    Task { for id in ids { geprueft[id] = await m.profilMitFehler(id) } }
                }
            } footer: { Text("Nur für die Fehlersuche, z. B. wenn ein Profilbild fehlt.") }
        }
        .searchable(text: $suche, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Mitglied suchen")
        .photosPicker(isPresented: $fotoWahl, selection: $foto, matching: .images)
        .onChange(of: foto) { _, neu in
            guard let neu, let id = bildFuer else { return }
            Task {
                if let d = try? await neu.loadTransferable(type: Data.self) { _ = chat.setzeEigenesBild(id, daten: d) }
                foto = nil; bildFuer = nil
            }
        }
        .navigationTitle(raum.gruppe ? "Mitglieder" : "Info")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { schliessen() } } }
        .task {
            guard let m = chat.matrixJetzt else { return }
            // alle Mitglieder; klappt das nicht, wenigstens die aus dem Raum bekannten
            if let l = try? await m.mitglieder(raum.id) { mitglieder = l; return }
            var ids: [String] = []
            for id in [raum.gegenueber, raum.einlader] + raum.helden + raum.nachrichten.map(\.absender) where !id.isEmpty && !ids.contains(id) { ids.append(id) }
            mitglieder = ids.map { Matrix.Person(id: $0, name: chat.name(von: $0, in: raum), bild: chat.bild(von: $0, in: raum)) }
        }
    }
}
