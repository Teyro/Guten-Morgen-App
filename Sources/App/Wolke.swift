import SwiftUI
import PhotosUI
import QuickLook
import UniformTypeIdentifiers
import MorgenKern

/// Offline-Kopien der Wolke im Dokumente-Ordner – sichtbar in der Dateien-App unter „Auf meinem iPhone → App → Wolke“.
/// Abgleich beim Öffnen der Wolke und wenn die App nach vorn kommt: Änderungen aus der Dateien-App werden hochgeladen,
/// neue Dateien in den Unterordnern ebenso; Änderungen in der Wolke werden geholt. Gelöscht wird in der Wolke nie automatisch.
@MainActor
enum WolkeAbgleich {
    static let wurzel: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Wolke", isDirectory: true)
    private static let standDatei = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("wolke-stand.json")
    private static var laeuft = false

    static func lokal(_ pfad: String) -> URL { wurzel.appendingPathComponent(pfad) }

    static func stand() -> WolkeStand { (try? Data(contentsOf: standDatei)).flatMap { try? JSONDecoder().decode(WolkeStand.self, from: $0) } ?? WolkeStand() }
    static func speichern(_ s: WolkeStand) {
        try? FileManager.default.createDirectory(at: standDatei.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(s).write(to: standDatei, options: .atomic)
    }
    static func istOffline(_ pfad: String) -> Bool { stand().eintraege[pfad] != nil }

    static func geaendert(_ u: URL) -> Date? { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }

    /// Datei offline halten (laden und merken)
    static func offline(_ d: Nextcloud.Datei, pfad: String, _ n: Nextcloud) async throws {
        let ziel = lokal(pfad)
        try await n.herunterladen(pfad, nach: ziel)
        var s = stand(); s.eintraege[pfad] = .init(etag: d.etag, lokal: geaendert(ziel) ?? Date()); speichern(s)
    }

    /// Nicht mehr offline: Kopie auf dem Gerät weg, in der Wolke bleibt alles
    static func nichtOffline(_ pfad: String) {
        try? FileManager.default.removeItem(at: lokal(pfad))
        var s = stand(); s.eintraege[pfad] = nil; speichern(s)
    }

    /// Nach Umbenennen/Löschen in der App die Offline-Kopien nachziehen (auch für Ordner)
    static func umbenannt(_ von: String, _ nach: String?) {
        var s = stand()
        let betroffen = s.eintraege.keys.filter { $0 == von || $0.hasPrefix(von + "/") }
        for p in betroffen {
            let e = s.eintraege.removeValue(forKey: p)
            if let nach {
                let neu = nach + p.dropFirst(von.count)
                try? FileManager.default.createDirectory(at: lokal(neu).deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.moveItem(at: lokal(p), to: lokal(neu))
                s.eintraege[neu] = e
            } else { try? FileManager.default.removeItem(at: lokal(p)) }
        }
        speichern(s)
    }

    /// Dateien unter Wolke/ auf dem Gerät (relativer Pfad → Änderungszeit), ohne versteckte
    static func lokaleDateien() -> [String: Date] {
        try? FileManager.default.createDirectory(at: wurzel, withIntermediateDirectories: true)   // damit „Wolke“ in der Dateien-App erscheint
        guard let e = FileManager.default.enumerator(at: wurzel, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) else { return [:] }
        var l: [String: Date] = [:]
        let basis = wurzel.standardizedFileURL.path + "/"
        for case let u as URL in e {
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let p = u.standardizedFileURL.path
            guard p.hasPrefix(basis) else { continue }
            l[String(p.dropFirst(basis.count))] = geaendert(u) ?? Date()
        }
        return l
    }

    /// Abgleich; gibt eine kurze Meldung zurück, wenn sich etwas getan hat
    @discardableResult
    static func abgleichen(_ n: Nextcloud) async -> String? {
        guard !laeuft else { return nil }
        laeuft = true; defer { laeuft = false }
        var s = stand()
        let lokal = lokaleDateien()
        let pfade = Set(s.eintraege.keys).union(lokal.keys)
        guard !pfade.isEmpty else { return nil }
        var hoch = 0, runter = 0, konflikte = 0
        for (ordner, liste) in Dictionary(grouping: pfade, by: WolkeStand.ordner) {
            let server: [String: Nextcloud.Datei]
            do { server = Dictionary(try await n.liste(ordner).filter { !$0.ordner }.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a }) }
            catch Nextcloud.Fehler.fehlt(_) { server = [:] }
            catch { continue }   // offline o. Ä.: diesen Ordner beim nächsten Mal
            var ordnerDa = !server.isEmpty || ordner.isEmpty
            var hochgeladen = false
            for p in liste {
                let name = (p as NSString).lastPathComponent
                let datei = WolkeAbgleich.lokal(p)
                do {
                    switch WolkeStand.aktion(lokal: lokal[p], eintrag: s.eintraege[p], server: server[name]?.etag) {
                    case .nichts: break
                    case .vergessen: s.eintraege[p] = nil
                    case .entfernen: try? FileManager.default.removeItem(at: datei); s.eintraege[p] = nil
                    case .hochladen:
                        if !ordnerDa { try await n.ordnerAnlegen(ordner); ordnerDa = true }
                        try await n.ablegen(p, try Data(contentsOf: datei), typ: typ(p))
                        s.eintraege[p] = .init(etag: "", lokal: geaendert(datei) ?? Date()); hoch += 1; hochgeladen = true
                    case .herunterladen:
                        try await n.herunterladen(p, nach: datei)
                        s.eintraege[p] = .init(etag: server[name]?.etag ?? "", lokal: geaendert(datei) ?? Date()); runter += 1
                    case .konflikt:
                        // Gerätefassung bleibt als Kopie in der Wolke erhalten, danach gilt die Wolke
                        try await n.ablegen(WolkeStand.konfliktName(p), try Data(contentsOf: datei), typ: typ(p))
                        try await n.herunterladen(p, nach: datei)
                        s.eintraege[p] = .init(etag: server[name]?.etag ?? "", lokal: geaendert(datei) ?? Date()); konflikte += 1
                    }
                } catch { continue }
            }
            // neue ETags der hochgeladenen Dateien übernehmen (sonst sähe der nächste Abgleich sie als „in der Wolke geändert“)
            if hochgeladen, let neu = try? await n.liste(ordner) {
                for d in neu where !d.ordner {
                    let p = ordner.isEmpty ? d.name : ordner + "/" + d.name
                    if s.eintraege[p]?.etag == "" { s.eintraege[p]?.etag = d.etag }
                }
            }
        }
        speichern(s)
        var teile: [String] = []
        if hoch > 0 { teile.append("\(hoch) hochgeladen") }
        if runter > 0 { teile.append("\(runter) aktualisiert") }
        if konflikte > 0 { teile.append("\(konflikte)× doppelt geändert – Kopie „(iPhone)“ in der Wolke") }
        return teile.isEmpty ? nil : "Wolke: " + teile.joined(separator: ", ")
    }

    static func typ(_ pfad: String) -> String { UTType(filenameExtension: (pfad as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream" }
}

/// Ein Ordner der Wolke als Liste wie in der Dateien-App: antippen öffnet (Vorschau mit Teilen/Sichern/Drucken),
/// wischen/lange drücken: offline halten, umbenennen, löschen. Oben: Suche (alle Unterordner) und „+“ zum Hochladen.
struct WolkeAnsicht: View {
    let kern: Kern
    var pfad = ""
    @State private var dateien: [Nextcloud.Datei] = []
    @State private var geladen = false
    @State private var fehler = ""
    @State private var suche = ""
    @State private var treffer: [Nextcloud.Datei]?
    @State private var sucht = false
    @State private var vorschau: URL?
    @State private var arbeit: String?
    @State private var offline: Set<String> = []
    @State private var neuerOrdner = false
    @State private var umbenennenDatei: Nextcloud.Datei?
    @State private var name = ""
    @State private var weg: Nextcloud.Datei?
    @State private var fotoWahl = false
    @State private var fotos: [PhotosPickerItem] = []
    @State private var dateiWahl = false

    /// Die eigene Wolke (persönliches Konto, mit IServ angemeldet) – nicht der gemeinsame Schul-Zugang
    private var zugang: Nextcloud? { kern.wolke?.zugang }
    private func voll(_ d: Nextcloud.Datei) -> String { d.pfad ?? (pfad.isEmpty ? d.name : pfad + "/" + d.name) }

    private var sichtbar: [Nextcloud.Datei] {
        let q = suche.trimmingCharacters(in: .whitespaces)
        let l = q.isEmpty ? dateien : (treffer ?? dateien.filter { $0.name.localizedStandardContains(q) })
        return l.sorted { ($0.ordner ? 0 : 1, $0.name.lowercased()) < ($1.ordner ? 0 : 1, $1.name.lowercased()) }
    }

    var body: some View {
        List {
            if zugang == nil {
                ContentUnavailableView("Wolke nicht verbunden", systemImage: "icloud.slash", description: Text("Melde dich einmal mit deinem IServ-Benutzer und -Passwort an – wie in der Nextcloud-App. Die App bekommt dafür ein eigenes App-Passwort."))
                WolkeAnmelden(kern: kern)
            }
            if !fehler.isEmpty { Label(fehler, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
            if let arbeit { HStack { ProgressView(); Text(arbeit).foregroundStyle(.secondary) } }
            ForEach(sichtbar, id: \.self) { d in zeile(d) }
            if geladen && sichtbar.isEmpty && fehler.isEmpty && zugang != nil {
                Text(suche.isEmpty ? "Dieser Ordner ist leer." : sucht ? "Suche …" : "Nichts gefunden.").foregroundStyle(.secondary)
            }
            if pfad.isEmpty && zugang != nil {
                Section {} footer: {
                    Text("Offline verfügbare Dateien liegen auch in der Dateien-App: Auf meinem iPhone → \(Marke.schule ? "DammAPP" : "GutenMorgen") → Wolke. Was du dort änderst oder neu ablegst, lädt die App beim nächsten Öffnen in die Wolke.")
                }
            }
        }
        .navigationTitle(pfad.isEmpty ? "Wolke" : (pfad as NSString).lastPathComponent)
        .searchable(text: $suche, prompt: pfad.isEmpty ? "In der Wolke suchen" : "In „\((pfad as NSString).lastPathComponent)“ suchen")
        .task(id: suche) { await suchen() }
        .refreshable { await laden() }
        .task { if !geladen { await laden() } }
        .onChange(of: kern.wolke?.kennung) { Task { await laden() } }
        .toolbar {
            if zugang != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { fotoWahl = true } label: { Label("Fotos & Videos hochladen", systemImage: "photo.on.rectangle") }
                        Button { dateiWahl = true } label: { Label("Dateien hochladen", systemImage: "doc.badge.plus") }
                        Button { name = ""; neuerOrdner = true } label: { Label("Neuer Ordner", systemImage: "folder.badge.plus") }
                    } label: { Label("Hinzufügen", systemImage: "plus") }
                    .disabled(arbeit != nil)
                }
            }
        }
        .quickLookPreview($vorschau)
        .photosPicker(isPresented: $fotoWahl, selection: $fotos, maxSelectionCount: 20, matching: .any(of: [.images, .videos]))
        .onChange(of: fotos) { _, neu in guard !neu.isEmpty else { return }; let l = neu; fotos = []; Task { await fotosHochladen(l) } }
        .fileImporter(isPresented: $dateiWahl, allowedContentTypes: [.item], allowsMultipleSelection: true) { e in
            if case .success(let urls) = e { Task { await dateienHochladen(urls) } }
        }
        .alert("Neuer Ordner", isPresented: $neuerOrdner) {
            TextField("Name", text: $name)
            Button("Anlegen") { let n = name; Task { await ordnerAnlegen(n) } }
            Button("Abbrechen", role: .cancel) {}
        }
        .alert("Umbenennen", isPresented: Binding(get: { umbenennenDatei != nil }, set: { if !$0 { umbenennenDatei = nil } })) {
            TextField("Name", text: $name)
            Button("Umbenennen") { if let d = umbenennenDatei { let n = name; Task { await umbenennen(d, n) } } }
            Button("Abbrechen", role: .cancel) {}
        }
        .confirmationDialog(weg.map { $0.ordner ? "Ordner „\($0.name)“ mit allem Inhalt löschen?" : "„\($0.name)“ löschen?" } ?? "",
                            isPresented: Binding(get: { weg != nil }, set: { if !$0 { weg = nil } }), titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { if let d = weg { Task { await loeschen(d) } }; weg = nil }
        } message: { Text("Gelöscht wird in der Nextcloud der Schule – für alle, die darauf zugreifen.") }
    }

    @ViewBuilder private func zeile(_ d: Nextcloud.Datei) -> some View {
        let p = voll(d)
        Group {
            if d.ordner {
                NavigationLink { WolkeAnsicht(kern: kern, pfad: p) } label: { WolkeZeile(datei: d, ort: treffer != nil ? WolkeStand.ordner(p) : nil, offline: false, nextcloud: zugang) }
            } else {
                Button { Task { await oeffnen(d) } } label: { WolkeZeile(datei: d, ort: treffer != nil ? WolkeStand.ordner(p) : nil, offline: offline.contains(p), nextcloud: zugang) }
                    .buttonStyle(.plain)
            }
        }
        .swipeActions(edge: .trailing) {
            Button { weg = d } label: { Label("Löschen", systemImage: "trash") }.tint(.red)
            Button { name = d.name; umbenennenDatei = d } label: { Label("Umbenennen", systemImage: "pencil") }.tint(.orange)
        }
        .swipeActions(edge: .leading) {
            if !d.ordner {
                Button { Task { await offlineUmschalten(d) } } label: {
                    Label(offline.contains(p) ? "Nicht offline" : "Offline", systemImage: offline.contains(p) ? "icloud.slash" : "arrow.down.circle")
                }.tint(.blue)
            }
        }
        .contextMenu {
            if !d.ordner {
                Button { Task { await oeffnen(d) } } label: { Label("Öffnen", systemImage: "eye") }
                Button { Task { await offlineUmschalten(d) } } label: {
                    Label(offline.contains(p) ? "Nicht mehr offline" : "Offline verfügbar", systemImage: offline.contains(p) ? "icloud.slash" : "arrow.down.circle")
                }
            }
            Button { name = d.name; umbenennenDatei = d } label: { Label("Umbenennen", systemImage: "pencil") }
            Button(role: .destructive) { weg = d } label: { Label("Löschen", systemImage: "trash") }
        }
    }

    // MARK: Laden & Suchen

    private func laden() async {
        offline = Set(WolkeAbgleich.stand().eintraege.keys)
        _ = WolkeAbgleich.lokaleDateien()
        guard let n = zugang else { geladen = true; return }
        do { dateien = try await n.liste(pfad); fehler = "" } catch { fehler = error.localizedDescription }
        geladen = true
        // Offline-Kopien abgleichen (einmal je Öffnen der Wolke)
        if pfad.isEmpty, let m = await WolkeAbgleich.abgleichen(n) { kern.meldung = m; offline = Set(WolkeAbgleich.stand().eintraege.keys) }
    }

    private func suchen() async {
        let q = suche.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, let n = zugang else { treffer = nil; return }
        try? await Task.sleep(nanoseconds: 400_000_000)   // erst suchen, wenn nicht mehr getippt wird
        guard !Task.isCancelled else { return }
        sucht = true; defer { sucht = false }
        // Nextcloud-Suche über alle Unterordner; klappt sie nicht (z. B. eingebundener Speicher), bleibt der Filter im Ordner
        if let t = try? await n.suchen(q, in: pfad), !Task.isCancelled { treffer = t }
    }

    // MARK: Aktionen

    /// Öffnen: Offline-Kopie, sonst in den Zwischenspeicher laden (nur wenn geändert)
    private func oeffnen(_ d: Nextcloud.Datei) async {
        let p = voll(d)
        if offline.contains(p), FileManager.default.fileExists(atPath: WolkeAbgleich.lokal(p).path) { vorschau = WolkeAbgleich.lokal(p); return }
        guard let n = zugang else { return }
        let ordner = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("wolke", isDirectory: true)
        let ziel = ordner.appendingPathComponent(p)
        let etagDatei = ordner.appendingPathComponent(".etags").appendingPathComponent(p.replacingOccurrences(of: "/", with: "|"))
        if (try? String(contentsOf: etagDatei, encoding: .utf8)) == d.etag, !d.etag.isEmpty, FileManager.default.fileExists(atPath: ziel.path) { vorschau = ziel; return }
        arbeit = "Lädt „\(d.name)“ …"; defer { arbeit = nil }
        do {
            try await n.herunterladen(p, nach: ziel)
            try? FileManager.default.createDirectory(at: etagDatei.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.etag.write(to: etagDatei, atomically: true, encoding: .utf8)
            vorschau = ziel
        } catch { fehler = error.localizedDescription }
    }

    private func offlineUmschalten(_ d: Nextcloud.Datei) async {
        let p = voll(d)
        if offline.contains(p) { WolkeAbgleich.nichtOffline(p); offline.remove(p); return }
        guard let n = zugang else { return }
        arbeit = "Lädt „\(d.name)“ …"; defer { arbeit = nil }
        do { try await WolkeAbgleich.offline(d, pfad: p, n); offline.insert(p); kern.meldung = "„\(d.name)“ ist jetzt offline – auch in der Dateien-App" }
        catch { fehler = error.localizedDescription }
    }

    private func hochladen(_ daten: Data, name: String) async throws {
        guard let n = zugang else { return }
        let frei = WolkeStand.freierName(name, belegt: Set(dateien.map(\.name)))
        arbeit = "Lädt „\(frei)“ hoch …"
        try await n.ablegen(pfad.isEmpty ? frei : pfad + "/" + frei, daten, typ: WolkeAbgleich.typ(frei))
        dateien.append(Nextcloud.Datei(name: frei, etag: "", groesse: daten.count, ordner: false, pfad: pfad.isEmpty ? frei : pfad + "/" + frei, geaendert: Date()))
    }

    private func fotosHochladen(_ l: [PhotosPickerItem]) async {
        defer { arbeit = nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stempel = f.string(from: Date())
        do {
            for (i, item) in l.enumerated() {
                guard let d = try await item.loadTransferable(type: Data.self) else { continue }
                let nr = l.count > 1 ? " \(i + 1)" : ""
                // Fotos als JPEG (HEIC kann nicht jeder öffnen), Videos wie sie sind
                if let b = UIImage(data: d), let jpg = b.jpegData(compressionQuality: 0.9) {
                    try await hochladen(jpg, name: "Foto \(stempel)\(nr).jpg")
                } else {
                    let typ = item.supportedContentTypes.first { $0.conforms(to: .movie) } ?? .mpeg4Movie
                    try await hochladen(d, name: "Video \(stempel)\(nr).\(typ.preferredFilenameExtension ?? "mp4")")
                }
            }
            kern.meldung = l.count == 1 ? "Hochgeladen" : "\(l.count) hochgeladen"
        } catch { fehler = error.localizedDescription }
        await laden()
    }

    private func dateienHochladen(_ urls: [URL]) async {
        defer { arbeit = nil }
        do {
            for u in urls {
                let zugriff = u.startAccessingSecurityScopedResource()
                defer { if zugriff { u.stopAccessingSecurityScopedResource() } }
                try await hochladen(try Data(contentsOf: u), name: u.lastPathComponent)
            }
            kern.meldung = urls.count == 1 ? "Hochgeladen" : "\(urls.count) hochgeladen"
        } catch { fehler = error.localizedDescription }
        await laden()
    }

    /// Schrägstriche gehen in Namen nicht (wären Ordner)
    private func sauber(_ n: String) -> String { n.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines) }

    private func ordnerAnlegen(_ roh: String) async {
        let n = sauber(roh)
        guard !n.isEmpty, let nc = zugang else { return }
        do { try await nc.ordnerAnlegen(pfad.isEmpty ? n : pfad + "/" + n) } catch { fehler = error.localizedDescription }
        await laden()
    }

    private func umbenennen(_ d: Nextcloud.Datei, _ roh: String) async {
        let n = sauber(roh)
        guard !n.isEmpty, n != d.name, let nc = zugang else { return }
        let von = voll(d), nach = WolkeStand.ordner(von).isEmpty ? n : WolkeStand.ordner(von) + "/" + n
        do { try await nc.verschieben(von, nach: nach); WolkeAbgleich.umbenannt(von, nach); treffer = nil } catch { fehler = error.localizedDescription }
        await laden()
    }

    private func loeschen(_ d: Nextcloud.Datei) async {
        guard let nc = zugang else { return }
        let p = voll(d)
        do { try await nc.loeschen(p); WolkeAbgleich.umbenannt(p, nil); dateien.removeAll { $0 == d }; treffer?.removeAll { $0 == d } }
        catch { fehler = error.localizedDescription }
    }
}

/// Zeile: Vorschaubild bzw. Symbol, Name, Größe · Datum, Offline-Zeichen
struct WolkeZeile: View {
    let datei: Nextcloud.Datei
    /// bei Suchtreffern: in welchem Ordner
    let ort: String?
    let offline: Bool
    let nextcloud: Nextcloud?
    @State private var bild: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let bild { Image(uiImage: bild).resizable().scaledToFill() }
                else { Image(systemName: symbol).font(.title2).foregroundStyle(datei.ordner ? Color.blue : .secondary) }
            }
            .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(datei.name).lineLimit(2)
                Text(unterzeile).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if offline { Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue).accessibilityLabel("Offline verfügbar") }
        }
        .contentShape(Rectangle())
        .task(id: datei.etag) { await vorschauLaden() }
    }

