import SwiftUI
import WidgetKit
import SafariServices
import UniformTypeIdentifiers
import MorgenKern

/// Verschiebbare, abschaltbare Kacheln auf dem Startbildschirm (Kopf und Knöpfe bleiben fest).
/// Reihenfolge und Sichtbarkeit regelt MorgenKern.Startseite (testbar).
enum Kachel: String, CaseIterable, Identifiable {
    case wecker, schule, mensa, zahlen, schultermine, wetter, termine, post, personal, fussball
    var id: String { rawValue }
    /// DammAPP (Schule): ohne Wecker, Post und Personaldaten
    static func inDieserApp(_ k: Kachel) -> Bool { !Marke.schule || ![.wecker, .post, .personal].contains(k) }
    var name: String {
        switch self {
        case .wecker: "Wecker"; case .schule: "Schule (Stunden & Vertretung)"; case .mensa: "Speiseplan"
        case .zahlen: "Abwesend · Störungen · Aufgaben"; case .schultermine: "Schultermine"; case .wetter: "Wetter"
        case .termine: "Termine & Erinnerungen"; case .post: "Post & Pakete"; case .personal: "Personaldaten (ZPD)"; case .fussball: "Fußballplatz"
        }
    }
    var symbol: String {
        switch self {
        case .wecker: "alarm.fill"; case .schule: "graduationcap.fill"; case .mensa: "fork.knife"; case .zahlen: "number.square.fill"
        case .schultermine: "calendar.badge.clock"; case .wetter: "cloud.sun.fill"; case .termine: "calendar"; case .post: "shippingbox.fill"
        case .personal: "person.text.rectangle.fill"; case .fussball: "soccerball"
        }
    }
}

struct HauptAnsicht: View {
    @Bindable var kern: Kern
    @Environment(\.scenePhase) private var phase
    @State private var pfad: [Bereich] = []
    @State private var code = ""
    @State private var zeigeQuellen = false

    var body: some View {
        NavigationStack(path: $pfad) {
            ScrollView {
                VStack(spacing: 14) {
                    kopf
                    // Reihenfolge: eigene (Einstellungen → Kacheln anordnen) oder automatisch je nach Kontext
                    ForEach(kachelOrdnung) { k in kachel(k) }
                    knoepfe
                }
                .glasVerbund(14)
                .padding()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Hintergrund(farbton: kern.farbton))
            .tint(kern.farbton.akzent)
            .refreshable { await kern.aktualisieren() }
            .fullScreenCover(isPresented: $kern.assistentOffen) { EinrichtungsAssistent(kern: kern) }
            .toolbar {
                // Menü (drei Striche): alle Bereiche als eigene Seiten
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        // nach Zweck geordnet: was heute ansteht · mit dem Kollegium · Dateien und Pläne · Persönliches
                        Section("Heute") {
                            Button { pfad = [.stundenplan] } label: { Label("Stundenplan", systemImage: "calendar.day.timeline.left") }
                            Button { pfad = [.vertretung] } label: { Label("Vertretung", systemImage: "arrow.triangle.swap") }
                            Button { pfad = [.mensa] } label: { Label("Speiseplan", systemImage: "fork.knife") }
                            Button { pfad = [.fussball] } label: { Label("Fußballplatz", systemImage: "soccerball") }
                        }
                        Section("Kollegium") {
                            Button { pfad = [.chat] } label: { Label("Chat", systemImage: "bubble.left.and.bubble.right.fill") }
                            Button { pfad = [.abwesend] } label: { Label("Abwesenheiten", systemImage: "person.crop.circle.badge.xmark") }
                            Button { pfad = [.stoerungen] } label: { Label("Störungen", systemImage: "wrench.and.screwdriver.fill") }
                            Button { pfad = [.aufgaben] } label: { Label("Aufgaben", systemImage: "checklist") }
                        }
                        Section("Dateien & Pläne") {
                            Button { pfad = [.wolke] } label: { Label("Wolke", systemImage: "cloud.fill") }
                            Button { pfad = [.untis] } label: { Label("Stundenpläne suchen", systemImage: "magnifyingglass") }
                            if kern.einstellungen.dashboard {
                                Button { Dashboard.oeffnen() } label: { Label("DammDashboard", systemImage: "chart.bar.xaxis") }
                            }
                        }
                        if !Marke.schule {
                            Section("Persönlich") {
                                Button { pfad = [.post] } label: { Label("Post & Pakete", systemImage: "shippingbox.fill") }
                                Button { pfad = [.personal] } label: { Label("Personaldaten", systemImage: "person.text.rectangle") }
                            }
                        }
                        Section {
                            Button { kern.einstellungenOffen = true } label: { Label("Einstellungen", systemImage: "gearshape") }
                        }
                    } label: { Label("Menü", systemImage: "line.3.horizontal") }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { kern.einstellungenOffen = true } label: { Label("Einstellungen", systemImage: "gearshape") }
                }
            }
            .navigationDestination(for: Bereich.self) { b in
                switch b {
                case .stundenplan: StundenplanWoche(kern: kern)
                case .untis: UntisSucheAnsicht(kern: kern)
                case .post: PostAnsicht(kern: kern)
                case .mensa: MensaAnsicht(kern: kern)
                case .abwesend: AbwesendAnsicht(kern: kern)
                case .stoerungen: StoerungenAnsicht(kern: kern)
                case .aufgaben: AufgabenAnsicht(kern: kern)
                case .personal: PersonaldatenAnsicht()
                case .fussball: FussballAnsicht(kern: kern)
                case .chat: ChatListe(kern: kern)
                case .wolke: WolkeAnsicht(kern: kern)
                default: VertretungAnsicht(kern: kern)
                }
            }
            .sheet(isPresented: $kern.einstellungenOffen) { NavigationStack { EinstellungenAnsicht(kern: kern) } }
            .alert("Aus Mein Tag übernehmen?", isPresented: Binding(get: { kern.importAnfrage != nil }, set: { if !$0 { kern.importAnfrage = nil } })) {
                Button("Übernehmen") { if let i = kern.importAnfrage { kern.importAnfrage = nil; Task { await kern.importieren(i) } } }
                Button("Abbrechen", role: .cancel) { kern.importAnfrage = nil }
            } message: { Text((kern.importAnfrage?.zusammenfassung ?? []).joined(separator: ", ") + ". Vorhandene Einstellungen werden ersetzt.") }
            .alert("Zwei-Faktor-Code", isPresented: Binding(get: { kern.codeHinweis != nil }, set: { if !$0 && kern.codeHinweis != nil { kern.codeEingegeben(nil) } })) {
                TextField("123456", text: $code).keyboardType(.numberPad)
                Button("Anmelden") { kern.codeEingegeben(code); code = "" }
                Button("Abbrechen", role: .cancel) { kern.codeEingegeben(nil); code = "" }
            } message: { Text(kern.codeHinweis ?? "") }
            .alert("Anmeldung über \(kern.hostFrage ?? "")?", isPresented: Binding(get: { kern.hostFrage != nil }, set: { if !$0 { kern.hostFrage = nil } })) {
                Button("Ja, erlauben") { if let h = kern.hostFrage { Task { await kern.hostErlauben(h) } } }
                Button("Abbrechen", role: .cancel) { kern.hostFrage = nil }
            } message: { Text("IServ schickt die Anmeldung weiter an \(kern.hostFrage ?? ""). Nur bestätigen, wenn das eure bekannte Anmeldeseite ist (z. B. Schuldock).") }
            .fullScreenCover(isPresented: $kern.nachtOffen) { NachtAnsicht(kern: kern, musik: kern.musik) }
            .overlay(alignment: .bottom) {
                if !kern.meldung.isEmpty {
                    Text(kern.meldung).font(.callout.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule()).padding(.bottom, 20)
                        .task(id: kern.meldung) { try? await Task.sleep(nanoseconds: 3_500_000_000); kern.meldung = "" }
                }
            }
        }
        .task { await kern.aktualisieren(); if kern.einstellungen.gehaltAuto { GehaltDienst.shared.pruefen() } }
        // Sprung aus dem Widget: Speiseplan oder Vertretung gleich öffnen
        .onChange(of: kern.bereich) { _, b in
            guard let b else { return }
            // Termine und Wetter stehen auf der Startseite, alles andere hat eine eigene Seite
            pfad = [.termine, .wetter].contains(b) ? [] : [b]
            kern.bereich = nil
        }
        .onChange(of: phase) { _, neu in
            guard neu == .active else { return }
            Task { await kern.aktualisieren() }
            if kern.einstellungen.gehaltAuto { GehaltDienst.shared.pruefen() }
            // Wolke: in der Dateien-App Geändertes hochladen
            if let n = kern.wolke?.zugang, !kern.vorschau {
                Task { if let m = await WolkeAbgleich.abgleichen(n) { kern.meldung = m } }
            }
        }
    }

    /// Sichtbare Kacheln in Reihenfolge: eigene aus den Einstellungen, sonst automatisch (in der Schule Schule zuerst)
    private var kachelOrdnung: [Kachel] {
        Startseite.ordnung(eigen: kern.einstellungen.kachelReihenfolge, aus: kern.einstellungen.kachelAus, inDerSchule: kern.kontext == .schule)
            .compactMap(Kachel.init(rawValue:)).filter(Kachel.inDieserApp)
    }

    @ViewBuilder private func kachel(_ k: Kachel) -> some View {
        let e = kern.einstellungen
        switch k {
        case .wecker: WeckerKarte(kern: kern)
        case .schule: if zeigeSchule { SchuleKarte(kern: kern, teil: .tag) { pfad = [$0] } }
        case .mensa: if e.mensa { SchuleKarte(kern: kern, teil: .mensa) { pfad = [$0] } }
        case .zahlen: if e.abwesenheiten || e.stoerungen || e.aufgaben { SchuleKarte(kern: kern, teil: .zahlen) { pfad = [$0] } }
        case .schultermine: if !kern.schulTermineBald.isEmpty { SchultermineKarte(termine: kern.schulTermineBald) }
        case .wetter: if let w = kern.wetter { WetterKarte(wetter: w) }
        case .termine: termineKarte
        case .post: if !kern.post.isEmpty { Karte(symbol: "shippingbox.fill", farbe: .blue, titel: "Post & Pakete") { Text(kern.post) } }
        case .fussball: Button { pfad = [.fussball] } label: {
                Karte(symbol: "soccerball", farbe: .green, titel: "Fußballplatz \(kern.schulTagName)") { FussballTabelle(belegung: kern.fussballHeute) }
        }.buttonStyle(.plain)
        case .personal: if PersonalZugang.vollstaendig || !PersonalAblage.dateien().isEmpty { PersonalKarte { pfad = [.personal] } }
        }
    }

    @ViewBuilder private var termineKarte: some View {
        if kern.einstellungen.termine {
            let k = Zeit.kalender
            let bis = k.date(byAdding: .day, value: kern.kontext == .schule ? 1 : 3, to: k.startOfDay(for: Date())) ?? Date()
            TermineKarte(termine: kern.termine.filter { $0.start < bis && ($0.ganztags || $0.start > Date().addingTimeInterval(-1800)) },
                         erinnerungen: kern.erinnerungen, mehrereTage: kern.kontext != .schule)
        }
    }

    /// Schul-Karte nur, wenn etwas davon da ist (Speiseplan, Zahlen, Schultermine haben eigene Kacheln)
    private var zeigeSchule: Bool {
        let e = kern.einstellungen
        return (e.vertretung && !e.vertretungLink.isEmpty) || e.obstBereit || !kern.schultagGanz.isEmpty || !kern.anfahrtText.isEmpty || !kern.mitnehmen.isEmpty
    }

    private var kopf: some View {
        let jetzt = Date()
        let h = Zeit.kalender.component(.hour, from: jetzt)
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = "EEEE, d. MMMM"
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(h < 11 ? "Guten Morgen" : h < 18 ? "Hallo" : "Guten Abend").font(.system(.largeTitle, design: .rounded).weight(.bold))
                HStack(spacing: 6) {
                    Text(f.string(from: jetzt))
                    if let frei = kern.freiHeute { Text("· \(frei.name)").foregroundStyle(kern.farbton.akzent) }
                    if kern.laedt { ProgressView().controlSize(.small) }
                }
                .font(.headline).foregroundStyle(.secondary)
                // neue Version auf GitHub: antippen lädt die passende IPA (danach in Signulous signieren)
                if let v = kern.updateNeu, let l = kern.updateLink {
                    Link(destination: l) {
                        Label("Update \(v) verfügbar", systemImage: "arrow.down.circle.fill")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5).glasKnopf(.blue, 14)
                    }
                    .accessibilityHint("Lädt die neue IPA von GitHub")
                }
                // klein und unaufdringlich: Stand der Daten, Warnsymbol, wenn eine Quelle nicht geklappt hat
                if let z = kern.zuletzt {
                    let fehler = kern.quellenFehler
                    Button { if !fehler.isEmpty { zeigeQuellen = true } } label: {
                        HStack(spacing: 4) {
                            Text("Zuletzt aktualisiert: " + (Zeit.kalender.isDateInToday(z) ? "heute" : Zeit.kalender.isDateInYesterday(z) ? "gestern" : z.formatted(.dateTime.day().month(.twoDigits))) + ", " + Zeit.uhrzeit(z) + " Uhr")
                            if !fehler.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        }.font(.caption).foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                    .alert("Nicht alles aktuell", isPresented: $zeigeQuellen) { Button("OK", role: .cancel) {} } message: {
                        Text(fehler.map { "\($0.0): \($0.1)" }.joined(separator: "\n\n"))
                    }
                }
            }
            Spacer()
            if let w = kern.wetter {
                VStack(spacing: 0) {
                    Image(systemName: Wetter.symbol(w.jetztCode ?? w.heute?.code ?? 3)).symbolRenderingMode(.multicolor).font(.system(size: 34))
                    if let j = w.jetzt { Text("\(Int(j.rounded()))°").font(.system(.title2, design: .rounded).weight(.semibold)) }
                }
            }
        }
        .padding(.top, 8)
    }

    /// Gute Nacht und Nachtmodus (Home Assistant, Weckmusik) sind nur für mich – nicht in der Schul-App
    private var knoepfe: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button { Task { await kern.briefingVorlesen() } } label: { GrosserKnopf(symbol: "sun.max.fill", titel: "Vorlesen", farbe: .orange) }
                if !Marke.schule {
                    Button { Task { await kern.guteNacht() } } label: { GrosserKnopf(symbol: "moon.stars.fill", titel: "Gute Nacht", farbe: .indigo) }
                }
            }
            if !Marke.schule {
                Button { Task { await kern.nachtVorbereiten(); kern.nachtOffen = true } } label: {
                    Label(kern.musik.quelle == .aus ? "Nachtmodus" : "Nachtmodus · \(kern.musik.anzeige)", systemImage: "bed.double.fill")
                        .font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 52)
                        .glasKnopf(.indigo, 16)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }
}

