import Foundation
import UIKit
import SwiftUI
import WidgetKit
import MorgenKern
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Zustand der App: Einstellungen, eingesammelte Daten, Aktionen (Vorlesen, Gute Nacht, Wecker, Widget-Übergabe)
@MainActor
@Observable
final class Kern {
    let vorschau = CommandLine.arguments.contains("--vorschau")
    var einstellungen: MorgenEinstellungen { didSet { speichern() } }
    var token: String { didSet { if !vorschau { Schluesselbund.speichern(token, "token"); speichern() } } }
    var mensaPasswort: String { didSet { if !vorschau { Schluesselbund.speichern(mensaPasswort, "mensa"); speichern() } } }
    var freigabePasswort: String { didSet { if !vorschau { Schluesselbund.speichern(freigabePasswort, "freigabe"); speichern() } } }
    var iservPasswort: String { didSet { if !vorschau { Schluesselbund.speichern(iservPasswort, "iserv"); speichern() } } }
    var totpGeheim: String { didSet { if !vorschau { Schluesselbund.speichern(totpGeheim, "totp"); speichern() } } }
    var edupoolToken: String { didSet { if !vorschau { Schluesselbund.speichern(edupoolToken, "edupool"); speichern() } } }
    var untisPasswort: String { didSet { if !vorschau { Schluesselbund.speichern(untisPasswort, "untis") } } }
    /// Schlüssel aus dem QR-Code „Untis Mobile“ (für Konten mit zweitem Faktor)
    var untisSchluessel: String { didSet { if !vorschau { Schluesselbund.speichern(untisSchluessel, "untisSchluessel") } } }
    /// Passwort der Freigabe „Schul-Ordner“ – für die Untis-Sicherung, wenn WebUntis ausfällt
    var schulOrdnerPasswort: String { didSet { if !vorschau { Schluesselbund.speichern(schulOrdnerPasswort, "schulOrdner") } } }
    /// App-Passwort der Schul-Nextcloud (aus den Schul-Vorgaben oder von Hand)
    var nextcloudPasswort: String { didSet { if !vorschau { Schluesselbund.speichern(nextcloudPasswort, "nextcloud") } } }
    /// Eigene Wolke: persönlicher Nextcloud-Zugang (im Browser mit IServ angemeldet, eigenes App-Passwort) – als JSON im Schlüsselbund
    var wolke: Nextcloud.Anmeldung? = nil {
        didSet { if !vorschau { Schluesselbund.speichern(wolke.flatMap { (try? JSONEncoder().encode($0)).map { String(decoding: $0, as: UTF8.self) } } ?? "", "wolke") } }
    }
    var wolkeServer: String { Nextcloud.cloudServer(einstellungen.nextcloudServer.components(separatedBy: "/remote.php/").first ?? "", iserv: einstellungen.iservServer) }
    var nextcloudBereit: Bool { !einstellungen.nextcloudServer.isEmpty && !einstellungen.nextcloudBenutzer.isEmpty && !nextcloudPasswort.isEmpty }
    var untis: UntisStand? { didSet { merke(untis, "untisStand") } }
    /// Stundenpläne anderer: Favoriten (Herz), gefundene Klassen/Lehrkräfte/Räume, offene Sitzung bzw. die Sicherung als Rückfall
    var untisFavoriten: [UntisElement] = Kern.gemerkt("untisFavoriten") ?? [] { didSet { merke(untisFavoriten, "untisFavoriten") } }
    var untisElemente: [UntisElement] = []
    /// Farben der Personen (Board „Medien“ in Edupool) für die Blasen im Störungsverlauf
    /// Eigene Vertretungs-Statistik (nur über mich), wächst mit jedem geladenen Plan
    var statistik: VertretungsStatistik = Kern.gemerkt("vertretungsStatistik") ?? VertretungsStatistik() { didSet { if statistik != oldValue { merke(statistik, "vertretungsStatistik") } } }
    var personenFarben: [String: String] = Kern.gemerkt("personenFarben") ?? [:] { didSet { merke(personenFarben, "personenFarben") } }
    /// Farben der Personen: fest (Board „Medien“) ← Edupool ← von Hand in den Einstellungen
    var farbenPersonen: [String: String] { Aufgaben.medienVorgabe.merging(personenFarben) { $1 }.merging(einstellungen.eigeneFarben) { $1 } }
    var untisSucheHinweis = ""
    @ObservationIgnored private var untisSuche: Untis.Suche?
    /// täglich neu erzeugt – höchstens eine Stunde behalten
    @ObservationIgnored private var sicherungDaten: Data? { didSet { sicherungAm = Date() } }
    @ObservationIgnored private var sicherungAm = Date.distantPast
    @ObservationIgnored private var sicherungLaeuft = false
    var untisFehler = ""
    var postStand: PostStand? { didSet { merke(postStand, "postStand") } }
    var postFehler = ""
    /// Gerade nicht zu Hause (Schalter „Unterwegs“ und gespeichertes Zuhause)
    var unterwegs = false
    var geheim: Geheimnisse { Geheimnisse(mensa: mensaPasswort, freigabe: freigabePasswort, iserv: iservPasswort, totp: totpGeheim, edupool: edupoolToken, matrix: Schluesselbund.lesen("matrix") ?? "") }

    // Module aus Mein Tag (nativ): zuletzt geladener Stand bleibt gespeichert (Anzeige sofort, Aufgaben auch offline)
    var abwesend: AbwesenheitenStand? { didSet { merke(abwesend, "abwesendStand") } }
    var abwesendFehler = ""
    var stoerungen: StoerungenStand? { didSet { merke(stoerungen, "stoerungenStand") } }
    var stoerungenFehler = ""
    var aufgaben: AufgabenStand? { didSet { merke(aufgaben, "aufgabenStand") } }
    var aufgabenFehler = ""
    /// Zwei-Faktor-Code von Hand: Hinweis für das Eingabefenster, Antwort über die Fortsetzung
    var codeHinweis: String?
    @ObservationIgnored var codeWarten: CheckedContinuation<String?, Never>?
    /// Neue Anmeldeseite (z. B. Schuldock) muss einmal bestätigt werden
    var hostFrage: String?
    /// Edupool verbinden: angezeigter Code, solange gewartet wird
    var edupoolCode: String?
    /// … und die Freigabeseite dazu (zum erneuten Öffnen)
    var edupoolSeite: URL?