    private var unterzeile: String {
        var t: [String] = []
        if let ort { t.append(ort.isEmpty ? "Wolke" : ort) }
        if !datei.ordner { t.append(ByteCountFormatter.string(fromByteCount: Int64(datei.groesse), countStyle: .file)) }
        if let g = datei.geaendert { t.append(g.formatted(.relative(presentation: .named))) }
        return t.joined(separator: " · ")
    }

    private var endung: String { (datei.name as NSString).pathExtension.lowercased() }
    private var symbol: String {
        if datei.ordner { return "folder.fill" }
        guard let t = UTType(filenameExtension: endung) else { return "doc" }
        if t.conforms(to: .pdf) { return "doc.richtext" }
        if t.conforms(to: .image) { return "photo" }
        if t.conforms(to: .movie) { return "film" }
        if t.conforms(to: .audio) { return "waveform" }
        if t.conforms(to: .spreadsheet) { return "tablecells" }
        if t.conforms(to: .presentation) { return "rectangle.on.rectangle" }
        if t.conforms(to: .archive) { return "doc.zipper" }
        if t.conforms(to: .text) || ["docx", "doc", "odt", "pages"].contains(endung) { return "doc.text" }
        return "doc"
    }

    private static let speicher = NSCache<NSString, UIImage>()