struct Hintergrund: View {
    var farbton: Farbton = Farbton.alle[0]
    @Environment(\.colorScheme) private var schema
    var body: some View {
        if farbton.systemGrund {
            // Apple-Standard: der neutrale System-Hintergrund, über den das Glas wie in Apples Apps liegt
            Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
        } else {
            LinearGradient(colors: schema == .dark ? farbton.dunkel : farbton.hell, startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        }
    }
}

struct Karte<Inhalt: View>: View {
    let symbol: String
    let farbe: Color
    let titel: String
    @ViewBuilder var inhalt: Inhalt
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26).background(farbe.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(titel).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            inhalt
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glas(22)
    }
}

struct GrosserKnopf: View {
    let symbol: String
    let titel: String
    let farbe: Color
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 26, weight: .semibold))
            Text(titel).font(.headline)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 86)
        .glasKnopf(farbe)
    }
}

struct WeckerKarte: View {
    let kern: Kern
    var body: some View {
        let w = kern.naechsterWecker
        Karte(symbol: "alarm.fill", farbe: kern.farbton.akzent, titel: Zeit.kalender.isDateInToday(w.tag) ? "Wecker heute" : "Wecker \(Zeit.wochentag(w.tag))") {
            HStack(alignment: .firstTextBaseline) {
                Text(w.minuten.map(Zeit.hhmm) ?? "frei").font(.system(size: 52, weight: .bold, design: .rounded))
                Spacer()
                if Wecker.verfuegbar {
                    Button(w.minuten == nil ? "Kein Wecker" : "Stellen") { Task { await kern.weckerStellen() } }
                        .buttonStyle(.borderedProminent).tint(kern.farbton.akzent)
                }
            }
            if !w.grund.isEmpty { Text(w.grund).font(.callout).foregroundStyle(.secondary) }
            if let s = kern.schlaf { Label("Geschlafen: \(Gesundheit.text(s))", systemImage: "bed.double.fill").font(.callout).foregroundStyle(.secondary) }
            if !kern.weckerText.isEmpty { Text(kern.weckerText).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct WetterKarte: View {
    let wetter: Wetter
    var body: some View {
        Karte(symbol: "cloud.sun.fill", farbe: .teal, titel: "Wetter") {
            HStack(spacing: 14) {
                Image(systemName: Wetter.symbol(wetter.jetztCode ?? wetter.heute?.code ?? 3)).symbolRenderingMode(.multicolor).font(.system(size: 40))
                VStack(alignment: .leading, spacing: 2) {
                    if let j = wetter.jetzt { Text("\(Int(j.rounded()))°").font(.system(size: 34, weight: .bold, design: .rounded)) }
                    if let t = wetter.heute {
                        Text("\(Int(t.min.rounded()))° bis \(Int(t.max.rounded()))° · Regen \(t.regen) %").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            Text(wetter.satz()).font(.callout)
        }
    }
}

struct TermineKarte: View {
    let termine: [Termin]
    let erinnerungen: [String]
    var mehrereTage = false
    var body: some View {
        Karte(symbol: "calendar", farbe: .red, titel: mehrereTage ? "Termine" : "Heute") {
            if termine.isEmpty && erinnerungen.isEmpty { Text("Keine Termine.").foregroundStyle(.secondary) }
            ForEach(termine.sorted { $0.start < $1.start }, id: \.self) { t in
                HStack {
                    Text(t.ganztags ? "ganztägig" : t.start.uhrzeit).font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                    Text(t.titel)
                    Spacer(minLength: 0)
                    if mehrereTage && !Zeit.kalender.isDateInToday(t.start) { Text(Tagwahl.name(t.start)).font(.caption).foregroundStyle(.secondary) }
                }
            }
            ForEach(erinnerungen, id: \.self) { e in Label(e, systemImage: "checklist").font(.callout) }
        }
    }
}

/// Schulweite Termine aus dem abonnierten Kalender – eigene Kachel, getrennt von Vertretung und eigenen Terminen
/// (vorher lila Zeilen mitten in der Schul-Karte, kaum von Vertretungen zu unterscheiden).
struct SchultermineKarte: View {
    let termine: [SchulKalender.Termin]
    var body: some View {
        Karte(symbol: "calendar.badge.clock", farbe: .indigo, titel: "Schultermine") {
            ForEach(termine) { t in
                HStack(alignment: .firstTextBaseline) {
                    Text(SchulKalender.datumText(t.datum)).font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                    Text(t.titel)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

/// Schule heute – als drei eigene, verschiebbare Kacheln: [Teil.tag] Stunden, Vertretung, Mitnehmen, Obst;
/// [Teil.mensa] Speiseplan; [Teil.zahlen] Kinder/Störungen/Aufgaben. Schultermine stehen in SchultermineKarte.
struct SchuleKarte: View {
    enum Teil { case tag, mensa, zahlen }
    let kern: Kern
    var teil: Teil = .tag
    let oeffne: (Bereich) -> Void
    @Environment(\.openURL) private var oeffneURL
    @State private var bemerkungen = false

    var body: some View {
        switch teil {
        case .tag: schultag
        case .mensa:
            Karte(symbol: "fork.knife", farbe: .orange, titel: "Speiseplan " + kern.essenTagName) {
                Button { oeffne(.mensa) } label: { mensa(kern.einstellungen) }.buttonStyle(.plain)
            }
        case .zahlen: zahlen
        }
    }

    @ViewBuilder private var schultag: some View {
        let e = kern.einstellungen
        Karte(symbol: "graduationcap.fill", farbe: .blue, titel: "Schule " + kern.schulTagName) {
            if !kern.anfahrtText.isEmpty {
                Label(kern.anfahrtText, systemImage: e.fahrtArt == "oepnv" ? "tram.fill" : e.fahrtArt == "fuss" ? "figure.walk" : "car.fill").font(.callout.weight(.medium))
            }
            // Grundlage Untis, darüber der Vertretungsplan: immer 1.–6. Stunde mit beiden Pausen in Reihenfolge;
            // ersetzte und ausgefallene Stunden durchgestrichen, Abweichungen farbig hinterlegt
            let tag = kern.schultagGanz
            if !tag.isEmpty {
                Button { oeffne(.stundenplan) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(tag, id: \.von) { b in
                            // Pausen und Hofaufsicht: Wetter genau für diese Pause (15-Minuten-Prognose)
                            StundenZeile(b: b, wetter: b.art == .pause || b.art == .aufsicht ? kern.wetter?.pause(von: b.von, bis: b.bis) : nil)
                        }
                    }
                }.buttonStyle(.plain)
            }
            if let p = kern.vertretung, !p.alleHinweise.isEmpty {
                Button { bemerkungen = true } label: {
                    Label("Alle Bemerkungen", systemImage: "text.bubble").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6).glas(12)
                }.buttonStyle(.plain)
                .sheet(isPresented: $bemerkungen) {
                    NavigationStack {
                        List(p.alleHinweise, id: \.self) { Text(Kuerzel.ersetzt($0, kern.einstellungen.kollegium)) }
                            .navigationTitle("Bemerkungen").navigationBarTitleDisplayMode(.inline)
                            .toolbar { Button("Fertig") { bemerkungen = false } }
                    }.presentationDetents([.medium, .large])
                }
            }
            if e.vertretung && !e.vertretungLink.isEmpty {
                Button { oeffne(.vertretung) } label: { VStack(alignment: .leading, spacing: 8) { vertretung(e, mitStunden: tag.isEmpty) } }.buttonStyle(.plain)
            }
            let packen = kern.mitnehmen
            if !packen.isEmpty {
                Zeile(marke: "🎒", farbe: .orange, titel: (kern.schulTagName == "heute" ? "Mitnehmen" : "\(kern.schulTagName.capitalized) mitnehmen") + ": " + packen.joined(separator: ", "), unter: nil)
            }
            if e.obstBereit && kern.obstHeute {
                Zeile(marke: "🍎", farbe: .green, titel: kern.schulTagName == "heute" ? "Heute kommt Schulobst" : "Schulobst kommt", unter: nil)
            }
        }
    }

    /// Kinder, Störungen, Aufgaben: Zahlen-Kacheln, antippen öffnet die Liste
    @ViewBuilder private var zahlen: some View {
        let e = kern.einstellungen
        VStack(alignment: .leading, spacing: 0) {
            let kacheln: [(Bereich, String, String, String, Color)] = [
                e.abwesenheiten ? { () -> (Bereich, String, String, String, Color) in
                    // morgens IServ (ohne Ausgegraute), ab Vertretungsplan „krank + außer Haus“ laut Plan
                    let z = Abwesenheiten.zahl(Abwesenheiten.amTag(kern.abwesend?.eintraege ?? [], ziel: kern.schulTag, klassen: e.klassenListe), aus: e.abwesendAus, plan: kern.vertretung, ziel: kern.schulTag)
                    let planDa = z.text.hasPrefix("krank")
                    return (.abwesend, "person.crop.circle.badge.xmark", planDa || kern.abwesend != nil ? z.zahl : (kern.abwesendFehler.isEmpty ? "…" : "!"), z.text, Color.red)
                }() : nil,
                e.stoerungen ? (.stoerungen, "wrench.and.screwdriver.fill", kern.stoerungen.map { "\($0.offen.count)" } ?? (kern.stoerungenFehler.isEmpty ? "…" : "!"), "Störungen", Color.orange) : nil,
                e.aufgaben ? (.aufgaben, "checklist", kern.aufgaben.map { "\($0.offen.count)" } ?? (kern.aufgabenFehler.isEmpty ? "…" : "!"), "Aufgaben", Color.teal) : nil,
            ].compactMap { $0 }
            if !kacheln.isEmpty {
                HStack(spacing: 8) {
                    ForEach(kacheln, id: \.0) { k in
                        Button { oeffne(k.0) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) { Image(systemName: k.1).foregroundStyle(k.4); Text(k.2).font(.title3.weight(.bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7) }
                                Text(k.3).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14).glas(22)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// [mitStunden]: Vertretungsstunden und Aufsichten einzeln zeigen (nur ohne eigenen Stundenplan – sonst stehen sie oben in der Liste)
    @ViewBuilder private func vertretung(_ e: MorgenEinstellungen, mitStunden: Bool = true) -> some View {
                if let p = kern.vertretung {
                    if p.fehlt { Hinweis(text: "Du bist als fehlend eingetragen", farbe: .red) }
                    if p.ausserHaus { Hinweis(text: "Du bist außer Haus eingetragen", farbe: .orange) }
                    if p.stunden.isEmpty && p.pausen.isEmpty && !p.fehlt {
                        Label("Keine Vertretung für dich", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.body.weight(.medium))
                    }
                    if mitStunden {
                    ForEach(p.stunden, id: \.self) { s in
                        let haus = Vertretung.haus(s.klasse, e.haeuser)
                        Zeile(marke: Int(s.stunde) != nil ? "\(s.stunde)." : String(s.stunde.prefix(4)), farbe: .blue,
                              titel: "Vertretung \(s.klasse)", unter: haus.isEmpty ? (Int(s.stunde) != nil ? "\(s.stunde). Stunde" : s.stunde) : "\(Int(s.stunde) != nil ? "\(s.stunde). Stunde" : s.stunde) · \(haus)")
                    }
                    ForEach(p.pausen, id: \.self) { a in
                        Zeile(marke: String(a.pause.prefix(1)) + ". P", farbe: .orange,
                              titel: a.reserve ? "Aufsicht (Reserve)" : "Hofaufsicht", unter: "\(a.pause) · \(a.ort)")
                    }
                    }
                    ForEach(p.hinweise, id: \.self) { h in Label { Text(Kuerzel.ersetzt(h, kern.einstellungen.kollegium)) } icon: { Image(systemName: "exclamationmark.bubble.fill") }.font(.callout).foregroundStyle(.secondary) }
                    if !p.fehlen.isEmpty { Text(AttributedString("Es fehlen: ") + Kuerzel.ersetzt(p.fehlen.joined(separator: ", "), kern.einstellungen.kollegium)).font(.caption).foregroundStyle(.secondary) }
                    if kern.einstellungen.flurfunk { FlurfunkKurz(kern: kern) }
                } else if !kern.vertretungFehler.isEmpty {
                    Label(kern.vertretungFehler, systemImage: "wifi.exclamationmark").font(.callout).foregroundStyle(.secondary)
                }
    }

    @ViewBuilder private func mensa(_ e: MorgenEinstellungen) -> some View {
        if let m = kern.mensa {
            if let f = m.frei {
                Zeile(marke: "🍽", farbe: .gray, titel: "Mensa geschlossen", unter: f.isEmpty ? nil : f)
            } else if let h = m.haupt(favoriten: e.favoriten, meiden: e.meiden, gut: e.lieblingsGerichte, schlecht: e.nichtLecker) {
                Zeile(marke: "🍽", farbe: .teal, titel: h.text, unter: (h.bestellt ? "Bestellt · " : "") + h.menue + " · Speiseplan ›")
            }
        } else if !kern.mensaFehler.isEmpty {
            Zeile(marke: "🍽", farbe: .gray, titel: "Speiseplan", unter: kern.mensaFehler)
        }
    }
}

/// Eine Zeile mit farbiger Marke links („2.“, „1. P“, 🍎)
struct Zeile: View {
    let marke: String
    let farbe: Color
    let titel: String
    let unter: String?
    var body: some View {
        HStack(spacing: 12) {
            Text(marke).font(.system(.callout, design: .rounded).weight(.bold)).foregroundStyle(farbe)
                .frame(width: 40, height: 40).background(farbe.opacity(0.15), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(titel).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                if let u = unter { Text(u).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

struct Hinweis: View {
    let text: String
    let farbe: Color
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout.weight(.semibold)).foregroundStyle(farbe)
    }
}

struct EinstellungenAnsicht: View {
    @Bindable var kern: Kern
    @Environment(\.dismiss) private var schliessen
    @State private var haeuserText = ""
    @State private var scannen = false
    @State private var dashboardCode = ""
    #if !SCHULE
    @AppStorage(Mucki.schluesselSekunden, store: MorgenAblage.defaults) private var muckiSekunden: Double = Mucki.vorgabe.timeIntervalSince1970
    #endif
    @State private var neuePerson = ""
    @Environment(\.openURL) private var oeffneURL
    private let tage = [(2, "Montag"), (3, "Dienstag"), (4, "Mittwoch"), (5, "Donnerstag"), (6, "Freitag"), (7, "Samstag"), (1, "Sonntag")]

    /// Alle Kacheln in aktueller Reihenfolge (auch ausgeschaltete) zum Verschieben und Abschalten
    private var kachelOrdnungEinstellung: [Kachel] {
        Startseite.vollstaendig(kern.einstellungen.kachelReihenfolge, inDerSchule: kern.kontext == .schule).compactMap(Kachel.init(rawValue:)).filter(Kachel.inDieserApp)
    }

    /// Schalter je Kachel: an = nicht in „kachelAus“
    private func kachelAn(_ kc: Kachel) -> Binding<Bool> {
        Binding(get: { !kern.einstellungen.kachelAus.contains(kc.rawValue) },
                set: { an in
                    kern.einstellungen.kachelAus.removeAll { $0 == kc.rawValue }
                    if !an { kern.einstellungen.kachelAus.append(kc.rawValue) }
                })
    }

    var body: some View {
        @Bindable var k = kern
        Form {
            Section {
                seite("Aussehen und Startseite", "paintbrush.fill", .pink) { aussehen }
                if !Marke.schule { seite("Wecker und Nacht", "alarm.fill", .orange) { wecker } }
                seite("Schule", "graduationcap.fill", .blue) { schule }
                seite("IServ und Edupool", "person.2.fill", .teal) { iserv }
                seite("Mitteilungen", "bell.badge.fill", .red) { mitteilungen }
                if !Marke.schule { seite("Zuhause und Unterwegs", "house.fill", .green) { zuhause } }
                seite(Marke.schule ? "Kalender" : "Kalender, Watch, Personaldaten", "ellipsis.circle.fill", .gray) { weiteres }
            }
            Section {
                Button {
                    schliessen()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { kern.assistentOffen = true }
                } label: { Label("Einrichtungs-Assistent starten", systemImage: "wand.and.stars") }
            }
            Section("Über") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                Link("Quellcode auf GitHub", destination: URL(string: "https://github.com/Teyro/Guten-Morgen-App")!)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Hintergrund(farbton: kern.farbton))
        .onAppear { haeuserText = Vertretung.text(haeuser: kern.einstellungen.haeuser) }
        .navigationTitle("Einstellungen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { schliessen(); Task { await kern.aktualisieren() } } } }
    }

    /// Eine Unterseite wie in den iOS-Einstellungen: farbiges Symbol, Titel, eigene Liste
    private func seite<V: View>(_ titel: String, _ symbol: String, _ farbe: Color, @ViewBuilder inhalt: () -> V) -> some View {
        NavigationLink {
            Form { inhalt() }
                .scrollContentBackground(.hidden)
                .background(Hintergrund(farbton: kern.farbton))
                .navigationTitle(titel)
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            Label {
                Text(titel)
            } icon: {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 29, height: 29).background(farbe.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }

    @ViewBuilder private var aussehen: some View {
        @Bindable var k = kern
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(Farbton.alle) { f in
                            Button { k.einstellungen.farbton = f.id } label: {
                                VStack(spacing: 6) {
                                    // Liquid Glass: Vorschau im System-Hintergrund statt Farbverlauf
                                    Rectangle().fill(f.systemGrund ? AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)) : AnyShapeStyle(LinearGradient(colors: f.widget, startPoint: .top, endPoint: .bottom)))
                                        .frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(f.id == kern.einstellungen.farbton ? Color.primary : Color.secondary.opacity(f.systemGrund ? 0.3 : 0), lineWidth: f.id == kern.einstellungen.farbton ? 3 : 1))
                                        .overlay { if f.id == kern.einstellungen.farbton { Image(systemName: "checkmark").font(.headline.weight(.bold)).foregroundStyle(f.systemGrund ? Color.primary : .white) } }
                                    Text(f.name).font(.caption).foregroundStyle(.primary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical, 6)
                }
            } header: { Text("Farbe des Widgets") } footer: { Text("Die App selbst hat immer die Standardfarben von iOS. Der Farbton hier gilt für das Widget, die Uhr und die Live-Aktivität.") }

            Section {
                ForEach(kachelOrdnungEinstellung) { kc in
                    Toggle(isOn: kachelAn(kc)) { Label(kc.name, systemImage: kc.symbol) }
                }
                    .onMove { from, to in
                        var arr = kachelOrdnungEinstellung.map(\.rawValue)
                        arr.move(fromOffsets: from, toOffset: to)
                        k.einstellungen.kachelReihenfolge = arr
                    }
                if !kern.einstellungen.kachelReihenfolge.isEmpty {
                    Button("Automatische Reihenfolge") { k.einstellungen.kachelReihenfolge = [] }
                }
            } header: { HStack { Text("Startseite"); Spacer(); EditButton() } } footer: { Text("Schalter: Kachel zeigen oder ausblenden. „Bearbeiten“, dann ziehen zum Verschieben. „Automatisch“: in der Schule steht die Schule oben, zu Hause und am Wochenende Termine und Post. Kacheln ohne Inhalt (z. B. keine Schultermine) erscheinen von selbst nicht.") }

            #if !SCHULE
            Section {
                DatePicker("Seit", selection: Binding(get: { Date(timeIntervalSince1970: muckiSekunden) }, set: { muckiSekunden = $0.timeIntervalSince1970; WidgetCenter.shared.reloadTimelines(ofKind: Mucki.kind) }), displayedComponents: [.date, .hourAndMinute])
                    .environment(\.timeZone, Mucki.kalender.timeZone)
                MuckiAnsicht(seit: Date(timeIntervalSince1970: muckiSekunden), jetzt: Date(), familieVorgabe: .systemMedium)
                    .padding(16).frame(height: 158)
                    .background(MuckiGrund()).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } header: { Text("Mucki + Mucki") } footer: { Text("Widget für Home- und Sperrbildschirm: lange auf den Bildschirm drücken → Bearbeiten → Widget hinzufügen → GutenMorgen → „Mucki + Mucki“.") }
            #endif

            Section {
                Button("Widget verbinden") { Task { await kern.widgetUebergeben(erzwingen: true) } }
            } header: { Text("Widget") } footer: { Text("Gibt dem Widget Einstellungen und Zugang (kurz erscheint eine Live-Aktivität). Passiert beim Öffnen der App auch von selbst.") }
    }

    @ViewBuilder private var wecker: some View {
        @Bindable var k = kern
            Section {
                ForEach(tage, id: \.0) { t in
                    HStack {
                        Text(t.1)
                        Spacer()
                        TextField("aus", text: Binding(get: { kern.einstellungen.weckzeiten[t.0] ?? "" }, set: { kern.einstellungen.weckzeiten[t.0] = $0 }))
                            .multilineTextAlignment(.trailing).frame(width: 80).keyboardType(.numbersAndPunctuation)
                    }
                }
                Stepper("Vor dem ersten Termin: \(kern.einstellungen.vorlauf) min", value: $k.einstellungen.vorlauf, in: 15...180, step: 5)
                HStack { Text("Frühestens"); Spacer(); TextField("05:00", text: $k.einstellungen.fruehestens).multilineTextAlignment(.trailing).frame(width: 80) }
                Toggle("In den Ferien kein Wecker", isOn: $k.einstellungen.ferienFrei)
                Toggle("An Feiertagen kein Wecker", isOn: $k.einstellungen.feiertagFrei)
                Toggle("Wecker automatisch stellen", isOn: $k.einstellungen.weckerAutomatisch)
                Stepper(kern.einstellungen.glaetteFrueher == 0 ? "Bei Glätte/Schnee: nicht früher" : "Bei Glätte/Schnee: \(kern.einstellungen.glaetteFrueher) min früher",
                        value: $k.einstellungen.glaetteFrueher, in: 0...60, step: 5)
                Picker("Bundesland", selection: $k.einstellungen.bundesland) {
                    ForEach(["BW", "BY", "BE", "BB", "HB", "HH", "HE", "MV", "NI", "NW", "RP", "SL", "SN", "ST", "SH", "TH"], id: \.self) { Text($0) }
                }
            } header: { Text("Wecker") } footer: { Text("Uhrzeit je Tag (z. B. 06:15), leer = kein Wecker. Steht früh ein Termin im Kalender, weckt die App rechtzeitig vorher.") }

            WeckmusikAbschnitt(musik: kern.musik)

            Section("Wetter") {
                TextField("Ort", text: $k.einstellungen.ortName)
                HStack {
                    TextField("Breite", value: $k.einstellungen.lat, format: .number.precision(.fractionLength(4))).keyboardType(.decimalPad)
                    TextField("Länge", value: $k.einstellungen.lon, format: .number.precision(.fractionLength(4))).keyboardType(.decimalPad)
                }
            }

            Section {
                TextField("Nachtlampe, z. B. light.kinderzimmer", text: $k.einstellungen.nachtlampe).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !kern.einstellungen.nachtlampe.isEmpty {
                    Stepper("Helligkeit \(kern.einstellungen.nachtlampeHelligkeit) %", value: $k.einstellungen.nachtlampeHelligkeit, in: 1...100, step: 5)
                }
                TextField(kern.einstellungen.nachtGeschichteKurzbefehl ? "Name des Kurzbefehls" : "Spotify-Link (Playlist/Album)", text: $k.einstellungen.nachtGeschichte).textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Geschichte über einen Kurzbefehl starten", isOn: $k.einstellungen.nachtGeschichteKurzbefehl)
            } header: { Text("Gute Nacht") } footer: { Text("„Gute Nacht“ schaltet zuerst deine Aktionen oben (z. B. alle Lichter aus), lässt dann die Nachtlampe gedimmt an und spielt die Geschichte. Ein Spotify-Link öffnet die Playlist in Spotify (Zufallswiedergabe dort einschalten, dann kommt jedes Mal eine andere Folge). Für „30 Minuten, dann aus“ einen Kurzbefehl anlegen, der die Folge startet und einen 30-Minuten-Timer stellt, und hier dessen Namen eintragen.") }

            Section {
                Toggle("Schlaf aus Apple Health", isOn: $k.einstellungen.gesundheit)
                    .onChange(of: kern.einstellungen.gesundheit) { _, an in if an { Task { _ = await Gesundheit.erlauben(); await kern.aktualisieren() } } }
            } header: { Text("Apple Health") } footer: { Text("Zeigt morgens, wie lange du geschlafen hast, und trägt den Nachtmodus als Schlaf („im Bett“) in Health ein.") }
    }

    @ViewBuilder private var schule: some View {
        @Bindable var k = kern
            Section {
                Toggle("Vertretungsplan", isOn: $k.einstellungen.vertretung)
                TextField("Freigabe-Link (https://…/s/…)", text: $k.einstellungen.vertretungLink).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Freigabe-Passwort (falls gesetzt)", text: $k.freigabePasswort)
                TextField("Kürzel im Vertretungsplan, z. B. Sta", text: $k.einstellungen.kuerzel).textInputAutocapitalization(.never)
                TextField("Kürzel in Untis, falls anders", text: $k.einstellungen.untisKuerzel).textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Mitteilung, sobald der neue Plan da ist", isOn: $k.einstellungen.vertretungDa)
                    .onChange(of: kern.einstellungen.vertretungDa) { _, an in if an { Task { _ = await Melder.erlauben() } } }
                Toggle("Mitteilung, wenn mich der Plan betrifft", isOn: $k.einstellungen.vertretungMelden)
                    .onChange(of: kern.einstellungen.vertretungMelden) { _, an in if an { Task { _ = await Melder.erlauben() } } }
                if kern.einstellungen.vertretungDa || kern.einstellungen.vertretungMelden {
                    Toggle("Als dringend melden (auch im Fokus)", isOn: $k.einstellungen.vertretungDringend)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Häuser der Klassen").font(.subheadline)
                    TextEditor(text: $haeuserText).frame(minHeight: 80).font(.callout.monospaced()).textInputAutocapitalization(.never)
                        .onChange(of: haeuserText) { _, neu in k.einstellungen.haeuser = Vertretung.haeuser(text: neu) }
                }
                NavigationLink { KuerzelTabelle(kern: kern) } label: {
                    LabeledContent("Kürzel-Tabelle", value: kern.einstellungen.kollegium.isEmpty ? "leer" : "\(kern.einstellungen.kollegium.count) Namen")
                }
            } header: { Text("Vertretung") } footer: { Text("Cloud-Ordner mit dem Vertretungsplan (Word-Dateien). Gelesen wird nur, was für dein Kürzel drinsteht – Stunden, Hofaufsicht und Hinweise. Häuser je Zeile, z. B. „Haus 1: 1a, 1b, 2a“: dann steht dabei, wohin du musst. „Neuer Plan da“ prüft im Hintergrund etwa alle 30 Minuten, morgens alle 5. „Dringend“ kommt auch im Fokus und in der Zusammenfassung sofort durch.") }

            Section {
                NavigationLink {
                    StundenplanAnsicht(kern: kern)
                } label: {
                    LabeledContent("Mein Stundenplan", value: kern.einstellungen.unterricht.isEmpty ? "leer" : "\(kern.einstellungen.unterricht.count) Stunden")
                }
                Toggle("5 Minuten vor einer Hofaufsicht erinnern", isOn: $k.einstellungen.aufsichtErinnern)
                Toggle("Morgen mitnehmen (Sportzeug, Regenjacke …)", isOn: $k.einstellungen.mitnehmen)
                Toggle("Live-Aktivität im Schulalltag", isOn: $k.einstellungen.schulAktivitaet)
            } header: { Text("Schultag") } footer: { Text("Deine Stunden stehen im Briefing, im Widget „Schultag“ und – als Live-Aktivität – auf dem Sperrbildschirm, in der Dynamic Island und auf der Apple Watch: was gerade läuft, wie lange noch, was danach kommt. Vertretungen und Aufsichten aus dem Vertretungsplan kommen von selbst dazu.") }

            Section {
                LabeledContent("Server") { TextField("https://…", text: $k.einstellungen.nextcloudServer).multilineTextAlignment(.trailing).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() }
                LabeledContent("Benutzer") { TextField("Benutzer", text: $k.einstellungen.nextcloudBenutzer).textContentType(.username).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled() }
                SecureField("App-Passwort", text: $k.nextcloudPasswort).textContentType(.password)
            } header: { Text("Nextcloud der Schule") } footer: { Text("Kommt mit dem Schul-Code im Einrichtungs-Assistenten von selbst. Ohne eigenen Untis-Zugang holt die App deinen Stundenplan aus der Untis-Sicherung dort – eine Übergangslösung, die später abgeschaltet wird; ein eigener Untis-Zugang wird empfohlen und hat immer Vorrang.") }

            Section {
                WolkeAnmelden(kern: kern)
            } header: { Text("Meine Wolke") } footer: { Text("Deine eigenen Dateien in der Nextcloud der Schule (\(kern.wolkeServer.isEmpty ? "cloudfiles.…schuldock.de" : kern.wolkeServer)). Angemeldet wird einmal mit deinem IServ-Benutzer und -Passwort; die App bekommt ein eigenes App-Passwort, das du in der Nextcloud unter „Geräte & Sitzungen“ jederzeit widerrufen kannst.") }

            Section {
                Toggle("WebUntis verbinden", isOn: $k.einstellungen.untisAn)
                if kern.einstellungen.untisAn {
                    if QRScanner.verfuegbar { Button { scannen = true } label: { Label("QR-Code „Untis Mobile“ scannen", systemImage: "qrcode.viewfinder") } }
                    LabeledContent("Url") { TextField("hh5586.webuntis.com", text: $k.einstellungen.untisLink).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL) }
                    LabeledContent("Schule") { TextField("hh5586", text: $k.einstellungen.untisSchule).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    LabeledContent("Benutzer") { TextField("Sta", text: $k.einstellungen.untisBenutzer).textContentType(.username).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    LabeledContent("Schlüssel") { SecureField("aus „Untis Mobile“", text: $k.untisSchluessel).multilineTextAlignment(.trailing).textInputAutocapitalization(.characters).autocorrectionDisabled() }
                    SecureField("Passwort (nur ohne zweiten Faktor)", text: $k.untisPasswort).textContentType(.password)
                    Toggle("Als „Mein Stundenplan“ übernehmen", isOn: $k.einstellungen.untisUebernehmen)
                    SecureField("Schul-Ordner-Passwort (Untis-Sicherung)", text: $k.schulOrdnerPasswort)
                    Button("Jetzt laden") { Task { await kern.untisLaden(erzwingen: true); kern.meldung = kern.untisFehler.isEmpty ? "Stundenplan aus WebUntis geladen" : kern.untisFehler } }
                    if !kern.untisFehler.isEmpty { Text(kern.untisFehler).font(.footnote).foregroundStyle(.orange) }
                    if !Marke.schule {
                        LabeledContent("Untis-Sicherung", value: "Mo–Fr 5–7 Uhr")
                        if !kern.untisSicherungMeldung.isEmpty { Text(kern.untisSicherungMeldung).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            } header: { Text("WebUntis") } footer: { Text("In WebUntis auf deinen Namen → Freigaben → „Zugriff über Untis Mobile“ → Anzeigen. Unter dem QR-Code stehen Url, Schule, Benutzer und Schlüssel – hier abtippen (oder den QR-Code von einem anderen Bildschirm scannen). Damit meldet sich die App wie die Untis-App an, auch mit zweitem Faktor, und braucht dein Passwort nicht. Geladen werden deine Stunden und die Pläne deiner Klassen. Von Hand Eingetragenes in „Mein Stundenplan“ bleibt – Untis füllt nur freie Stunden. Fällt WebUntis aus, nimmt die App die tägliche Untis-Sicherung aus dem Schul-Ordner (dafür das Passwort des Schul-Ordners eintragen).") }
            .sheet(isPresented: $scannen) {
                QRScanner { text in
                    scannen = false
                    if let q = Untis.qr(text) {
                        k.einstellungen.untisLink = q.basis.replacingOccurrences(of: "https://", with: "")
                        k.einstellungen.untisSchule = q.schule
                        k.einstellungen.untisBenutzer = q.benutzer
                        k.untisSchluessel = q.schluessel
                        k.einstellungen.untisAn = true
                        Task { await kern.untisLaden(erzwingen: true); kern.meldung = kern.untisFehler.isEmpty ? "WebUntis verbunden" : kern.untisFehler }
                    } else { kern.meldung = "Das ist kein „Untis Mobile“-QR-Code." }
                }
                .ignoresSafeArea()
            }

            Section {
                TextField("Schulkalender (ICS- oder webcal-Link)", text: $k.einstellungen.schulKalender).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            } header: { Text("Schultermine") } footer: { Text("Öffentlicher Kalender der Schule (z. B. aus IServ „Abonnieren“). Die kommenden Termine stehen dann in der Schul-Übersicht.") }

            Section {
                TextField("Fußball-Kalender (ICS-Link)", text: $k.einstellungen.fussballKalender).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            } header: { Text("Fußballplatz") } footer: { Text("Termine wie „2. Pause Jahrgang 4 bunt Mädchen“ oder „Fußball fällt aus“. Ohne Kalender (oder an Tagen ohne Eintrag) gilt der Aushang.") }

            Section {
                Toggle("Speiseplan zeigen", isOn: $k.einstellungen.mensa)
                if kern.einstellungen.mensa {
                    TextField("Adresse des Kantinen-Portals (https://…)", text: $k.einstellungen.mensaAdresse).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    TextField("Benutzername", text: $k.einstellungen.mensaBenutzer).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Passwort", text: $k.mensaPasswort).textContentType(.password)
                }
            } header: { Text("Mensa") } footer: { Text("Das Essen des Tages aus dem Kantinen-Portal (PCA) – dieselben Zugangsdaten wie im Browser. Bestellte Gerichte stehen vorne.") }

            Section {
                Toggle("Schulobst-Tage zeigen", isOn: $k.einstellungen.obst)
                if kern.einstellungen.obst {
                    TextField("Kalender-Link (…/calendar.ics)", text: $k.einstellungen.obstKalender).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                }
            } header: { Text("Schulobst") } footer: { Text("Öffentlicher IServ-Kalender mit den Liefertagen (Kalender → Teilen → öffentlicher Link).") }

            Section {
                if kern.einstellungen.dashboard {
                    Toggle("Dashboard in der App", isOn: $k.einstellungen.dashboard)
                    Button { Dashboard.oeffnen() } label: { Label("Dashboard öffnen", systemImage: "chart.bar.xaxis") }
                } else {
                    SecureField("Schulcode", text: $dashboardCode).keyboardType(.numberPad)
                    Button("Freischalten") {
                        if Dashboard.codeStimmt(dashboardCode) { k.einstellungen.dashboard = true; dashboardCode = "" } else { kern.meldung = "Falscher Schulcode" }
                    }.disabled(dashboardCode.isEmpty)
                }
            } header: { Text("DammDashboard") } footer: { Text("Statistik und App-Sperren der Boards. Steht dann im Menü unter „Dateien & Pläne“. Angemeldet wird im Dashboard selbst – mit Benutzer und Passwort oder Passkey.") }

            Section {
                Text("1. iPhone-Einstellungen → Fokus → „+“ → Eigener Fokus „Schule“.\n2. Dort „Zeitplan hinzufügen“ → Ort → Schule: dann schaltet iOS den Fokus an, sobald du dort bist.\n3. Unten bei „Fokus-Filter“ → Guten Morgen → „Schul-Infos zuerst“ einschalten.").font(.footnote)
                Button("iPhone-Einstellungen öffnen") { if let u = URL(string: UIApplication.openSettingsURLString) { oeffneURL(u) } }
            } header: { Text("Fokus „Schule“") } footer: { Text("Den Fokus selbst darf eine App nicht einschalten – iOS macht das aber zuverlässig nach Ort. Guten Morgen zeigt im Fokus die Schul-Infos zuerst.") }
    }

    @ViewBuilder private var iserv: some View {
        @Bindable var k = kern
            Section {
                Toggle("Abwesenheiten", isOn: $k.einstellungen.abwesenheiten)
                Toggle("Störungsmeldungen", isOn: $k.einstellungen.stoerungen)
                if kern.einstellungen.abwesenheiten || kern.einstellungen.stoerungen {
                    TextField("IServ-Adresse, z. B. schule.de", text: $k.einstellungen.iservServer).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    TextField("Benutzername", text: $k.einstellungen.iservBenutzer).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Passwort", text: $k.iservPasswort).textContentType(.password)
                    SecureField("2FA-Schlüssel (optional)", text: $k.totpGeheim)
                    TextField("Ich bin (Name in Kommentaren, leer = automatisch)", text: $k.einstellungen.ichName).autocorrectionDisabled()
                    if kern.einstellungen.abwesenheiten {
                        TextField("Nur Klassen, z. B. 2a, 2b (leer = alle)", text: $k.einstellungen.abwesendKlassen).textInputAutocapitalization(.never)
                        Toggle("Sichtschutz im Widget (nur Vorname + Initiale)", isOn: $k.einstellungen.sichtschutz)
                    }
                    if !kern.einstellungen.iservHosts.isEmpty { LabeledContent("Bestätigte Anmeldeseiten", value: kern.einstellungen.iservHosts.joined(separator: ", ")) }
                    Button("Neu suchen (Module erkunden)") { k.einstellungen.abwesendQuelle = nil; k.einstellungen.stoerungQuelle = nil; Task { await kern.moduleLaden(erzwingen: true) } }
                }
            } header: { Text("IServ") } footer: { Text("Wie in den Skripten Abwesenheiten und Störungen. Mit 2FA-Schlüssel (Text unter dem QR-Code beim Einrichten der Zwei-Faktor-Anmeldung) erzeugt die App die Codes selbst – sonst fragt sie danach, und das Widget zeigt nur den letzten Stand. Achtung: Passwort und zweiter Faktor liegen dann auf demselben Gerät. Abwesenheiten werden nur angezeigt, nicht ausgewertet.") }

            Section {
                if kern.edupoolCode != nil {
                    Button("Freigabeseite wieder öffnen (Code \(kern.edupoolCode!))") { if let u = kern.edupoolSeite { SafariSeite.zeigen(u) } }
                    Button("Abbrechen", role: .cancel) { kern.edupoolCode = nil }
                } else if kern.edupoolToken.isEmpty {
                    Button("Mit Edupool Boards verbinden") { Task { await kern.edupoolVerbinden { u in Task { @MainActor in SafariSeite.zeigen(u) } } } }
                } else {
                    Toggle("Aufgaben zeigen", isOn: $k.einstellungen.aufgaben)
                    FarbWahl(farbe: $k.einstellungen.aufgabenFarbe, farben: kern.aufgaben?.farben ?? [])
                    Button("Neu verbinden") { Task { await kern.edupoolVerbinden { u in Task { @MainActor in SafariSeite.zeigen(u) } } } }
                    Button("Verbindung trennen", role: .destructive) { k.edupoolToken = ""; k.aufgaben = nil; k.einstellungen.aufgaben = false }
                }
            } header: { Text("Edupool-Aufgaben") } footer: { Text("Verbinden öffnet die Freigabeseite von Edupool Boards in der App, der Code ist schon eingetragen: anmelden, „Lesen“ anhaken – zum Antworten auf Karten auch „erstellen, ändern“ –, Laufzeit wählen (bis 90 Tage), bestätigen und die Seite schließen. Dein Passwort sieht die App nie.") }
            Section {
                Toggle("Chat-Blasen in diesen Farben", isOn: $k.einstellungen.chatFarben)
                ForEach(kern.farbenPersonen.keys.sorted(), id: \.self) { name in
                    ColorPicker(name, selection: Binding(get: { FarbWahl.farbe(kern.farbenPersonen[name] ?? "") },
                                                         set: { k.einstellungen.eigeneFarben[name] = FarbWahl.hex($0) }), supportsOpacity: false)
                }
                HStack {
                    TextField("Name wie im Chat, z. B. Vivi", text: $neuePerson).textInputAutocapitalization(.words)
                    Button("Hinzufügen") { k.einstellungen.eigeneFarben[neuePerson.trimmingCharacters(in: .whitespaces)] = "#8f9bd6"; neuePerson = "" }
                        .disabled(neuePerson.trimmingCharacters(in: .whitespaces).count < 3)
                }
                if !kern.einstellungen.eigeneFarben.isEmpty { Button("Eigene Farben zurücksetzen", role: .destructive) { k.einstellungen.eigeneFarben = [:] } }
            } header: { Text("Farben der Personen") } footer: { Text("Kommen aus dem Edupool-Board „Medien“ (Karte je Person). Gilt für den Störungs-Chat und den Chat – der Name wird nach Vorname (+ Anfang des Nachnamens) zugeordnet, „Viviane Haist“ → „Vivi“.") }

            Section {
                TextField("Name des Skripts", text: $k.einstellungen.meinTagSkript).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !kern.einstellungen.kollegium.isEmpty { LabeledContent("Kollegium", value: "\(kern.einstellungen.kollegium.count) Namen") }
            } header: { Text("Mein Tag (Scriptable)") } footer: { Text("Abwesenheiten, Störungen und Aufgaben öffnen sich in Mein Tag. Übernehmen: in Scriptable Mein Tag öffnen → Menü → „An Guten Morgen übergeben“ – dann kommen Kürzel, Ordner, Häuser, Kollegium und Kantine (mit Passwort) herüber.") }
    }

    @ViewBuilder private var mitteilungen: some View {
        @Bindable var k = kern
            Section {
                Toggle("Mitteilungen bei neuen Störungen und Aufgaben", isOn: $k.einstellungen.mitteilungen)
                    .onChange(of: kern.einstellungen.mitteilungen) { _, an in if an { Task { _ = await Melder.erlauben(); await kern.widgetUebergeben(erzwingen: true) } } }
            } header: { Text("Mitteilungen") } footer: { Text("Geprüft wird, wenn sich das Widget aktualisiert (mehrmals am Tag, morgens alle 10 Minuten) – dafür muss das Widget auf dem Home-Bildschirm liegen.") }
            Section {
                Toggle("App sperren", isOn: $k.einstellungen.appSperre)
            } header: { Text("Sicherheit") } footer: { Text("Beim Öffnen fragt das iPhone nach Face ID, Touch ID oder dem Code. Passwörter in den Zugangsfeldern schlägt der iCloud-Schlüsselbund bzw. dein Passwortmanager vor. Nextcloud und das DammDashboard melden sich in Safari an – dort gehen Passkeys.") }
            Section {
                Toggle("Neue Chat-Nachrichten", isOn: $k.einstellungen.chatMelden)
                    .onChange(of: kern.einstellungen.chatMelden) { _, an in if an { Task { _ = await Melder.erlauben() } } }
                if kern.einstellungen.chatMelden {
                    HStack { Text("Zusammenfassung zu Hause um"); Spacer(); TextField("18:00", text: $k.einstellungen.chatZusammenfassung).multilineTextAlignment(.trailing).frame(width: 80) }
                }
            } header: { Text("Chat") } footer: { Text("In der Schule und unterwegs kommt jede Nachricht sofort. Zu Hause ist Ruhe – dann kommt abends eine Zusammenfassung. \(Marke.schule ? "Ohne Standort zählt Schultag 6–17 Uhr als Arbeit, sonst als zu Hause." : "„Zu Hause“ = gespeicherter Ort (Zuhause und Unterwegs → Orte); ohne Standort zählt Schultag 6–17 Uhr als Arbeit.") Der Chat muss einmal geöffnet worden sein.") }
            Section {
                Toggle("Flurfunk für den Vertretungsplan nutzen", isOn: $k.einstellungen.flurfunk)
                if kern.einstellungen.flurfunk {
                    HStack { Text("Chat"); Spacer(); TextField("Flurfunk", text: $k.einstellungen.flurfunkRaum).multilineTextAlignment(.trailing).autocorrectionDisabled() }
                    HStack { Text("Vertretungsplanung"); Spacer(); TextField("Yvonne, Louise, Sonja", text: $k.einstellungen.flurfunkPlaner).multilineTextAlignment(.trailing).autocorrectionDisabled() }
                    NavigationLink { FlurfunkAuswertungAnsicht(kern: kern) } label: { Label("Letzte Wochen auswerten", systemImage: "wand.and.stars") }
                }
            } header: { Text("Flurfunk · experimentell") } footer: { Text("Liest morgens den Flurfunk-Chat mit: Krankmeldungen, „Wer kann …?“, wer übernimmt und das Foto des Plans stehen dann im Vertretungsplan unter „Flurfunk heute“ – was dich (Kürzel, Name, deine Klassen) betrifft, steht oben. Bleibt alles auf dem Gerät.") }
    }

    @ViewBuilder private var zuhause: some View {
        @Bindable var k = kern
            Section {
                TextField("https://homeassistant.local:8123", text: $k.einstellungen.haAdresse).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("Langlebiges Zugriffstoken", text: $k.token)
                Toggle("Post und Pakete vorlesen", isOn: $k.einstellungen.post)
                ForEach($k.einstellungen.nacht) { $a in
                    VStack(alignment: .leading) {
                        TextField("Name", text: $a.name)
                        HStack { TextField("light.turn_off", text: $a.dienst); TextField("all", text: $a.ziel) }.font(.caption).textInputAutocapitalization(.never)
                    }
                }
                .onDelete { k.einstellungen.nacht.remove(atOffsets: $0) }
                Button("Aktion für „Gute Nacht“ hinzufügen") { k.einstellungen.nacht.append(HAAktion(name: "Neue Aktion", dienst: "light.turn_off", ziel: "all")) }
            } header: { Text("Home Assistant") } footer: { Text("Token: in Home Assistant unten links auf deinen Namen → Sicherheit → Langlebige Zugriffstoken. Post kommt aus der Integration „Briefankündigung“.") }

            Section {
                ForEach($k.einstellungen.routine) { $s in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Name, z. B. Bad heizen", text: $s.name)
                        HStack { TextField("script.turn_on", text: $s.dienst); TextField("script.bad_heizen", text: $s.ziel) }.font(.caption).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Stepper(s.minuten < 0 ? "\(-s.minuten) min vor dem Wecker" : s.minuten == 0 ? "beim Wecken" : "\(s.minuten) min nach dem Wecker", value: $s.minuten, in: -120...60, step: 5)
                        if s.dienst == "light.turn_on" {
                            Stepper(s.langsam == 0 ? "Licht sofort an" : "Licht langsam heller: \(s.langsam / 60) min", value: $s.langsam, in: 0...1800, step: 60)
                        }
                    }
                }
                .onDelete { k.einstellungen.routine.remove(atOffsets: $0) }
                Button("Schritt hinzufügen") { k.einstellungen.routine.append(RoutinenSchritt(name: "Bad heizen", dienst: "script.turn_on", ziel: "", minuten: -20)) }
                Button("Licht langsam an (Vorlage)") { k.einstellungen.routine.append(RoutinenSchritt(name: "Licht langsam an", dienst: "light.turn_on", ziel: "light.schlafzimmer", minuten: -10, langsam: 600)) }
                Button(kern.einstellungen.routine.isEmpty ? "Morgenroutine aus Home Assistant entfernen" : "In Home Assistant einrichten") { Task { await kern.routineEinrichten() } }
                if !kern.routineMeldung.isEmpty { Text(kern.routineMeldung).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("Morgenroutine (Home Assistant)") } footer: { Text("Die App legt in Home Assistant die Automation „Guten Morgen – Morgenroutine“ an und meldet die Weckzeit als sensor.guten_morgen_wecker. Home Assistant führt die Schritte dann selbst aus – auch wenn das iPhone schläft. Nach Änderungen hier noch einmal „einrichten“ tippen. Braucht einen Zugang mit Admin-Rechten.") }

            Section {
                Toggle("Unterwegs anders schlafen gehen", isOn: $k.einstellungen.unterwegsAn)
                if kern.einstellungen.unterwegsAn {
                    Stepper("Unterwegs ab \(kern.einstellungen.zuhauseRadius) m von Zuhause", value: $k.einstellungen.zuhauseRadius, in: 300...20000, step: 100)
                    ForEach($k.einstellungen.unterwegsAktionen) { $a in
                        VStack(alignment: .leading) {
                            TextField("Name", text: $a.name)
                            HStack { TextField("script.turn_on", text: $a.dienst); TextField("script.urlaubsmodus", text: $a.ziel) }.font(.caption).textInputAutocapitalization(.never)
                        }
                    }
                    .onDelete { k.einstellungen.unterwegsAktionen.remove(atOffsets: $0) }
                    Button("Aktion für unterwegs hinzufügen") { k.einstellungen.unterwegsAktionen.append(HAAktion(name: "Urlaubsmodus", dienst: "script.turn_on", ziel: "")) }
                    if kern.einstellungen.zuhauseOrt == nil { Text("Bitte unten bei „Orte“ Zuhause speichern.").font(.footnote).foregroundStyle(.orange) }
                    if kern.unterwegs { Label("Gerade unterwegs", systemImage: "car.fill").foregroundStyle(.orange) }
                }
            } header: { Text("Unterwegs") } footer: { Text("Bist du weiter als die eingestellte Entfernung von Zuhause weg (z. B. bei Verwandten), macht „Gute Nacht“ nicht „Alle Lichter aus“, sondern startet diese Aktionen – etwa deine Urlaubs-Automation. Die Morgenroutine zu Hause läuft dann nicht. Der Wecker klingelt wie immer.") }

            Section {
                Toggle("Fahrzeit berücksichtigen", isOn: $k.einstellungen.fahrt)
                if kern.einstellungen.fahrt {
                    Picker("Unterwegs", selection: $k.einstellungen.fahrtArt) {
                        Text("Auto").tag("auto"); Text("Bus und Bahn").tag("oepnv"); Text("zu Fuß").tag("fuss")
                    }
                    Stepper("Fertigmachen: \(kern.einstellungen.fertig) min", value: $k.einstellungen.fertig, in: 10...120, step: 5)
                    Stepper("Vor der ersten Stunde da: \(kern.einstellungen.puffer) min", value: $k.einstellungen.puffer, in: 0...60, step: 5)
                    if kern.einstellungen.schulOrt == nil { Text("Bitte unten bei „Orte“ die Schule speichern.").font(.footnote).foregroundStyle(.orange) }
                    if let f = kern.fahrt { LabeledContent("Zuletzt berechnet", value: "\(f.minuten) min") }
                }
            } header: { Text("Anfahrt") } footer: { Text("Rechnet über Apple Karten, wie lange du zur ersten Stunde brauchst (Auto mit Verkehrsprognose, Bus und Bahn nach Fahrplan). Wird es mit der normalen Weckzeit knapp, klingelt der Wecker früher; morgens sagt das Briefing, wann du losfahren musst. Start ist „Zuhause“ (sonst der aktuelle Ort).") }

            Section {
                LabeledContent("Schule", value: kern.einstellungen.schulOrt == nil ? "nicht gesetzt" : "gespeichert")
                Button("Aktueller Standort ist die Schule") { Task { await kern.ortMerken(schule: true) } }
                LabeledContent("Zuhause", value: kern.einstellungen.zuhauseOrt == nil ? "nicht gesetzt" : "gespeichert")
                Button("Aktueller Standort ist Zuhause") { Task { await kern.ortMerken(schule: false) } }
                if kern.einstellungen.schulOrt != nil || kern.einstellungen.zuhauseOrt != nil {
                    Button("Orte vergessen", role: .destructive) { k.einstellungen.schulOrt = nil; k.einstellungen.zuhauseOrt = nil }
                }
            } header: { Text("Orte") } footer: { Text("In der Schule stehen Vertretung, Aufsicht und Mensa oben, zu Hause und am Wochenende Termine und Post & Pakete. Ohne Orte entscheidet die Uhrzeit. Fürs Widget: Ortungsdienste → Guten Morgen → „Beim Verwenden der App oder von Widgets“.") }
    }

    @ViewBuilder private var weiteres: some View {
        @Bindable var k = kern
            Section("Kalender") {
                Toggle("Termine", isOn: $k.einstellungen.termine)
                Toggle("Erinnerungen", isOn: $k.einstellungen.erinnerungen)
            }

            if !Marke.schule {
            Section {
                Text("Die Apple-Watch-App steckt in der Datei „GutenMorgen-iOS-mit-Uhr“ im Release. Damit installiert, erscheint sie auf der Uhr (Watch-App auf dem iPhone → Verfügbare Apps). Sie zeigt Wecker, was gerade läuft und den Tagesablauf. Die Live-Aktivität erscheint außerdem im Smart Stack der Uhr, und der Wecker klingelt auch dort.").font(.footnote)
            } header: { Text("Apple Watch") }

            Section {
                Toggle("Abrechnung automatisch abrufen", isOn: $k.einstellungen.gehaltAuto)
                    .onChange(of: kern.einstellungen.gehaltAuto) { _, an in
                        if an {
                            Task { _ = await Melder.erlauben() }
                            // ersetzt die monatliche Erinnerung – Schalter mit aus, sonst plant das nächste Aktualisieren sie wieder ein
                            k.einstellungen.gehaltErinnern = false
                        }
                    }
                Toggle("Erinnerung an die Gehaltsabrechnung", isOn: $k.einstellungen.gehaltErinnern)
                    .onChange(of: kern.einstellungen.gehaltErinnern) { _, an in
                        if an { Task { _ = await Melder.erlauben() } }
                        GehaltErinnerung.planen(an: an, tag: kern.einstellungen.gehaltTag)
                    }
                if kern.einstellungen.gehaltErinnern {
                    Stepper("Am \(kern.einstellungen.gehaltTag). im Monat", value: $k.einstellungen.gehaltTag, in: 1...28)
                        .onChange(of: kern.einstellungen.gehaltTag) { _, _ in GehaltErinnerung.planen(an: true, tag: kern.einstellungen.gehaltTag) }
                }
            } header: { Text("Personaldaten") } footer: { Text("„Automatisch abrufen“: einmal am Tag (Mo–Fr, zufällig zwischen 11 und 15 Uhr), während die App vorne ist, meldet sie sich still im Portal an und lädt eine neue Abrechnung, falls das Portal eine zeigt. Dein Konto wird nicht laufend abgefragt. Alternativ nur eine monatliche Erinnerung.") }
            }
    }

}

struct WeckmusikAbschnitt: View {
    @Bindable var musik: Weckmusik
    @State private var mediathek = false
    @State private var datei = false

    var body: some View {
        Section {
            Picker("Weckmusik", selection: $musik.quelle) {
                Text("Weckton").tag(Weckmusik.Quelle.aus)
                Text("Apple Music").tag(Weckmusik.Quelle.apple)
                Text("Eigene Datei").tag(Weckmusik.Quelle.datei)
                Text("Spotify").tag(Weckmusik.Quelle.spotify)
                Text("Kurzbefehl").tag(Weckmusik.Quelle.kurzbefehl)
            }
            switch musik.quelle {
            case .apple:
                if !musik.titel.isEmpty { LabeledContent("Titel", value: musik.titel) }
                Button("Titel aus der Mediathek wählen …") { mediathek = true }
            case .datei:
                if !musik.titel.isEmpty { LabeledContent("Datei", value: musik.titel) }
                Button("Musikdatei wählen …") { datei = true }
            case .spotify:
                TextField("Spotify-Link (Playlist oder Titel)", text: $musik.link).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            case .kurzbefehl:
                TextField("Name des Kurzbefehls, z. B. Weckmusik", text: $musik.link).autocorrectionDisabled()
            case .aus: EmptyView()
            }
            Stepper("Einblenden: \(musik.einblendenSek) s", value: $musik.einblendenSek, in: 10...300, step: 10)
            HStack { Image(systemName: "speaker.fill"); Slider(value: $musik.zielLautstaerke, in: 0.2...1); Image(systemName: "speaker.wave.3.fill") }
        } header: { Text("Weckmusik (Nachtmodus)") } footer: {
            Text("Im Nachtmodus bleibt die App auf dem Nachttisch offen (am besten am Ladekabel) und spielt zur Weckzeit die Musik – leise beginnend. Der normale Wecker klingelt zur Sicherheit 5 Minuten später.\n\nSpotify: In Spotify bei einer Playlist „Teilen → Link kopieren“ und hier einfügen – zur Weckzeit öffnet sich Spotify damit und die Lautstärke wird langsam lauter (falls Spotify nicht von selbst losspielt: einmal auf Play). Zuverlässiger: einen Kurzbefehl mit „Spotify: Wiedergabe“ bzw. „Medien wiedergeben“ anlegen und hier unter „Kurzbefehl“ seinen Namen eintragen.")
        }
        .sheet(isPresented: $mediathek) { MediathekWahl { musik.appleGewaehlt($0) } }
        .fileImporter(isPresented: $datei, allowedContentTypes: [.audio]) { erg in
            if case .success(let url) = erg { _ = musik.dateiGewaehlt(url) }
        }
    }
}

/// Ein Abschnitt des Schultags: Marke, Inhalt, Uhrzeit – ersetzte oder ausgefallene feste Stunde durchgestrichen, der Ersatz darunter
struct StundenZeile: View {
    let b: Block
    /// Wetter in dieser Pause (nur bei Pausen und Hofaufsicht) – Symbol rechts, „Regenpause“ darunter
    var wetter: PausenWetter? = nil
    private var farbe: Color {
        switch b.art {
        // Reguläres neutral, nur Abweichungen farbig: rot = außerplanmäßig (Vertretung, Begleitung), Aufsicht orange
        case .vertretung: return .red
        case .aufsicht: return .orange
        default: return .gray
        }
    }
    /// Nicht regulär (Vertretung, Aufsicht, Entfall): Zeile farbig hinterlegt
    private var abweichend: Bool { b.art == .vertretung || b.art == .aufsicht || b.ersetzt != nil }
    var body: some View {
        zeile
    }
    private var zeile: some View {
        HStack(spacing: 12) {
            Text(b.marke).font(.system(.callout, design: .rounded).weight(.bold)).foregroundStyle(farbe)
                .frame(width: 40, height: 40).background(farbe.opacity(0.15), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                if let alt = b.ersetzt {
                    Text(alt).font(.subheadline).strikethrough(true, color: .red).foregroundStyle(.secondary)
                }
                Text(b.art == .aufsicht ? (b.text.hasPrefix("Reserve") ? "Aufsicht (Reserve) · " : "Hofaufsicht · ") + b.text.replacingOccurrences(of: "Aufsicht ", with: "").replacingOccurrences(of: "Reserve ", with: "") : b.text)
                    .font(.body.weight(.semibold)).foregroundStyle(b.art == .frei || b.art == .pause ? Color.secondary : Color.primary)
                Text(Zeit.uhrzeit(b.von) + "–" + Zeit.uhrzeit(b.bis)).font(.caption).foregroundStyle(.secondary)
                if let w = wetter {
                    Label(w.text, systemImage: w.drinnen ? "umbrella.fill" : "figure.walk")
                        .font(.caption.weight(.semibold)).foregroundStyle(w.drinnen ? Color.blue : Color.secondary)
                }
            }
            Spacer(minLength: 0)
            if let w = wetter {
                VStack(spacing: 0) {
                    Image(systemName: w.symbol).symbolRenderingMode(.multicolor).font(.title2)
                    if let t = w.temp { Text("\(Int(t.rounded()))°").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Wetter in der Pause: \(w.text)")
            }
        }
        // Hinterlegung ragt nach außen, damit Marke und Text bündig mit den anderen Zeilen bleiben
        .background {
            if abweichend { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(farbe.opacity(0.10)).padding(-5) }
        }
        // Aufgeteilte Klassen oben rechts in der Ecke
        .overlay(alignment: .topTrailing) {
            if let a = b.aufteilung, !a.isEmpty {
                Text("A " + a.joined(separator: " ")).font(.caption2.weight(.bold)).foregroundStyle(Color.orange)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Color.orange.opacity(0.15), in: Capsule())
            }
        }
        .contentShape(Rectangle())
    }
}


/// DammDashboard (Statistik der Boards) – optional, erst nach Eingabe des Schulcodes
enum Dashboard {
    static let adresse = URL(string: "https://dashboard.sonnenfleckenentferner.de")!
    // shortcut: Code steht im öffentlichen Quelltext – nur ein Sichtschutz, die Anmeldung im Dashboard schützt die Daten
    /// 5586 = Schulnummer; 5568 so ursprünglich diktiert – beide gelten
    static func codeStimmt(_ code: String) -> Bool { ["5568", "5586"].contains(code.filter(\.isNumber)) }
    /// Safari in der App statt WKWebView: dort funktionieren Passkeys
    @MainActor static func oeffnen() { SafariSeite.zeigen(adresse) }
}

/// Safari in der App (Anmeldung wie in Safari) – die App bleibt im Vordergrund. Direkt über UIKit auf dem obersten
/// Bildschirm gezeigt: als SwiftUI-Blatt im Einstellungs-Blatt blieb die Seite weiß.
enum SafariSeite {
    @MainActor static func zeigen(_ url: URL) {
        let szene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        guard var oben = szene?.keyWindow?.rootViewController ?? szene?.windows.first?.rootViewController else { UIApplication.shared.open(url); return }
        while let p = oben.presentedViewController, !p.isBeingDismissed { oben = p }
        let s = SFSafariViewController(url: url)
        s.modalPresentationStyle = .pageSheet
        oben.present(s, animated: true)
    }
    /// Offene Safari-Seite wieder schließen (z. B. nach der Nextcloud-Anmeldung)
    @MainActor static func schliessen() {
        let szene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var v = szene?.keyWindow?.rootViewController
        while let p = v?.presentedViewController { if p is SFSafariViewController { p.dismiss(animated: true); return }; v = p }
    }
}


/// Kartenfarbe für Edupool: „Alle“ (keine Farbe = jede Karte) oder eine der Farben auf den Boards, dazu frei als #rrggbb
struct FarbWahl: View {
    /// Farbe → „#rrggbb“
    static func hex(_ c: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
    @Binding var farbe: String
    let farben: [String]
    static func farbe(_ hex: String) -> Color {
        let h = Aufgaben.farbNorm(hex)
        guard let v = UInt32(h, radix: 16) else { return .gray }
        return Color(red: Double(v >> 16 & 0xff) / 255, green: Double(v >> 8 & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Welche Karten gehören dir?").font(.subheadline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button { farbe = "" } label: {
                        Text("Alle").font(.caption.weight(.semibold)).padding(.horizontal, 10).frame(height: 34)
                            .background(Capsule().strokeBorder(farbe.isEmpty ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: farbe.isEmpty ? 3 : 1))
                    }
                    ForEach(Array(Set(farben + (farbe.isEmpty ? [] : [farbe]))).sorted(), id: \.self) { f in
                        let an = Aufgaben.farbNorm(f) == Aufgaben.farbNorm(farbe)
                        Button { farbe = f } label: {
                            Circle().fill(Self.farbe(f)).frame(width: 34, height: 34)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(an ? 0.9 : 0.15), lineWidth: an ? 3 : 1))
                                .overlay { if an { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                        }
                        .accessibilityLabel("Farbe \(f)")
                    }
                }
                .buttonStyle(.plain)
                .padding(.vertical, 2)
            }
            TextField("oder Farbe als #rrggbb (leer = alle Karten)", text: $farbe).textInputAutocapitalization(.never).autocorrectionDisabled().font(.footnote)
        }
    }
}