    private func merke<T: Encodable>(_ w: T?, _ k: String) {
        guard !vorschau else { return }
        if let w { UserDefaults.standard.set(try? JSONEncoder().encode(w), forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
    }
    private static func gemerkt<T: Decodable>(_ k: String) -> T? { UserDefaults.standard.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    /// Farben der App: immer Apple-Standard (System-Hintergrund, Systemblau). Der gewählte Farbton gilt nur fürs Widget.
    var farbton: Farbton { Farbton.zu("system") }

    var wetter: Wetter?
    /// gemerkt: ohne Netz beim Start stellte sich der Wecker sonst auch in den Ferien
    var frei: [FreierTag] = [] { didSet { merke(frei, "freieTage") } }
    var termine: [Termin] = []
    var erinnerungen: [String] = []
    var post = ""
    var vertretung: VertretungsPlan?
    var vertretungFehler = ""
    var mensaPlan: MensaPlan?
    var mensaFehler = ""
    /// Letzte vollständige Aktualisierung (Startseite: „Zuletzt aktualisiert: heute, 06:18 Uhr“)
    var zuletzt: Date? = UserDefaults.standard.object(forKey: "zuletztAktualisiert") as? Date
    /// Quellen, die beim letzten Mal nicht geklappt haben (Name → Fehler)
    var quellenFehler: [(String, String)] {
        let e = einstellungen
        return [("Vertretungsplan", e.vertretung ? vertretungFehler : ""), ("Mensa", e.mensa ? mensaFehler : ""), ("Abwesenheiten", e.abwesenheiten ? abwesendFehler : ""),
                ("Störungen", e.stoerungen ? stoerungenFehler : ""), ("Aufgaben", e.aufgaben ? aufgabenFehler : ""),
                ("Untis", untisFehler.hasPrefix("Übergangslösung") ? "" : untisFehler), ("Post", e.post && !Marke.schule ? postFehler : "")].filter { !$0.1.isEmpty }
    }
    var obstTage: Set<String> = []
    /// Fußball-Kalender: ISO-Tag → Titel (leer = Aushang)
    var fussballTage: [String: [String]] = [:]
    /// Pausenbelegung der Fußballplätze am Schultag
    var fussballHeute: [FussballPlan.Belegung] { FussballPlan.tag(schulTag, kalender: fussballTage[Zeit.iso(schulTag)]) }
    var schulTermine: [SchulKalender.Termin] = []
    /// Fahrzeit zur Schule für einen Schultag (Apple Karten), gemerkt bis zum nächsten Laden
    var fahrt: (tag: Date, minuten: Int)?
    var routineMeldung = ""
    var schlaf: TimeInterval?
    var laedt = false
    /// Sprungziel aus dem Widget (gutenmorgen://mensa …)
    var bereich: Bereich?
    /// Wartende Übernahme aus Mein Tag (wird erst nach Rückfrage angewendet)
    var importAnfrage: ImportDaten?

    /// Für welchen Tag die Schul-Infos gelten: bis 16 Uhr heute, danach der nächste Schultag
    var schulTag: Date { Tagwahl.ziel(Date(), frei: frei) }
    var schulTagName: String { Tagwahl.name(schulTag) }
    /// Tag fürs Essen: bis 14 Uhr heute, danach der nächste Schultag (Freitagnachmittag = Montag)
    var essenTag: Date { Tagwahl.ziel(Date(), frei: frei, ab: Tagwahl.essenStunde) }
    var essenTagName: String { Tagwahl.name(essenTag) }
    var mensa: MensaTag? { mensaPlan?.tag(Zeit.iso(essenTag)) }
    var obstHeute: Bool { obstTage.contains(Zeit.iso(schulTag)) }
    var meldung = ""
    /// Fehlersuche Meldezeit: wie viele Detailseiten gefunden/gelesen wurden
    var abwesendMeldeInfo = ""
    var weckerText = ""
    var einstellungenOffen = false
    /// Einrichtungs-Assistent – beim ersten Start nach 2.10 einmal für alle
    var assistentOffen = false

    @ObservationIgnored let kalender = Kalender()
    @ObservationIgnored let ortung = Ortung()
    /// Wo bin ich: Schule zuerst oder Termine und Post zuerst
    var kontext: Kontext = .schule
    let musik = Weckmusik()
    var nachtOffen = false

    init() {
        if vorschau {
            var e = MorgenEinstellungen()
            e.haAdresse = "http://homeassistant.local:8123"
            e.kuerzel = "Sta"
            einstellungen = e
            token = ""
            mensaPasswort = ""
            freigabePasswort = ""
            iservPasswort = ""; totpGeheim = ""; edupoolToken = ""; untisPasswort = ""; untisSchluessel = ""; schulOrdnerPasswort = ""; nextcloudPasswort = ""
            vorschauDaten()
            return
        }
        var gelesen = UserDefaults.standard.string(forKey: "einstellungen").flatMap(MorgenEinstellungen.aus(json:)) ?? MorgenEinstellungen()
        // 2.10: Widget einmalig auf den Apple-Stil (Liquid Glass) – alte Farbverläufe wirkten fremd; Farbe bleibt wählbar
        if !UserDefaults.standard.bool(forKey: "widgetGlas") { gelesen.farbton = "system"; UserDefaults.standard.set(true, forKey: "widgetGlas") }
        // 26.12.9: Schuldock-Nextcloud heißt cloudfiles.<IServ> – „s5586.schuldock.de“ allein ist IServ
        if !gelesen.nextcloudServer.isEmpty { gelesen.nextcloudServer = Nextcloud.cloudServer(gelesen.nextcloudServer, iserv: gelesen.iservServer) }
        if Marke.schule { gelesen.nurSchule() }   // DammAPP: Persönliches bleibt aus, auch nach einem Import
        einstellungen = gelesen
        token = Schluesselbund.lesen("token") ?? ""
        mensaPasswort = Schluesselbund.lesen("mensa") ?? ""
        freigabePasswort = Schluesselbund.lesen("freigabe") ?? ""
        iservPasswort = Schluesselbund.lesen("iserv") ?? ""
        totpGeheim = Schluesselbund.lesen("totp") ?? ""
        edupoolToken = Schluesselbund.lesen("edupool") ?? ""
        untisPasswort = Schluesselbund.lesen("untis") ?? ""
        untisSchluessel = Schluesselbund.lesen("untisSchluessel") ?? ""
        schulOrdnerPasswort = Schluesselbund.lesen("schulOrdner") ?? ""
        nextcloudPasswort = Schluesselbund.lesen("nextcloud") ?? ""
        wolke = Schluesselbund.lesen("wolke").flatMap { try? JSONDecoder().decode(Nextcloud.Anmeldung.self, from: Data($0.utf8)) }
        frei = Kern.gemerkt("freieTage") ?? []
        untis = Kern.gemerkt("untisStand")
        postStand = Kern.gemerkt("postStand")
        abwesend = Kern.gemerkt("abwesendStand")
        stoerungen = Kern.gemerkt("stoerungenStand")
        aufgaben = Kern.gemerkt("aufgabenStand")
        if einstellungen.farbton == "system" { speichern() }
        assistentOffen = !vorschau && !UserDefaults.standard.bool(forKey: EinrichtungsAssistent.fertigSchluessel)
    }

    var ha: HomeAssistant { HomeAssistant(adresse: einstellungen.haAdresse, token: token) }

    func speichern() {
        guard !vorschau else { return }
        UserDefaults.standard.set(einstellungen.json(), forKey: "einstellungen")
        if MorgenAblage.gruppeDa { MorgenAblage.speichern(einstellungen, token: token, geheim: geheim) }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Der nächste Wecktag und seine Weckzeit (mit Glätte und Anfahrt)
    var naechsterWecker: Weckzeit {
        let tag = Weckzeit.naechsterTag()
        let k = Zeit.kalender
        let wetterTag = k.isDateInToday(tag) ? wetter?.heute : wetter?.morgen
        let f = fahrt.flatMap { k.isDate($0.tag, inSameDayAs: tag) ? $0.minuten : nil }
        return einstellungen.wecker(tag: tag, termine: termine, frei: FreieTage.am(frei, tag), wetter: wetterTag, vertretung: vertretung, fahrtMinuten: f)
    }

    /// Eigener Tagesablauf des Schultags (heute, ab 16 Uhr der nächste) und von heute
    var schultag: [Block] { einstellungen.schultag(schulTag, vertretung: vertretung, ausfall: ausfall(schulTag)) }
    /// Wetter des Schultags (heute oder, nach 16 Uhr, morgen)
    var wetterSchultag: WetterTag? { Zeit.kalender.isDateInToday(schulTag) ? wetter?.heute : wetter?.morgen }
    /// „Morgen mitnehmen“: Sportzeug, Schwimmsachen, Regenjacke …
    var mitnehmen: [String] { einstellungen.mitnehmen ? Mitnehmen.hinweise(schultag, wetter: wetterSchultag) : [] }
    /// Kommende Schultermine (aus dem abonnierten Kalender)
    var schulTermineBald: [SchulKalender.Termin] { Array(schulTermine.prefix(4)) }
    var schultagGanz: [Block] { einstellungen.schultag(schulTag, vertretung: vertretung, ausfall: ausfall(schulTag), ganz: true) }
    var heuteBloecke: [Block] { freiHeute == nil ? einstellungen.schultag(Date(), vertretung: vertretung, ausfall: ausfall(Date())) : [] }
    /// Ausgefallene eigene Stunden laut WebUntis an einem Tag
    func ausfall(_ tag: Date) -> [ClosedRange<Int>] {
        let iso = Zeit.iso(tag)
        return untis?.meine.filter { $0.datum == iso && $0.entfaellt && $0.bis > $0.von }.map { $0.von...$0.bis } ?? []
    }

    /// „Losfahren um 7 Uhr 12, 23 Minuten mit dem Auto.“ – nur am Morgen des Schultags
    var anfahrtText: String {
        guard einstellungen.fahrt, let f = fahrt, Zeit.kalender.isDateInToday(f.tag), let b = Stundenplan.beginn(heuteBloecke), b > Date() else { return "" }
        let k = Zeit.kalender
        let los = Anfahrt.losfahren(beginn: k.component(.hour, from: b) * 60 + k.component(.minute, from: b), fahrtMinuten: f.minuten, puffer: einstellungen.puffer)
        let art = einstellungen.fahrtArt == "oepnv" ? "mit Bus und Bahn" : einstellungen.fahrtArt == "fuss" ? "zu Fuß" : "mit dem Auto"
        return "Losfahren um \(Zeit.sprechen(los)), \(f.minuten) Minuten \(art)."
    }

    /// Fahrzeit für den nächsten Schulbeginn: heute (falls noch vor der ersten Stunde), sonst der nächste Wecktag
    func anfahrtBerechnen() async {
        let e = einstellungen
        guard e.fahrt, let schule = e.schulOrt else { fahrt = nil; return }
        let k = Zeit.kalender
        var tag = Date()
        var beginn = Stundenplan.beginn(heuteBloecke)
        if beginn == nil || beginn! <= Date() {
            tag = Weckzeit.naechsterTag()
            beginn = FreieTage.am(frei, tag) == nil ? Stundenplan.beginn(e.schultag(tag, vertretung: vertretung)) : nil
        }
        guard let b = beginn, let von = e.zuhauseOrt ?? ortung.ort else { return }
        if let m = await Fahrt.minuten(von: von, nach: schule, art: e.fahrtArt, ankunft: b.addingTimeInterval(-Double(e.puffer * 60))) {
            fahrt = (tag: k.startOfDay(for: tag), minuten: m)
        }
    }

    /// Nach dem Laden: Aufsicht-Erinnerungen, Live-Aktivität, Weckzeit an Home Assistant, Hintergrund-Lauf, Apple Watch
    func nachAussen() async {
        guard !vorschau else { return }
        let heute = heuteBloecke
        await AufsichtErinnerung.planen(schultag, an: einstellungen.aufsichtErinnern)
        await Schulalltag.aktualisieren(heute, an: einstellungen.schulAktivitaet)
        // Unterwegs: keine Morgenroutine zu Hause (Sensor „unbekannt“ → die Automation löst nicht aus)
        if ha.eingerichtet && !einstellungen.routine.isEmpty { await ha.weckzeitMelden(unterwegs ? nil : (Wecker.gestellt ?? naechsterWecker.datum)) }
        HintergrundLauf.planen(wecker: naechsterWecker.datum, bloecke: heute)
        Uhr.shared.senden(self)
    }

    /// WebUntis: höchstens alle 6 Stunden; mit „übernehmen“ wird die Grundwoche zu „Mein Stundenplan“
    func untisLaden(erzwingen: Bool = false) async {
        let e = einstellungen
        // Echter Untis-Zugang schlägt die Sicherung; ohne eigenen Zugang reicht das Kürzel (Übergangslösung über die Nextcloud)
        let eigen = e.untisAn && !e.untisLink.isEmpty && (!untisPasswort.isEmpty || !untisSchluessel.isEmpty || Untis.qr(e.untisLink) != nil)
        let ersatz = !e.untisName.isEmpty && (nextcloudBereit || !schulOrdnerPasswort.isEmpty)
        guard eigen || ersatz else { return }
        let d = UserDefaults.standard
        guard erzwingen || Date().timeIntervalSince1970 - d.double(forKey: "untisGeladen") > 6 * 3600 else { return }
        let kuerzel = e.untisName
        var st: UntisStand?
        do {
            guard eigen else { throw Untis.Fehler.text("Kein eigener Untis-Zugang.") }
            st = try await Untis.laden(link: e.untisLink, schule: e.untisSchule, benutzer: e.untisBenutzer, passwort: untisPasswort,
                                       schluessel: untisSchluessel.replacingOccurrences(of: " ", with: "").uppercased(), kuerzel: kuerzel)
            untisFehler = ""
        } catch {
            // WebUntis fällt aus oder kein eigener Zugang: die tägliche Untis-Sicherung (Nextcloud, sonst Schul-Ordner)
            if let daten = await sicherung(), let s = Untis.ausSicherung(daten, kuerzel: kuerzel) {
                st = s
                let stand = s.stand.formatted(.dateTime.day().month(.twoDigits).hour().minute())
                untisFehler = eigen ? "WebUntis nicht erreichbar – Stand aus der Untis-Sicherung vom \(stand)."
                    : "Übergangslösung: Stundenplan aus der Untis-Sicherung der Schule (Stand \(stand)). Ein eigener Untis-Zugang wird empfohlen."
            } else { untisFehler = error.localizedDescription }
        }
        guard let st else { return }
        untis = st
        d.set(Date().timeIntervalSince1970, forKey: "untisGeladen")
        if e.untisUebernehmen {
            // Rangfolge: von Hand Eingetragenes bleibt, Untis füllt freie Stunden und pflegt nur seine eigenen Einträge
            let neu = Untis.unterricht(st, zeiten: e.schulzeiten)
            let vorher = (UserDefaults.standard.data(forKey: "untisUnterricht")).flatMap { try? JSONDecoder().decode([Unterricht].self, from: $0) } ?? []
            let zusammen = Untis.zusammenfuehren(hand: einstellungen.unterricht, untis: neu, vorher: vorher)
            if !neu.isEmpty && zusammen != einstellungen.unterricht { einstellungen.unterricht = zusammen }
            UserDefaults.standard.set(try? JSONEncoder().encode(neu), forKey: "untisUnterricht")
        }
    }

    /// Untis-Sicherung vom iPhone (nur GutenMorgen): Mo–Fr einmal zwischen 5 und 7 Uhr komplett aus WebUntis lesen
    /// und als Untis/untis-plan.json in die Nextcloud der Schule legen – alle Apps nehmen sie als Rückfall
    func untisSicherungTaeglich() async {
        let e = einstellungen, d = UserDefaults.standard
        let eigen = e.untisAn && !e.untisLink.isEmpty && (!untisPasswort.isEmpty || !untisSchluessel.isEmpty || Untis.qr(e.untisLink) != nil)
        guard !Marke.schule, !vorschau, !sicherungLaeuft, eigen, nextcloudBereit,
              Untis.sicherungFaellig(zuletzt: d.string(forKey: "untisSicherungTag") ?? "") else { return }
        sicherungLaeuft = true
        // App geht in den Hintergrund: iOS gibt noch etwas Zeit, der Rest kommt im nächsten Lauf
        // Ohne Ablauf-Handler würde iOS die App beenden, wenn die Zeit vorher abläuft
        let frist = Frist()
        frist.id = UIApplication.shared.beginBackgroundTask(withName: "Untis-Sicherung") { MainActor.assumeIsolated { frist.ende() } }
        defer { sicherungLaeuft = false; frist.ende() }
        do {
            let daten = try await Untis.sicherungErstellen(link: e.untisLink, schule: e.untisSchule, benutzer: e.untisBenutzer, passwort: untisPasswort,
                                                           schluessel: untisSchluessel.replacingOccurrences(of: " ", with: "").uppercased())
            try await Nextcloud(server: e.nextcloudServer, benutzer: e.nextcloudBenutzer, passwort: nextcloudPasswort).ablegen("Untis/untis-plan.json", daten)
            d.set(Zeit.iso(Date()), forKey: "untisSicherungTag")
            sicherungDaten = daten
            untisSicherungMeldung = "Zuletzt hochgeladen: " + Date().formatted(.dateTime.weekday().day().month().hour().minute())
        } catch {
            untisSicherungMeldung = "Letzter Versuch fehlgeschlagen: " + error.localizedDescription
        }
        d.set(untisSicherungMeldung, forKey: "untisSicherungMeldung")
    }
    var untisSicherungMeldung = UserDefaults.standard.string(forKey: "untisSicherungMeldung") ?? ""
    @MainActor final class Frist {
        var id = UIBackgroundTaskIdentifier.invalid
        func ende() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
    }

    // MARK: Kürzel-Tabelle (Nextcloud der Schule – gleich auf allen Geräten, auch Android)

    private var schulCloud: Nextcloud { Nextcloud(server: einstellungen.nextcloudServer, benutzer: einstellungen.nextcloudBenutzer, passwort: nextcloudPasswort) }

    /// Stand der Nextcloud; nil = nicht erreichbar (fehlt die Datei noch: leer)
    private func kuerzelEntfernt() async -> [String: String]? {
        do { return try Kuerzel.lesen(try await schulCloud.laden(Kuerzel.datei)) }
        catch { return error.localizedDescription.hasSuffix("fehlt.") ? [:] : nil }
    }

    func kuerzelAbgleichen() async {
        guard nextcloudBereit, !vorschau, let entfernt = await kuerzelEntfernt() else { return }
        let d = UserDefaults.standard
        let erst = !d.bool(forKey: "kuerzelAbgeglichen")
        let neu = Kuerzel.zusammen(nextcloud: entfernt, lokal: einstellungen.kollegium, ersterAbgleich: erst)
        if neu != entfernt { guard (try? await schulCloud.ablegen(Kuerzel.datei, Kuerzel.daten(neu))) != nil else { return } }
        d.set(true, forKey: "kuerzelAbgeglichen")
        if neu != einstellungen.kollegium { einstellungen.kollegium = neu }
    }

    /// Eintrag setzen (name nil = löschen): sofort hier, dann in die Nextcloud
    // shortcut: ohne Netz bleibt die Änderung nur hier und der nächste Abgleich holt den Stand der Nextcloud zurück – reicht, solange selten offline bearbeitet wird
    func kuerzelAendern(_ k: String, name: String?) async {
        let k = k.trimmingCharacters(in: .whitespaces), name = name?.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty else { return }
        einstellungen.kollegium[k] = name
        guard nextcloudBereit, !vorschau else { return }
        guard var t = await kuerzelEntfernt() else { meldung = "Nextcloud nicht erreichbar – die Änderung gilt erst nur hier."; return }
        for alt in t.keys where alt.caseInsensitiveCompare(k) == .orderedSame { t[alt] = nil }
        t[k] = name
        do { try await schulCloud.ablegen(Kuerzel.datei, Kuerzel.daten(t)); einstellungen.kollegium = t }
        catch { meldung = "Kürzel-Tabelle nicht gespeichert: " + error.localizedDescription }
    }

    // MARK: Gruppen der Abwesenheiten (Nextcloud der Schule – gleich auf allen Geräten)

    /// Stand der Nextcloud; .some(nil) = Datei fehlt noch, nil = nicht erreichbar
    private func zuordnungEntfernt() async -> Zuordnung?? {
        do { return .some(try Zuordnung.lesen(try await schulCloud.laden(Zuordnung.datei))) }
        catch { return error.localizedDescription.hasSuffix("fehlt.") ? .some(nil) : nil }
    }

    func zuordnungAbgleichen() async {
        guard nextcloudBereit, !vorschau, let entfernt = await zuordnungEntfernt() else { return }
        let d = UserDefaults.standard
        let neu = Zuordnung.zusammen(nextcloud: entfernt, lokal: einstellungen.zuordnung, ersterAbgleich: !d.bool(forKey: "zuordnungAbgeglichen"))
        if neu != entfernt { guard (try? await schulCloud.ablegen(Zuordnung.datei, neu.daten())) != nil else { return } }
        d.set(true, forKey: "zuordnungAbgeglichen")
        if neu != einstellungen.zuordnung { einstellungen.zuordnung = neu }
    }

    /// Änderung sofort hier, dann auf den neuesten Stand der Nextcloud anwenden und zurückschreiben (kein Überschreiben fremder Änderungen)
    // shortcut: ohne Netz bleibt die Änderung nur hier, der nächste Abgleich holt den Stand der Nextcloud zurück – wie bei den Kürzeln
    func zuordnungAendern(_ f: (inout Zuordnung) -> Void) async {
        var z = einstellungen.zuordnung; f(&z); einstellungen.zuordnung = z
        guard nextcloudBereit, !vorschau else { return }
        guard let entfernt = await zuordnungEntfernt() else { meldung = "Nextcloud nicht erreichbar – die Änderung gilt erst nur hier."; return }
        var t = entfernt ?? einstellungen.zuordnung
        if entfernt != nil { f(&t) }
        do { try await schulCloud.ablegen(Zuordnung.datei, t.daten()); einstellungen.zuordnung = t }
        catch { meldung = "Gruppen nicht gespeichert: " + error.localizedDescription }
    }

    // MARK: Stundenpläne anderer

    /// Eigener Plan als Element (über das Kürzel)
    var ichAlsElement: UntisElement? {
        let k = einstellungen.untisName
        return k.isEmpty ? nil : UntisElement(typ: 2, name: k, lang: "Mein Stundenplan")
    }

    func favorit(_ e: UntisElement) -> Bool { untisFavoriten.contains { $0.id == e.id } }
    func favoritUmschalten(_ e: UntisElement) {
        if favorit(e) { untisFavoriten.removeAll { $0.id == e.id } } else { untisFavoriten.append(e) }
    }

    /// Liste aller Klassen, Lehrkräfte und Räume: aus WebUntis, sonst aus der Untis-Sicherung
    func untisSucheVorbereiten() async {
        guard untisElemente.isEmpty, !vorschau else { return }
        let e = einstellungen
        do {
            let s = try await Untis.Suche.oeffnen(link: e.untisLink, schule: e.untisSchule, benutzer: e.untisBenutzer, passwort: untisPasswort,
                                                  schluessel: untisSchluessel.replacingOccurrences(of: " ", with: "").uppercased())
            untisSuche = s; untisElemente = s.elemente; untisSucheHinweis = ""
        } catch {
            if let d = await sicherung() {
                untisElemente = Untis.elemente(sicherung: d)
                untisSucheHinweis = "WebUntis nicht erreichbar – Pläne aus der Untis-Sicherung (nur diese und nächste Woche, keine Räume)."
            } else { untisSucheHinweis = error.localizedDescription }
        }
    }

    private func sicherung() async -> Data? {
        if let d = sicherungDaten, Date().timeIntervalSince(sicherungAm) < 3600 { return d }
        // zuerst die Nextcloud der Schule (ein Zugang für alles), sonst der Schul-Ordner
        let e = einstellungen
        var d: Data?
        if nextcloudBereit { d = try? await Untis.sicherungLaden(nextcloud: e.nextcloudServer, benutzer: e.nextcloudBenutzer, passwort: nextcloudPasswort) }
        if d == nil, !schulOrdnerPasswort.isEmpty { d = try? await Untis.sicherungLaden(passwort: schulOrdnerPasswort) }
        guard let d else { return nil }
        sicherungDaten = d
        return d
    }

    /// Plan eines Elements für die Woche ab [montag]
    func plan(_ e: UntisElement, montag: Date) async throws -> [UntisStunde] {
        if let s = untisSuche, let p = try? await s.plan(e, montag: montag) { return p }
        if untisSuche == nil { await untisSucheVorbereiten() }
        if let s = untisSuche { return try await s.plan(e, montag: montag) }
        guard let d = await sicherung() else { throw Untis.Fehler.text(untisSucheHinweis.isEmpty ? "WebUntis nicht erreichbar." : untisSucheHinweis) }
        let bis = Zeit.iso(Zeit.kalender.date(byAdding: .day, value: 4, to: montag) ?? montag)
        return Untis.plan(sicherung: d, element: e).filter { $0.datum >= Zeit.iso(montag) && $0.datum <= bis }
    }

    /// Post und Pakete (Integration „Briefankündigung“)
    func postLaden() async {
        guard ha.eingerichtet, !vorschau else { return }
        do { postStand = try await ha.post(); postFehler = "" } catch { postFehler = "Post & Pakete nicht erreichbar (Integration „Briefankündigung“ in Home Assistant?)" }
    }

    /// Morgenroutine als Automation in Home Assistant anlegen (leer = löschen)
    func routineEinrichten() async {
        guard ha.eingerichtet else { routineMeldung = "Erst Home Assistant verbinden."; return }
        do {
            try await ha.routineEinrichten(einstellungen.routine)
            if !einstellungen.routine.isEmpty { await ha.weckzeitMelden(Wecker.gestellt ?? naechsterWecker.datum) }
            routineMeldung = einstellungen.routine.isEmpty ? "Morgenroutine in Home Assistant entfernt." : "Morgenroutine in Home Assistant eingerichtet (Automation „Guten Morgen – Morgenroutine“)."
        } catch {
            routineMeldung = (error as? URLError)?.code == .userAuthenticationRequired
                ? "Home Assistant lehnt ab – der Zugang braucht Admin-Rechte, um Automationen anzulegen."
                : "Einrichten hat nicht geklappt: \(error.localizedDescription)"
        }
    }

    var freiHeute: FreierTag? { FreieTage.am(frei, Date()) }

    // MARK: Laden

    /// Schon eingerichtete Geräte: Nextcloud-Zugang aus den Schul-Vorgaben nachholen (der Schul-Code ist das Schul-Ordner-Passwort) –
    /// auch, wenn noch die alte Cloud (Synology) eingetragen ist: seit 16.12.2026 liegen die Daten in der Schul-Cloud
    private func nextcloudNachruesten() async {
        guard nextcloudPasswort.isEmpty || einstellungen.nextcloudServer.contains(".synology.me"), !schulOrdnerPasswort.isEmpty else { return }
        let d = UserDefaults.standard
        guard Date().timeIntervalSince1970 - d.double(forKey: "vorgabenVersucht3") > 12 * 3600 else { return }
        d.set(Date().timeIntervalSince1970, forKey: "vorgabenVersucht3")
        guard let v = try? await SchulVorgaben.laden(code: schulOrdnerPasswort), !v.nextcloudPasswort.isEmpty else { return }
        var e = einstellungen
        // ohne Passwort ist der Schul-Zugang ohnehin tot – von Hand Eingetragenes (z. B. die eigene E-Mail) ersetzen
        if !v.nextcloudServer.isEmpty { e.nextcloudServer = Nextcloud.cloudServer(v.nextcloudServer, iserv: e.iservServer) }
        if !v.nextcloudBenutzer.isEmpty { e.nextcloudBenutzer = v.nextcloudBenutzer }
        einstellungen = e
        nextcloudPasswort = v.nextcloudPasswort
    }

    func aktualisieren() async {
        guard !vorschau, !laedt else { return }
        laedt = true
        defer { laedt = false }
        await nextcloudNachruesten()
        Task { await untisSicherungTaeglich() }
        Task { await kuerzelAbgleichen() }
        Task { await zuordnungAbgleichen() }
        if einstellungen.termine || einstellungen.erinnerungen { await kalender.erlauben() }
        let k = Zeit.kalender
        termine = einstellungen.termine ? kalender.termine(von: k.startOfDay(for: Date()), tage: 3) : []
        erinnerungen = einstellungen.erinnerungen ? await kalender.erinnerungenHeute() : []
        let e = einstellungen
        let verbindung = ha
        let mitPost = e.post && verbindung.eingerichtet
        async let w = try? Wetter.laden(lat: e.lat, lon: e.lon)
        async let f = try? FreieTage.laden(bundesland: e.bundesland)
        async let p: String = mitPost ? verbindung.postHeute() : ""
        // ohne Netz den Stand von heute behalten (Glätte weckt früher)
        if let neu = await w { wetter = neu } else if let s = wetter?.stand, !k.isDateInToday(s) { wetter = nil }
        if let neu = await f { frei = neu }
        post = await p
        if mitPost { await postLaden() }
        let pw = freigabePasswort, mpw = mensaPasswort
        let ziel = Zeit.iso(schulTag)
        async let v: Result<VertretungsPlan, Error>? = e.vertretung && !e.vertretungLink.isEmpty && !e.kuerzel.isEmpty
            ? await versuch { try await Vertretung.laden(link: e.vertretungLink, kuerzel: e.kuerzel, passwort: pw, ziel: ziel) } : nil
        let mensaErlaubt = Mensa.darfAnmelden(.standard, benutzer: e.mensaBenutzer, passwort: mpw)
        async let m: Result<MensaPlan, Error>? = e.mensaBereit && !mpw.isEmpty && mensaErlaubt
            ? await versuch { try await Mensa.ladePlan(adresse: e.mensaAdresse, benutzer: e.mensaBenutzer, passwort: mpw) } : nil
        async let s: TimeInterval? = e.gesundheit ? await Gesundheit.schlafLetzteNacht() : nil
        async let o: Set<String>? = e.obstBereit ? try? await SchulKalender.laden(e.obstKalender) : nil
        async let st: [SchulKalender.Termin]? = !e.schulKalender.isEmpty ? try? await SchulKalender.termineLaden(e.schulKalender) : nil
        async let fb: String? = !e.fussballKalender.isEmpty ? try? await SchulKalender.rohtext(e.fussballKalender) : nil
        switch await v {
        case .success(let p)?: vertretung = p; vertretungFehler = ""; statistik.merken(p)
        case .failure(let f)?: vertretungFehler = (f as? URLError)?.code == .userAuthenticationRequired ? "Freigabe-Passwort fehlt oder stimmt nicht" : "Vertretungsplan nicht erreichbar"
        case nil: vertretung = nil; vertretungFehler = ""
        }
        switch await m {
        case .success(let t)?: mensaPlan = t; mensaFehler = t.tag(Zeit.iso(essenTag)) == nil ? "Für \(essenTagName) steht nichts im Speiseplan" : ""
            Mensa.merke(.standard, fehler: nil, benutzer: e.mensaBenutzer, passwort: mpw)
        case .failure(let f)?: mensaFehler = f.localizedDescription
            Mensa.merke(.standard, fehler: f, benutzer: e.mensaBenutzer, passwort: mpw)
        case nil: mensaPlan = nil
            mensaFehler = e.mensa && mpw.isEmpty ? "Kantinen-Passwort fehlt" : !mensaErlaubt ? "Kantinen-Zugang wurde abgelehnt – bitte Benutzer oder Passwort prüfen" : ""
        }
        if let tage = await o { obstTage = tage } else if !e.obstBereit { obstTage = [] }
        if let t = await st { schulTermine = t } else if e.schulKalender.isEmpty { schulTermine = [] }
        if let ics = await fb { fussballTage = FussballPlan.kalender(ics, ab: Zeit.kalender.date(byAdding: .day, value: -7, to: Date()) ?? Date()) } else if e.fussballKalender.isEmpty { fussballTage = [:] }
        schlaf = await s
        if e.schulOrt != nil || e.zuhauseOrt != nil { _ = await ortung.einmal() }
        unterwegs = e.unterwegs(hier: ortung.ort)
        kontext = Kontext.bestimme(frei: frei, hier: ortung.ort, schule: e.schulOrt, zuhause: e.zuhauseOrt)
        if await SchulFokusFilter.schuleAktiv() { kontext = .schule }
        await moduleLaden()
        await anfahrtBerechnen()
        if e.weckerAutomatisch && Wecker.verfuegbar { await weckerStellen(still: true) }
        await nachAussen()
        await widgetUebergeben()
        zuletzt = Date(); UserDefaults.standard.set(zuletzt, forKey: "zuletztAktualisiert")
    }

    // MARK: Aktionen

    func briefing() -> String {
        var d = BriefingDaten()
        d.wetter = wetter; d.termine = termine; d.erinnerungen = erinnerungen; d.post = post
        d.vertretung = einstellungen.vertretung ? vertretung : nil; d.frei = freiHeute
        d.haeuser = einstellungen.haeuser; d.mensa = einstellungen.mensa ? mensa : nil; d.obst = einstellungen.obst && obstHeute
        d.schulTag = schulTag; d.schlaf = schlaf
        d.mensaWahl = (einstellungen.favoriten, einstellungen.meiden)
        d.gemerkt = (einstellungen.lieblingsGerichte, einstellungen.nichtLecker)
        d.schultag = schultag; d.mitnehmen = einstellungen.mitnehmen
        d.anfahrt = anfahrtText
        d.auto = einstellungen.fahrt && einstellungen.fahrtArt == "auto"
        return Briefing.morgen(d)
    }

    func briefingVorlesen() async {
        if !vorschau && wetter == nil { await aktualisieren() }
        if ha.eingerichtet && !unterwegs { for a in einstellungen.morgen { _ = await ha.ausfuehren(a) } }
        Sprecher.shared.sprechen(briefing())
    }

    /// Gute Nacht: Home-Assistant-Aktionen, offene Fenster, Wecker für morgen – und vorlesen
    @discardableResult
    func guteNacht(vorlesen: Bool = true) async -> String {
        var d = BriefingDaten()
        // Unterwegs (z. B. bei Verwandten): statt „Alle Lichter aus“ die Unterwegs-Aktionen (Urlaubsmodus), keine Fenster-Warnung
        if einstellungen.unterwegsAn, einstellungen.zuhauseOrt != nil, !vorschau {
            if let l = await ortung.einmal() { unterwegs = einstellungen.unterwegs(hier: Kontext.Ort(lat: l.coordinate.latitude, lon: l.coordinate.longitude)) }
        }
        d.unterwegs = unterwegs
        if ha.eingerichtet {
            for a in (unterwegs ? einstellungen.unterwegsAktionen : einstellungen.nacht) { if await ha.ausfuehren(a) { d.erledigt.append(a.name) } }
            if !unterwegs { d.offeneFenster = await ha.offeneFenster() }
            if unterwegs && !einstellungen.routine.isEmpty { await ha.weckzeitMelden(nil) }
            // Nachtlampe anlassen/dimmen, nachdem alles andere ausgegangen ist (nur zu Hause)
            if !unterwegs, !einstellungen.nachtlampe.isEmpty, await ha.nachtlampe(einstellungen.nachtlampe, helligkeit: einstellungen.nachtlampeHelligkeit) {
                d.erledigt.append("Nachtlampe an")
            }
        }
        // Gute-Nacht-Geschichte (z. B. Bibi-und-Tina-Playlist über Spotify oder einen Kurzbefehl) – nur zu Hause, wie die Nachtlampe
        if !vorschau, !unterwegs, !einstellungen.nachtGeschichte.isEmpty,
           let u = Weckmusik.fremdeURL(link: einstellungen.nachtGeschichte, kurzbefehl: einstellungen.nachtGeschichteKurzbefehl) {
            await MainActor.run { UIApplication.shared.open(u) }
        }
        if !vorschau { termine = kalender.termine(von: Zeit.kalender.startOfDay(for: Date()), tage: 3) }
        d.wecker = naechsterWecker
        d.wetter = wetter
        if einstellungen.weckerAutomatisch && Wecker.verfuegbar { await weckerStellen(still: true) }
        let t = Briefing.nacht(d)
        if vorlesen { Sprecher.shared.sprechen(t) }
        return t
    }

    /// Nachtmodus: der normale Wecker rückt als Sicherheit 5 Minuten nach hinten (zuerst spielt die Weckmusik)
    func nachtVorbereiten() async {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "nachtBeginn")
        if einstellungen.gesundheit { _ = await Gesundheit.erlauben() }
        guard Wecker.verfuegbar, let d = naechsterWecker.datum else { return }
        weckerText = await Wecker.stellen(d.addingTimeInterval(300))
    }

    /// Nach dem Aufstehen (oder Abbruch): den Wecker für den nächsten Tag stellen
    func nachtVorbei() async {
        let beginn = UserDefaults.standard.double(forKey: "nachtBeginn")
        UserDefaults.standard.removeObject(forKey: "nachtBeginn")
        if einstellungen.gesundheit, beginn > 0 { await Gesundheit.nachtEintragen(von: Date(timeIntervalSince1970: beginn), bis: Date()) }
        if Wecker.verfuegbar && einstellungen.weckerAutomatisch { await weckerStellen(still: true) }
    }

    /// Übernahme aus Mein Tag anwenden (nach Bestätigung)
    func importieren(_ i: ImportDaten) async {
        var e = einstellungen
        let pw = i.anwenden(&e)
        einstellungen = e
        if !pw.mensa.isEmpty { mensaPasswort = pw.mensa }
        if !pw.freigabe.isEmpty { freigabePasswort = pw.freigabe }
        if !pw.iserv.isEmpty { iservPasswort = pw.iserv }
        if !pw.totp.isEmpty { totpGeheim = pw.totp }
        if !pw.edupool.isEmpty { edupoolToken = pw.edupool }
        meldung = "Aus Mein Tag übernommen"
        await aktualisieren()
    }

    // MARK: Abwesenheiten, Störungen (IServ), Aufgaben (Edupool)

    var iservZugang: IServZugang { IServZugang(server: einstellungen.iservServer, benutzer: einstellungen.iservBenutzer, passwort: iservPasswort, totp: totpGeheim) }

    /// Eine IServ-Sitzung; der Zwei-Faktor-Code wird – falls nötig und kein Schlüssel hinterlegt – hier abgefragt
    /// Fehlersuche Meldezeit: Aufbau der Abwesenheiten-Liste ohne Namen/Texte (für die Zwischenablage)
    func abwesendAufbau() async -> String {
        let s = iservSitzung()
        var teile: [String] = []
        if let q = einstellungen.abwesendQuelle, let seite = try? await s.lade(q) { teile.append("== \(seite.url) (\(seite.status), \(seite.typ))\n" + HTML.aufbau(seite.body)) }
        if let seite = try? await s.hole(s.basis + "/iserv/absence") { teile.append("== \(seite.url) (\(seite.status))\n" + HTML.aufbau(seite.body)) }
        return teile.isEmpty ? "IServ nicht erreichbar" : teile.joined(separator: "\n\n")
    }

    private func iservSitzung() -> IServ {
        IServ(iservZugang, erlaubteHosts: Set(einstellungen.iservHosts)) { [weak self] hinweis in
            await withCheckedContinuation { (k: CheckedContinuation<String?, Never>) in
                Task { @MainActor in
                    guard let self else { k.resume(returning: nil); return }
                    self.codeWarten?.resume(returning: nil)
                    self.codeWarten = k
                    self.codeHinweis = hinweis.isEmpty ? "6-stelligen Code aus deiner Authenticator-App eingeben." : hinweis
                }
            }
        }
    }

    /// Gesprächsverlauf einer Störung (Detailseite in IServ) und Antworten darauf
    func stoerungVerlauf(_ url: String) async throws -> StoerungVerlauf { try await Stoerungen.verlauf(iservSitzung(), url: url) }
    func stoerungAntworten(_ f: StoerungVerlauf.Formular, text: String) async throws { try await Stoerungen.antworten(iservSitzung(), formular: f, text: text) }
    /// Kommentare einer Edupool-Karte und Antworten darauf
    func aufgabeKommentare(_ karte: String) async throws -> [Aufgaben.Kommentar] { try await Aufgaben.kommentare(token: edupoolToken, karte: karte) }
    func aufgabeAntworten(_ karte: String, text: String) async throws { try await Aufgaben.antworten(token: edupoolToken, karte: karte, text: text) }

    /// Antwort aus dem Code-Fenster (nil = abgebrochen)
    func codeEingegeben(_ code: String?) {
        codeHinweis = nil
        codeWarten?.resume(returning: code)
        codeWarten = nil
    }

    func hostErlauben(_ h: String) async {
        if !einstellungen.iservHosts.contains(h) { einstellungen.iservHosts.append(h) }
        hostFrage = nil
        await moduleLaden(erzwingen: true)
    }

    /// Abgelehnte IServ-Zugangsdaten nicht immer wieder probieren (Kontosperre) – erst nach einer Änderung
    private var iservMerkmal: String { Mensa.merkmal(einstellungen.iservServer + "|" + einstellungen.iservBenutzer, iservPasswort) }

    @ObservationIgnored private var moduleLaeuft = false

    func moduleLaden(erzwingen: Bool = false) async {
        guard !vorschau else { return }
        // nie zwei gleichzeitig: IServ wirft sonst eine der beiden Anmeldungen raus
        while moduleLaeuft {
            if Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(300))
        }
        moduleLaeuft = true
        defer { moduleLaeuft = false }
        let e = einstellungen
        let d = UserDefaults.standard
        let alt = { (k: String, min: Double) in erzwingen || Date().timeIntervalSince1970 - d.double(forKey: k) > min * 60 }
        if (e.abwesenheiten || e.stoerungen) && iservZugang.vollstaendig {
            if d.string(forKey: "iservAbgelehnt") == iservMerkmal && !erzwingen {
                abwesendFehler = "IServ hat die Zugangsdaten abgelehnt – bitte prüfen."; stoerungenFehler = abwesendFehler
            } else {
                let s = iservSitzung()
                func fehler(_ f: Error) -> String {
                    if let i = f as? IServFehler {
                        if case .zugangsdaten = i { d.set(iservMerkmal, forKey: "iservAbgelehnt") }
                        if case .neuerHost(let h) = i { hostFrage = h }
                        return i.localizedDescription
                    }
                    return "IServ nicht erreichbar"
                }
                if e.abwesenheiten && alt("abwesendGeladen", 10) {
                    do {
                        var (st, q) = try await Abwesenheiten.laden(s, quelle: e.abwesendQuelle)
                        // Meldezeit („Erstellt am“) steht nur auf den Detailseiten – einmal gelesen, wird sie gemerkt
                        let gemerkt = (d.data(forKey: "abwesendDetails")).flatMap { try? JSONDecoder().decode([String: Abwesenheiten.Detail].self, from: $0) } ?? [:]
                        let (mit, neu, info) = await Abwesenheiten.meldezeitenErgaenzen(s, quelle: q, liste: st.eintraege, bekannt: gemerkt)
                        if !info.isEmpty { abwesendMeldeInfo = info }
                        st.eintraege = mit
                        let grenze = Zeit.iso(Zeit.kalender.date(byAdding: .day, value: -40, to: Date()) ?? Date())
                        d.set(try? JSONEncoder().encode(neu.filter { $0.value.von >= grenze }), forKey: "abwesendDetails")
                        abwesend = st; abwesendFehler = ""
                        if q != e.abwesendQuelle { einstellungen.abwesendQuelle = q }
                        d.set(Date().timeIntervalSince1970, forKey: "abwesendGeladen")
                        d.removeObject(forKey: "iservAbgelehnt")
                    } catch { abwesendFehler = fehler(error) }
                }
                if e.stoerungen && alt("stoerungenGeladen", 15) {
                    do {
                        let (st, q) = try await Stoerungen.laden(s, quelle: e.stoerungQuelle)
                        stoerungen = st; stoerungenFehler = ""
                        if q != e.stoerungQuelle { einstellungen.stoerungQuelle = q }
                        d.set(Date().timeIntervalSince1970, forKey: "stoerungenGeladen")
                    } catch { stoerungenFehler = fehler(error) }
                }
            }
        }
        if e.aufgaben && !edupoolToken.isEmpty && alt("aufgabenGeladen", 30) {
            do {
                aufgaben = try await Aufgaben.laden(token: edupoolToken, farbe: e.aufgabenFarbe)
                aufgabenFehler = ""
                let pf = await Aufgaben.personenFarben(token: edupoolToken)
                if !pf.isEmpty && pf != personenFarben { personenFarben = pf }
                d.set(Date().timeIntervalSince1970, forKey: "aufgabenGeladen")
            } catch { aufgabenFehler = error.localizedDescription }
        }
        if e.mitteilungen || e.vertretungMelden || e.vertretungDa {
            Melder.pruefen(stoerungen: e.mitteilungen && e.stoerungen ? stoerungen : nil,
                           aufgaben: e.mitteilungen && e.aufgaben ? aufgaben : nil,
                           vertretung: vertretung, planDa: e.vertretungDa, betrifft: e.vertretungMelden, dringend: e.vertretungDringend)
        }
        if e.chatMelden { await Melder.chat(e, geheim: geheim, hier: ortung.ort, frei: frei) }
        GehaltErinnerung.planen(an: e.gehaltErinnern, tag: e.gehaltTag)
        await untisLaden(erzwingen: erzwingen)
        await updateSuchen()
    }

    /// Neue Version? Höchstens alle 6 Stunden auf GitHub nachsehen und einmal melden. Gemerkt wird sie über den Neustart hinaus,
    /// bis die App selbst so neu ist – der Hinweis oben auf der Startseite bleibt also stehen.
    nonisolated static let eigeneVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    var updateNeu: String? = Kern.gemerktesUpdate().map(\.version)
    var updateLink: URL? = Kern.gemerktesUpdate().map(\.link)

    nonisolated private static func gemerktesUpdate() -> (version: String, link: URL)? {
        let d = UserDefaults.standard
        guard let v = d.string(forKey: "updateVersion"), v.compare(eigeneVersion, options: .numeric) == .orderedDescending,
              let l = d.string(forKey: "updateLink").flatMap(URL.init(string:)) else { return nil }
        return (v, l)
    }

    func updateSuchen(erzwingen: Bool = false) async {
        guard !vorschau, erzwingen || Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "updateGesucht") > 6 * 3600 else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "updateGesucht")
        var r = URLRequest(url: URL(string: "https://api.github.com/repos/Teyro/Guten-Morgen-App/releases/latest")!, timeoutInterval: 20)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (d, _) = try? await URLSession.shared.data(for: r), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let tag = (o["tag_name"] as? String)?.replacingOccurrences(of: "v", with: "") else { return }
        guard tag.compare(Kern.eigeneVersion, options: .numeric) == .orderedDescending else { updateNeu = nil; updateLink = nil; return }
        // die passende IPA direkt: GutenMorgen mit Uhr bzw. DammAPP – sonst die Release-Seite
        let dateien = (o["assets"] as? [[String: Any]] ?? []).compactMap { a -> (name: String, url: String)? in
            guard let n = a["name"] as? String, let u = a["browser_download_url"] as? String else { return nil }
            return (n, u)
        }
        let link = Marke.ipa(dateien).flatMap(URL.init(string:))
            ?? URL(string: o["html_url"] as? String ?? "https://github.com/Teyro/Guten-Morgen-App/releases/latest")!
        updateNeu = tag; updateLink = link
        UserDefaults.standard.set(tag, forKey: "updateVersion"); UserDefaults.standard.set(link.absoluteString, forKey: "updateLink")
        Melder.neueVersion(tag, link: link.absoluteString)
    }


