import XCTest
@testable import MorgenKern

private func json(_ s: String) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]) }

final class ChatAusbauTests: XCTestCase {
    /// Antwort (ohne Zitat), Reaktion, Bearbeitung, Löschung, Einladung, Direktchat aus m.direct mit Profilbild der Person
    func testBeziehungenEinladungDirekt() throws {
        let s = #"""
        {"next_batch":"s1","account_data":{"events":[{"type":"m.direct","content":{"@kim:s":["!d:s"]}}]},
         "rooms":{"invite":{"!e:s":{"invite_state":{"events":[
            {"type":"m.room.member","state_key":"@eltern.max:s","sender":"@eltern.max:s","content":{"displayname":"Eltern von Max","membership":"join"}},
            {"type":"m.room.member","state_key":"@ich:s","sender":"@eltern.max:s","content":{"membership":"invite"}}]}}},
          "join":{"!d:s":{"timeline":{"prev_batch":"p0","events":[
            {"type":"m.room.member","state_key":"@kim:s","sender":"@kim:s","content":{"displayname":"Kim","avatar_url":"mxc://s/kim"}},
            {"type":"m.room.message","event_id":"$1","sender":"@kim:s","origin_server_ts":1700000000000,"content":{"msgtype":"m.text","body":"Hallo"}},
            {"type":"m.room.message","event_id":"$2","sender":"@ich:s","origin_server_ts":1700000001000,"content":{"msgtype":"m.text","body":"> <@kim:s> Hallo\n\nMoin!","m.relates_to":{"m.in_reply_to":{"event_id":"$1"}}}},
            {"type":"m.reaction","event_id":"$3","sender":"@ich:s","content":{"m.relates_to":{"rel_type":"m.annotation","event_id":"$1","key":"👍"}}},
            {"type":"m.reaction","event_id":"$4","sender":"@kim:s","content":{"m.relates_to":{"rel_type":"m.annotation","event_id":"$1","key":"👍"}}},
            {"type":"m.room.message","event_id":"$5","sender":"@kim:s","origin_server_ts":1700000002000,"content":{"body":"* Hallo du","m.new_content":{"msgtype":"m.text","body":"Hallo du"},"m.relates_to":{"rel_type":"m.replace","event_id":"$1"}}},
            {"type":"m.room.message","event_id":"$6","sender":"@kim:s","origin_server_ts":1700000003000,"content":{"msgtype":"m.text","body":"weg"}},
            {"type":"m.room.redaction","event_id":"$7","sender":"@kim:s","redacts":"$6","content":{}},
            {"type":"m.room.redaction","event_id":"$8","sender":"@kim:s","redacts":"$4","content":{}}]},
            "ephemeral":{"events":[{"type":"m.typing","content":{"user_ids":["@kim:s","@ich:s"]}}]}}}}}
        """#
        let j = try json(s)
        let direkt = try XCTUnwrap(Matrix.direkt(j))
        let r = Matrix.einarbeiten(j, in: [], ich: "@ich:s", direkt: direkt).raeume
        let d = try XCTUnwrap(r.first { $0.id == "!d:s" })
        XCTAssertEqual(d.name, "Kim")
        XCTAssertEqual(d.bild, "mxc://s/kim")
        XCTAssertFalse(d.gruppe)
        XCTAssertEqual(d.vorher, "p0")
        XCTAssertEqual(d.tippen, ["@kim:s"])
        XCTAssertEqual(d.nachrichten.map(\.text), ["Hallo du", "Moin!"])
        XCTAssertTrue(d.nachrichten[0].bearbeitet)
        XCTAssertEqual(d.nachrichten[1].antwortAuf, "$1")
        XCTAssertEqual(d.nachrichten[0].reaktionenGruppiert.map(\.emoji), ["👍"])
        XCTAssertEqual(d.nachrichten[0].reaktionenGruppiert[0].wer, ["@ich:s"])
        let e = try XCTUnwrap(r.first { $0.id == "!e:s" })
        XCTAssertTrue(e.einladung)
        XCTAssertEqual(e.name, "Eltern von Max")
        // nach dem Annehmen kommt der Raum unter „join“ → keine Einladung mehr
        let r2 = Matrix.einarbeiten(try json(#"{"next_batch":"s2","rooms":{"join":{"!e:s":{"timeline":{"events":[]}}}}}"#), in: r, ich: "@ich:s").raeume
        XCTAssertFalse(try XCTUnwrap(r2.first { $0.id == "!e:s" }).einladung)
    }

    /// Ältere Nachrichten kommen vorne dazu, Dubletten nicht
    func testAelter() throws {
        var raum = Matrix.Raum(id: "!a:s")
        raum.nachrichten = [Matrix.Nachricht(id: "$3", absender: "@a:s", text: "neu", zeit: Date())]
        let j = try json(#"{"end":"e1","chunk":[{"type":"m.room.message","event_id":"$3","sender":"@a:s","origin_server_ts":3,"content":{"body":"neu"}},{"type":"m.room.message","event_id":"$2","sender":"@a:s","origin_server_ts":2,"content":{"body":"zwei"}},{"type":"m.room.message","event_id":"$1","sender":"@b:s","origin_server_ts":1,"content":{"body":"eins"}}],"state":[{"type":"m.room.member","state_key":"@b:s","content":{"displayname":"Bea"}}]}"#)
        Matrix.aelterEinarbeiten(j, in: &raum)
        XCTAssertEqual(raum.nachrichten.map(\.text), ["eins", "zwei", "neu"])
        XCTAssertEqual(raum.vorher, "e1")
        XCTAssertEqual(raum.name(von: "@b:s"), "Bea")
    }
}

final class FussballPlanTests: XCTestCase {
    private func tag(_ iso: String) -> Date {
        let t = iso.split(separator: "-").compactMap { Int($0) }
        return Zeit.kalender.date(from: DateComponents(year: t[0], month: t[1], day: t[2], hour: 12))!
    }

    func testAushangUndKalender() {
        // Montag 30.11.2026: Aushang
        let mo = FussballPlan.tag(tag("2026-11-30"), kalender: nil)
        XCTAssertEqual(mo.count, 4)
        XCTAssertEqual(mo[0].platz, "blau"); XCTAssertEqual(mo[0].klassen, "Jahrgang 3")
        XCTAssertEqual(mo[1].klassen, "VSK + 1")
        XCTAssertTrue(mo[3].maedchen)
        XCTAssertTrue(FussballPlan.tag(tag("2026-11-29"), kalender: nil).isEmpty) // Sonntag
        // Kalender sagt etwas → der gilt
        let k = FussballPlan.tag(tag("2026-11-30"), kalender: ["2. Pause Jahrgang 4 bunt Mädchen", "Jahrgang 1 / VSK blau"])
        XCTAssertEqual(k.map(\.pause), [1, 2])
        XCTAssertEqual(k[0].klassen, "VSK + 1"); XCTAssertEqual(k[1].platz, "bunt"); XCTAssertTrue(k[1].maedchen)
        XCTAssertTrue(FussballPlan.tag(tag("2026-11-30"), kalender: ["Fußball fällt aus"]).isEmpty)
        XCTAssertEqual(FussballPlan.jahrgang("VSKb"), 0); XCTAssertEqual(FussballPlan.jahrgang("3c"), 3)
    }
}

final class FlurfunkTests: XCTestCase {
    func testRegeln() {
        XCTAssertEqual(Flurfunk.klassen("Wer kann in die 2c und 4 a? VSK 1 auch"), ["2c", "4a", "vsk1"])
        XCTAssertEqual(Flurfunk.stunden("3./4. Stunde und 6. Std"), [3, 4, 6])
        XCTAssertEqual(Flurfunk.stunden("die ersten Stunde"), [1])
        XCTAssertEqual(Flurfunk.stunden("1.-3. Stunde, 1. Pause"), [1, 2, 3])
        XCTAssertEqual(Flurfunk.art("Bin heute krank, sorry", anhang: nil), .krank)
        XCTAssertEqual(Flurfunk.art("Kann jemand die 3b in der 2. Stunde nehmen?", anhang: nil), .frage)
        XCTAssertEqual(Flurfunk.art("Übernehme ich!", anhang: nil), .vertretung)
        XCTAssertEqual(Flurfunk.art("Neuer Vertretungsplan ist hochgeladen", anhang: nil), .plan)
        XCTAssertNil(Flurfunk.art("Guten Morgen ☀️", anhang: nil))
        XCTAssertEqual(Flurfunk.art("", anhang: Matrix.Anhang(art: .bild, mxc: "mxc://s/a", name: "IMG_1.jpg")), .plan)
        XCTAssertTrue(Flurfunk.meins("Sta übernimmt die 1a", kuerzel: ["Sta"], namen: [], klassen: []))
        XCTAssertFalse(Flurfunk.meins("Stadtteilschule", kuerzel: ["Sta"], namen: [], klassen: []))
        XCTAssertTrue(Flurfunk.meins("2B ist heute aufgeteilt", kuerzel: [], namen: [], klassen: ["2b"]))
    }

    func testAuswertung() {
        let k = Zeit.kalender
        func zeit(_ tag: Int, _ h: Int, _ m: Int) -> Date { k.date(from: DateComponents(year: 2026, month: 11, day: tag, hour: h, minute: m))! }
        let h = [
            Flurfunk.Hinweis(id: "1", art: .krank, text: "krank", wer: "A", zeit: zeit(23, 7, 31)),
            Flurfunk.Hinweis(id: "2", art: .plan, text: "", wer: "B", zeit: zeit(23, 7, 50)),
            Flurfunk.Hinweis(id: "3", art: .plan, text: "", wer: "B", zeit: zeit(23, 8, 20)),
            Flurfunk.Hinweis(id: "4", art: .plan, text: "", wer: "B", zeit: zeit(24, 7, 40), klassen: ["2c"]),
            Flurfunk.Hinweis(id: "5", art: .frage, text: "2c 3. Std?", wer: "C", zeit: zeit(24, 7, 45), klassen: ["2c"], stunden: [3], meins: true),
        ]
        let a = Flurfunk.auswerten(h, nachrichten: 12)
        XCTAssertEqual(a.tage, 2)
        XCTAssertEqual(a.planUm, "7:50")
        XCTAssertEqual(a.krankUm, "7:31")
        XCTAssertEqual(a.nachtraege, 1)
        XCTAssertEqual(a.klassen.first?.0, "2c")
        XCTAssertEqual(a.meins, 1)
        XCTAssertTrue(Flurfunk.imFenster(zeit(24, 7, 45)))
        XCTAssertFalse(Flurfunk.imFenster(zeit(28, 8, 0))) // Samstag
    }
}

final class ChatSpeicherTests: XCTestCase {
    func testHinUndZurueck() throws {
        var r = Matrix.Raum(id: "!a:s"); r.titel = "Kollegium"; r.tippen = ["@x:s"]
        var n = Matrix.Nachricht(id: "$1", absender: "@x:s", text: "Hallo", zeit: Date(timeIntervalSince1970: 1_700_000_000))
        n.reaktionen = [Matrix.Reaktion(id: "$2", absender: "@y:s", emoji: "👍")]
        n.anhang = Matrix.Anhang(art: .bild, mxc: "mxc://s/b", name: "b.jpg")
        r.nachrichten = (0..<200).map { var m = n; m.id = "$\($0)"; return m }
        var e = Matrix.Raum(id: "!e:s"); e.einladung = true
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("chat-test.json")
        ChatSpeicher(ich: "@ich:s", weiter: "s9", direkt: ["@x:s": ["!a:s"]], raeume: [r, e]).schreiben(u)
        let s = try XCTUnwrap(ChatSpeicher.lesen(u, ich: "@ich:s"))
        XCTAssertEqual(s.weiter, "s9")
        XCTAssertEqual(s.raeume.map(\.id), ["!a:s"])
        XCTAssertEqual(s.raeume[0].nachrichten.count, 150)
        XCTAssertEqual(s.raeume[0].nachrichten[0].anhang?.art, .bild)
        XCTAssertTrue(s.raeume[0].tippen.isEmpty)
        XCTAssertNil(ChatSpeicher.lesen(u, ich: "@anders:s"))
    }
}

final class PersonenSucheTests: XCTestCase {
    func testPasst() {
        let p = Matrix.Person(id: "@viviane.haist:s", name: "Viviane Haist")
        XCTAssertTrue(Matrix.passt(p, "vi"))
        XCTAssertTrue(Matrix.passt(p, "viv hai"))
        XCTAssertFalse(Matrix.passt(p, "ist"))
        XCTAssertTrue(Matrix.passt(Matrix.Person(id: "@x:s", name: "Eltern von Max Muster"), "Eltern von Max"))
    }
}

final class KuerzelTests: XCTestCase {
    let t = ["STA": "Stake", "MEY": "Meyer", "KÖ": "Frau Köhler"]

    func testTeile() {
        XCTAssertTrue(Kuerzel.teile("STA", t) == ("", "Sta", "ke"))          // Schreibweise aus dem Namen, nicht STAke
        XCTAssertTrue(Kuerzel.teile("Sta", t) == ("", "Sta", "ke"))
        XCTAssertTrue(Kuerzel.teile("KÖ", t) == ("Frau ", "Kö", "hler"))
        XCTAssertTrue(Kuerzel.teile("HO", ["HO": "Sonja Hoffmann"]) == ("Sonja ", "Ho", "ffmann"))
        XCTAssertTrue(Kuerzel.teile("XY", ["XY": "Anna Berg"]) == ("", "XY", " (Anna Berg)"))
        XCTAssertTrue(Kuerzel.teile("AB", t) == ("", "AB", ""))
    }

    func testErsetzt() {
        let a = Kuerzel.ersetzt("Aufteilung 2a: STA, Mey und die Sta-Gruppe", t)
        XCTAssertEqual(String(a.characters), "Aufteilung 2a: Stake, Meyer und die Stake-Gruppe")
        let fett = a.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(a[$0.range].characters) }
        XCTAssertEqual(fett, ["Sta", "Mey", "Sta"])
        XCTAssertEqual(String(Kuerzel.ersetzt("die sta", t).characters), "die sta")
    }

    func testAbgleich() {
        XCTAssertEqual(Kuerzel.zusammen(nextcloud: ["STA": "Stake"], lokal: ["STA": "Alt", "MEY": "Meyer"], ersterAbgleich: true), ["STA": "Stake", "MEY": "Meyer"])
        XCTAssertEqual(Kuerzel.zusammen(nextcloud: ["STA": "Stake"], lokal: ["MEY": "Meyer"], ersterAbgleich: false), ["STA": "Stake"])
        XCTAssertEqual(try Kuerzel.lesen(Kuerzel.daten(t)), t)
        XCTAssertThrowsError(try Kuerzel.lesen(Data("<html>".utf8)))
    }

    func testSicherungFaellig() {
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = 30; c.hour = 5; c.minute = 30   // Montag
        let mo = Zeit.kalender.date(from: c)!
        XCTAssertTrue(Untis.sicherungFaellig(jetzt: mo, zuletzt: ""))
        XCTAssertFalse(Untis.sicherungFaellig(jetzt: mo, zuletzt: "2026-11-30"))
        XCTAssertFalse(Untis.sicherungFaellig(jetzt: mo.addingTimeInterval(2 * 3600), zuletzt: ""))
        XCTAssertFalse(Untis.sicherungFaellig(jetzt: mo.addingTimeInterval(-2 * 86400), zuletzt: ""))   // Samstag
        let st = Untis.sicherungStunde(["date": 20261130, "startTime": 800, "endTime": 845, "kl": [["name": "2b"]], "te": [["name": "Mey", "orgname": "Sta"]], "code": "irregular"])
        XCTAssertEqual(st["von"] as? String, "08:00")
        XCTAssertEqual(st["lehrerVorher"] as? [String], ["Sta"])
        XCTAssertEqual(st["code"] as? String, "irregular")
    }
}

final class KennungTests: XCTestCase {
    func testKennung() {
        XCTAssertEqual(Matrix.kennung("12345", ich: "@99:s5586.schuldock.de"), "@12345:s5586.schuldock.de")
        XCTAssertEqual(Matrix.kennung("@a.b:x.de", ich: "@99:s5586.schuldock.de"), "@a.b:x.de")
        XCTAssertNil(Matrix.kennung("Johanna Griese", ich: "@99:s5586.schuldock.de"))
        XCTAssertNil(Matrix.kennung("ab", ich: "@99:s5586.schuldock.de"))
    }
}

final class IpaTests: XCTestCase {
    func testIpa() {
        let d = [("DammAPP-iOS-1.ipa", "a"), ("GutenMorgen-iOS-1.ipa", "b"), ("GutenMorgen-iOS-mit-Uhr-1.ipa", "c"), ("x.txt", "d")].map { (name: $0.0, url: $0.1) }
        XCTAssertEqual(Marke.ipa(d, schule: true), "a")
        XCTAssertEqual(Marke.ipa(d, schule: false), "c")
        XCTAssertEqual(Marke.ipa(Array(d.prefix(2)), schule: false), "b")
    }
}

final class MeldezeitTests: XCTestCase {
    func testErstelltAmStattVon() {
        let csv = "Nachname;Vorname;Klasse;Beginn;Ende;Grund;Erstellt von;Erstellt am\nMuster;Mia;2a;30.11.2026;30.11.2026;krank;Eltern Muster;30.11.2026 07:12\nTest;Tom;2b;30.11.2026;01.12.2026;krank;Eltern Test;29.11.2026 19:40\n"
        let l = Abwesenheiten.ausCSV(csv)!
        XCTAssertEqual(l.count, 2)
        XCTAssertEqual(l[0].gemeldet, "2026-11-30T07:12")
        XCTAssertEqual(l[0].von, "2026-11-30")
        XCTAssertTrue(Abwesenheiten.zuSpaet(l[0]))
        XCTAssertFalse(Abwesenheiten.zuSpaet(l[1]))   // am Vorabend gemeldet
    }

    func testRegel() {
        var a = Abwesenheit(name: "x", klasse: "", von: "2026-11-30", bis: "2026-11-30", art: "krank", gemeldet: "2026-11-30T06:29")
        XCTAssertFalse(Abwesenheiten.zuSpaet(a))
        a.gemeldet = "2026-11-30T06:30"; XCTAssertTrue(Abwesenheiten.zuSpaet(a))
        a.gemeldet = "2026-12-01T06:00"; XCTAssertTrue(Abwesenheiten.zuSpaet(a))   // erst nach dem ersten Fehltag
        a.gemeldet = nil; XCTAssertFalse(Abwesenheiten.zuSpaet(a))
    }
}

final class FlurfunkNeuesTests: XCTestCase {
    func testKrankePerson() {
        XCTAssertEqual(Flurfunk.krankePerson("Beutel hat sich krankgemeldet", absender: "Louise Khalaf"), "Beutel")
        XCTAssertEqual(Flurfunk.krankePerson("Frau Kurz fällt heute aus, bitte 2c aufteilen", absender: "X"), "Kurz")
        XCTAssertEqual(Flurfunk.krankePerson("BEU krank", absender: "X"), "BEU")
        XCTAssertEqual(Flurfunk.krankePerson("Ich bin leider krank", absender: "Sonja Hoffmann"), "Sonja Hoffmann")
        XCTAssertEqual(Flurfunk.krankePerson("Die 3b ist heute krank zuhause?", absender: "X"), nil)
    }

    func testNeues() {
        let d = Date()
        let h = [Flurfunk.Hinweis(id: "1", art: .krank, text: "Beutel hat sich krankgemeldet", wer: "Louise Khalaf", zeit: d),
                 Flurfunk.Hinweis(id: "2", art: .krank, text: "Kruse ist krank", wer: "A", zeit: d.addingTimeInterval(60)),
                 Flurfunk.Hinweis(id: "3", art: .vertretung, text: "Ich übernehme 2c in der 3. Std", wer: "B", zeit: d.addingTimeInterval(120))]
        let n = Flurfunk.neues(h, fehlen: ["Kru"], kollegium: ["Kru": "Kruse", "Beu": "Beutel"], planer: ["Louise"])
        XCTAssertEqual(n.krank.map(\.person), ["Beutel", "Kruse"])
        XCTAssertEqual(n.nachtraeglich.map(\.person), ["Beutel"])
        XCTAssertTrue(n.krank[0].vonPlanung)
        XCTAssertTrue(n.krank[0].sicher)          // Planung + bekannt + „krankgemeldet“
        XCTAssertEqual(n.aenderungen.count, 1)
    }

    func testPlausibel() {
        let d = Date()
        func h(_ t: String, _ wer: String = "A", _ s: Double = 0) -> Flurfunk.Hinweis { Flurfunk.Hinweis(id: t, art: .krank, text: t, wer: wer, zeit: d.addingTimeInterval(s)) }
        let k = ["Beu": "Beutel", "Kru": "Kruse"]
        // unbekannter Name ohne Planung: übergangen; Rückfrage, morgen, Kinder: keine Meldung
        XCTAssertTrue(Flurfunk.neues([h("Müller ist krank")], fehlen: [], kollegium: k).krank.isEmpty)
        XCTAssertFalse(Flurfunk.neues([h("Müller ist krank", "Louise Khalaf")], fehlen: [], kollegium: k, planer: ["Louise"]).krank.isEmpty)
        XCTAssertNil(Flurfunk.krankePerson("Ist Beutel heute krank?", absender: "A"))
        XCTAssertNil(Flurfunk.krankePerson("Beutel ist morgen krank", absender: "A"))
        XCTAssertNil(Flurfunk.krankePerson("In der 2c sind viele Kinder krank", absender: "A"))
        XCTAssertEqual(Flurfunk.krankePerson("Mein Kind ist krank, ich bleibe zu Hause", absender: "Sonja Hoffmann"), "Sonja Hoffmann")
        // wieder da hebt auf
        let n = Flurfunk.neues([h("Beutel ist krank"), h("Beutel ist wieder da", "B", 60)], fehlen: [], kollegium: k)
        XCTAssertTrue(n.krank.isEmpty); XCTAssertEqual(n.wiederDa, ["Beutel"])
        // zweite Meldung bestätigt
        let z = Flurfunk.neues([h("Kruse ist krank"), h("Kruse hat sich krankgemeldet", "Yvonne Muster", 60)], fehlen: [], kollegium: k, planer: ["Yvonne"])
        XCTAssertEqual(z.krank.count, 1); XCTAssertTrue(z.krank[0].vonPlanung); XCTAssertTrue(z.krank[0].sicher)
        XCTAssertTrue(Flurfunk.istPlanung("Louise Khalaf", Flurfunk.planer("Yvonne, Louise, Sonja")))
        XCTAssertFalse(Flurfunk.istPlanung("Christian Normann", Flurfunk.planer("Yvonne, Louise, Sonja")))
    }
}

final class MitgliederTests: XCTestCase {
    func testAdmin() {
        XCTAssertTrue(Matrix.ohneAdmin("Christian Normann-Admin") == ("Christian Normann", true))
        XCTAssertTrue(Matrix.ohneAdmin("Jörn Westphal Admin") == ("Jörn Westphal", true))
        XCTAssertTrue(Matrix.ohneAdmin("Viviane Haist") == ("Viviane Haist", false))
        XCTAssertTrue(Matrix.ohneAdmin("Admin") == ("Admin", false))
    }
}

final class AbwesenheitGruppenTests: XCTestCase {
    func testGruppiert() {
        let l = [Abwesenheit(name: "Mia Muster", klasse: "", von: "2026-12-01", bis: "2026-12-01", art: "krank"),
                 Abwesenheit(name: "Sonja Hoffmann", klasse: "", von: "2026-12-01", bis: "2026-12-01", art: "krank"),
                 Abwesenheit(name: "Tom Test", klasse: "10a", von: "2026-12-01", bis: "2026-12-01", art: "krank"),
                 Abwesenheit(name: "Ida Ohne", klasse: "", von: "2026-12-01", bis: "2026-12-01", art: "krank")]
        let g = Abwesenheiten.gruppiert(l, ["mia muster": "2b", "sonja hoffmann": "Lehrkraft"])
        XCTAssertEqual(g.map(\.gruppe), ["2b", "10a", "Lehrkraft", "Ohne Zuordnung"])
    }

    func testDetailseite() {
        let html = """
        <dl><dt>Name</dt><dd>Sonja Hoffmann</dd><dt>Klasse/Information</dt><dd></dd><dt>Abwesenheitszeit</dt><dd>30.11.2026 - 01.12.2026</dd>
        <dt>Erstellt von</dt><dd>Sonja Hoffmann</dd><dt>Erstellt am</dt><dd> 30.11.2026 05:46 </dd></dl>
        """
        let d = Abwesenheiten.ausDetail(html)
        XCTAssertEqual(d?.name, "Sonja Hoffmann"); XCTAssertEqual(d?.von, "2026-11-30"); XCTAssertEqual(d?.gemeldet, "2026-11-30T05:46")
        let links = Abwesenheiten.detailLinks(#"<a href="/iserv/absence/1234">x</a> <a href="/iserv/absence/1234/edit">e</a> {"url":"\/iserv\/absence\/show\/5678"}"#, von: "https://schule.de/iserv/absence")
        XCTAssertEqual(links, ["https://schule.de/iserv/absence/1234", "https://schule.de/iserv/absence/show/5678"])
    }
}

final class ZuordnungTests: XCTestCase {
    func testReihenfolgeDerListe() {
        let l = [Abwesenheit(name: "Mia Muster", klasse: "", von: "2026-12-01", bis: "2026-12-01", art: "krank"),
                 Abwesenheit(name: "Sonja Hoffmann", klasse: "", von: "2026-12-01", bis: "2026-12-01", art: "krank"),
                 Abwesenheit(name: "Tom Test", klasse: "10a", von: "2026-12-01", bis: "2026-12-01", art: "krank")]
        let g = Abwesenheiten.gruppiert(l, ["mia muster": "2b", "sonja hoffmann": "Lehrkräfte"], reihenfolge: Zuordnung.vorgabe)
        XCTAssertEqual(g.map(\.gruppe), ["Lehrkräfte", "2b", "10a"])
    }

    func testUmbenennenUndLoeschen() {
        var z = Zuordnung(gruppen: ["Lehrkräfte", "2b"], personen: ["mia": "2b", "sonja": "Lehrkräfte"])
        z.umbenennen("2b", "2b – Füchse")
        XCTAssertEqual(z.gruppen, ["Lehrkräfte", "2b – Füchse"])
        XCTAssertEqual(z.personen["mia"], "2b – Füchse")
        z.umbenennen("2b – Füchse", "Lehrkräfte") // auf eine bestehende: zusammengelegt
        XCTAssertEqual(z.gruppen, ["Lehrkräfte"])
        XCTAssertEqual(z.personen["mia"], "Lehrkräfte")
        z.loeschen("Lehrkräfte")
        XCTAssertTrue(z.personen.isEmpty)
    }

    func testErsterAbgleich() {
        let n = Zuordnung(gruppen: ["A"], personen: ["x": "A"])
        let l = Zuordnung(gruppen: ["A", "B"], personen: ["x": "B", "y": "B"])
        XCTAssertEqual(Zuordnung.zusammen(nextcloud: n, lokal: l, ersterAbgleich: true), Zuordnung(gruppen: ["A", "B"], personen: ["x": "A", "y": "B"]))
        XCTAssertEqual(Zuordnung.zusammen(nextcloud: n, lokal: l, ersterAbgleich: false), n)
        XCTAssertEqual(Zuordnung.zusammen(nextcloud: nil, lokal: l, ersterAbgleich: true), l)
        XCTAssertEqual(try Zuordnung.lesen(n.daten()), n)
        XCTAssertThrowsError(try Zuordnung.lesen(Data("<html>".utf8)))
    }
}

final class ZuordnungMenueTests: XCTestCase {
    func testKlassenUnterOberbegriffen() {
        let m = Zuordnung.menue(Zuordnung.vorgabe + ["10a"])
        XCTAssertEqual(m.map(\.titel), ["Lehrkräfte", "Erzieher/PTF", "Schulbegleitung", "Klasse 1", "Klasse 2", "Klasse 3", "Klasse 4", "VSK", "Klasse 10"])
        XCTAssertEqual(m.first { $0.titel == "Klasse 2" }?.gruppen, ["2a", "2b", "2c"])
        XCTAssertEqual(m.first { $0.titel == "VSK" }?.gruppen, ["VSK 1", "VSK 2"])
        XCTAssertEqual(m.first?.gruppen, ["Lehrkräfte"])
    }
}

final class ZuordnungBereinigtTests: XCTestCase {
    func testAlteSchreibweise() {
        let alt = Zuordnung(gruppen: ["Lehrkräfte", "Erzieher/PdF"], personen: ["kim": "Erzieher/PdF"])
        let z = Zuordnung.zusammen(nextcloud: alt, lokal: Zuordnung(), ersterAbgleich: false)
        XCTAssertEqual(z.gruppen, ["Lehrkräfte", "Erzieher/PTF"])
        XCTAssertEqual(z.personen["kim"], "Erzieher/PTF")
        XCTAssertEqual(Zuordnung(gruppen: ["A"]).bereinigt.gruppen, ["A"]) // ohne alte Schreibweise unverändert
    }
}