    /// Vorschaubilder nur für Bilder, PDFs und Videos (die Nextcloud rechnet sie)
    private func vorschauLaden() async {
        guard !datei.ordner, let n = nextcloud, let p = datei.pfad, let t = UTType(filenameExtension: endung),
              t.conforms(to: .image) || t.conforms(to: .pdf) || t.conforms(to: .movie) else { return }
        let schluessel = (p + "|" + datei.etag) as NSString
        if let b = Self.speicher.object(forKey: schluessel) { bild = b; return }
        guard let d = try? await n.vorschau(p, groesse: 120), let b = UIImage(data: d) else { return }
        Self.speicher.setObject(b, forKey: schluessel)
        bild = b
    }
}


/// „Mit IServ anmelden“: Nextcloud-Anmeldeseite in Safari (SAML → IServ), die App wartet auf das App-Passwort
struct WolkeAnmelden: View {
    let kern: Kern
    @State private var laeuft: Task<Void, Never>?
    @State private var fehler = ""

    var body: some View {
        if let w = kern.wolke {
            LabeledContent("Wolke", value: w.benutzer)
            Button("Von der Wolke abmelden", role: .destructive) {
                let z = w.zugang
                kern.wolke = nil
                Task { await z.abmelden() }
            }
        } else {
            Button {
                laeuft?.cancel()
                laeuft = Task { await anmelden() }
            } label: {
                HStack {
                    Label("Mit IServ anmelden", systemImage: "person.badge.key")
                    if laeuft != nil { Spacer(); ProgressView() }
                }
            }
            .disabled(kern.wolkeServer.isEmpty)
            if kern.wolkeServer.isEmpty { Text("Erst den IServ-Server eintragen.").font(.footnote).foregroundStyle(.secondary) }
            if !fehler.isEmpty { Text(fehler).font(.footnote).foregroundStyle(.orange) }
        }
    }

    private func anmelden() async {
        defer { laeuft = nil }
        fehler = ""
        do {
            let st = try await Nextcloud.anmeldungStarten(server: kern.wolkeServer, name: Marke.schule ? "DammAPP (iPhone)" : "GutenMorgen (iPhone)")
            SafariSeite.zeigen(st.seite)
            let a = try await Nextcloud.anmeldungAbwarten(st)
            SafariSeite.schliessen()
            kern.wolke = a
            kern.meldung = "Mit der Wolke verbunden"
        } catch is CancellationError {
        } catch {
            fehler = error.localizedDescription
        }
    }
}