    /// Edupool verbinden: Code holen, Freigabeseite öffnen, dann abholen (bis bestätigt oder abgelaufen)
    func edupoolVerbinden(oeffne: (URL) -> Void) async {
        do {
            let f = try await Aufgaben.freigabeStarten()
            edupoolCode = f.userCode
            edupoolSeite = f.seite
            oeffne(f.seite)
            while Date() < f.ablauf, edupoolCode != nil {
                try? await Task.sleep(nanoseconds: UInt64(f.intervall * 1_000_000_000))
                // Netzfehler (App kurz im Hintergrund, Funkloch) brechen nicht ab – nur echte Antworten (abgelaufen, abgelehnt)
                let token: String?
                do { token = try await Aufgaben.freigabeAbholen(f) } catch let e as Aufgaben.Fehler { throw e } catch { continue }
                if let t = token {
                    edupoolToken = t; einstellungen.aufgaben = true; edupoolCode = nil
                    meldung = "Mit Edupool verbunden"
                    await moduleLaden(erzwingen: true)
                    return
                }
            }
            if edupoolCode != nil { meldung = "Der Code ist abgelaufen – bitte noch einmal verbinden." }
        } catch { meldung = error.localizedDescription }
        edupoolCode = nil
    }

    /// Aktuellen Standort als Schule bzw. Zuhause merken
    func ortMerken(schule: Bool) async {
        guard let l = await ortung.einmal() else { meldung = "Standort nicht verfügbar – Ortungsdienste für \(Marke.name) erlauben."; return }
        let o = Kontext.Ort(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        if schule { einstellungen.schulOrt = o } else { einstellungen.zuhauseOrt = o }
        meldung = schule ? "Schule gespeichert" : "Zuhause gespeichert"
        kontext = Kontext.bestimme(frei: frei, hier: o, schule: einstellungen.schulOrt, zuhause: einstellungen.zuhauseOrt)
    }

    /// Abwesenheiten, Störungen, Aufgaben: das Modul in Mein Tag (Scriptable) öffnen
    func meinTagURL(_ modul: String) -> URL? {
        let name = einstellungen.meinTagSkript.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "Mein-Tag"
        return URL(string: "scriptable:///run/\(name)?modul=\(modul)")
    }

    func weckerStellen(still: Bool = false) async {
        let w = naechsterWecker
        let text = await Wecker.stellen(w.datum)
        weckerText = text
        if !still { meldung = text }
        if ha.eingerichtet && !einstellungen.routine.isEmpty { await ha.weckzeitMelden(unterwegs ? nil : w.datum) }
    }

    /// Widget ohne App-Gruppe: Einstellungen und Token per kurzer Live-Aktivität übergeben (einmal je Änderung)
    func widgetUebergeben(erzwingen: Bool = false) async {
        #if canImport(ActivityKit)
        guard !vorschau, !MorgenAblage.gruppeDa else { return }
        let sig = einstellungen.json() + "|" + String(token.suffix(8)) + "|" + String(stabil(geheim.json()))
        guard erzwingen || UserDefaults.standard.string(forKey: "widgetUebergeben") != sig else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            if erzwingen { meldung = "Live-Aktivitäten sind aus – iPhone-Einstellungen → \(Marke.name) → Live-Aktivitäten erlauben." }
            return
        }
        do {
            let a = try Activity.request(attributes: MorgenUebergabe(einstellungen: einstellungen.json(), token: token, geheim: geheim.json()),
                                         content: ActivityContent(state: .init(fertig: true), staleDate: nil))
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            await a.end(nil, dismissalPolicy: .immediate)
            UserDefaults.standard.set(sig, forKey: "widgetUebergeben")
            if erzwingen { meldung = "Widget verbunden – es lädt gleich neu." }
        } catch {
            if erzwingen { meldung = "Verbinden hat nicht geklappt: \(error.localizedDescription)" }
        }
        #endif
    }

    /// Gleiche Eingabe → gleiche Zahl, auch nach einem Neustart (hashValue ist je Start anders)
    private func stabil(_ s: String) -> UInt64 { s.utf8.reduce(5381) { ($0 << 5) &+ $0 &+ UInt64($1) } }

    // MARK: Vorschau (Bildschirmfotos in der CI)

    private func vorschauDaten() {
        let k = Zeit.kalender
        let heute = k.startOfDay(for: Date())
        // 15-Minuten-Verlauf für heute und morgen: Regen um die 1. Pause (10–10:30), mittags trocken – zeigt beide Fälle
        let verlauf = (0...1).flatMap { tag -> [WetterSchritt] in
            let start = k.date(bySettingHour: 7, minute: 0, second: 0, of: k.date(byAdding: .day, value: tag, to: heute)!)!
            return (0..<36).map { i in
                let t = start.addingTimeInterval(Double(i) * 900)
                let m = k.component(.hour, from: t) * 60 + k.component(.minute, from: t)
                let nass = m > 600 && m <= 630
                return WetterSchritt(zeit: t, code: nass ? 63 : 2, temp: 4 + Double(i) / 9, regen: nass ? 0.6 : 0, chance: nass ? 80 : 10, boeen: 20)
            }
        }
        wetter = Wetter(jetzt: 4, jetztCode: 3, heute: WetterTag(code: 61, max: 8, min: 2, regen: 70, wind: 20),
                        morgen: WetterTag(code: 2, max: 10, min: 3, regen: 10, wind: 15), stand: Date(), verlauf: verlauf)
        termine = [Termin(titel: "Dienstbesprechung", start: k.date(bySettingHour: 7, minute: 30, second: 0, of: k.date(byAdding: .day, value: 1, to: heute)!)!, ganztags: false),
                   Termin(titel: "Zahnarzt", start: k.date(bySettingHour: 15, minute: 30, second: 0, of: heute)!, ganztags: false)]
        erinnerungen = ["Elternbriefe kopieren"]
        post = "Heute kommt ein Paket: Thalia (DHL). Dazu ein Brief."
        var p = VertretungsPlan(); p.stunden = [.init(stunde: "2", klasse: "2c"), .init(stunde: "Frühbetreuung Mensa", klasse: "")]; p.bemerkungen = [Bemerkung(stunden: [4], was: "Begleitung Nelson", klasse: "2c", text: "")]; p.pausen = [.init(pause: "2. Pause", ort: "Mensa + Haltestelle")]
        vertretung = p
        einstellungen.haeuser = ["Haus 2": ["2a", "2b", "2c"]]
        einstellungen.mensa = true; einstellungen.obst = true
        einstellungen.unterricht = (2...6).flatMap { t in [Unterricht(tag: t, stunde: "1", klasse: "5a", fach: "Mathe", raum: "R12"), Unterricht(tag: t, stunde: "4", klasse: "6b", fach: "Deutsch", raum: "R7")] }
        einstellungen.vertretungLink = "https://cloud.example.de/s/Beispiel"; einstellungen.obstKalender = "https://example.de/obst.ics"
        mensaPlan = MensaPlan(tage: [MensaTag(datum: Zeit.iso(schulTag), gerichte: [Gericht(menue: "Menü 1", text: "Spaghetti Bolognese", bestellt: true), Gericht(menue: "Menü 2", text: "Gemüsecurry mit Reis")])], guthaben: 23.4)
        obstTage = [Zeit.iso(schulTag)]
        schlaf = 7 * 3600 + 12 * 60
        weckerText = "Wecker gestellt: Dienstag, 06:15 Uhr"
        stoerungen = StoerungenStand(meldungen: [
            Stoerung(titel: "Beamer flackert", inhalt: "Der Beamer in der 2b flackert nach 10 Minuten.", autor: "Kim Muster", bearbeiter: "", datum: Date().addingTimeInterval(-3600 * 3), status: "Neu", ort: "Raum 2b", erledigt: false, unbesetzt: true, url: ""),
            Stoerung(titel: "WLAN im Haus 2 langsam", inhalt: "", autor: "Alex Beispiel", bearbeiter: "IT-Team", datum: Date().addingTimeInterval(-86400), status: "In Bearbeitung", ort: "Haus 2", erledigt: false, unbesetzt: false, url: ""),
            Stoerung(titel: "Drucker Lehrerzimmer Papierstau", inhalt: "", autor: "Kim Muster", bearbeiter: "IT-Team", datum: Date().addingTimeInterval(-86400 * 3), status: "Erledigt", ort: "Lehrerzimmer", erledigt: true, unbesetzt: false, url: ""),
        ])
        einstellungen.stoerungen = true; einstellungen.erledigteZeigen = true
    }
}

/// Fehler als Wert (für async let mit Ergebnis oder Fehler)
func versuch<T: Sendable>(_ f: @Sendable () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await f()) } catch { return .failure(error) }
}

/// Bereiche, die das Widget direkt öffnet
enum Bereich: String, Identifiable, Hashable {
    case mensa, vertretung, termine, wetter, post, abwesend, stoerungen, aufgaben, stundenplan, personal, untis, fussball, chat, wolke, mucki
    var id: String { rawValue }
}
