import XCTest
@testable import MorgenKern

final class WolkeTests: XCTestCase {
    func testAbgleichRegeln() {
        let t = Date(timeIntervalSince1970: 1_000_000)
        let e = WolkeStand.Eintrag(etag: "a", lokal: t)
        XCTAssertEqual(WolkeStand.aktion(lokal: t, eintrag: e, server: "a"), .nichts)
        XCTAssertEqual(WolkeStand.aktion(lokal: t.addingTimeInterval(60), eintrag: e, server: "a"), .hochladen)
        XCTAssertEqual(WolkeStand.aktion(lokal: t, eintrag: e, server: "b"), .herunterladen)
        XCTAssertEqual(WolkeStand.aktion(lokal: t.addingTimeInterval(60), eintrag: e, server: "b"), .konflikt)
        XCTAssertEqual(WolkeStand.aktion(lokal: nil, eintrag: e, server: "a"), .vergessen)
        XCTAssertEqual(WolkeStand.aktion(lokal: t, eintrag: e, server: nil), .entfernen)
        XCTAssertEqual(WolkeStand.aktion(lokal: t.addingTimeInterval(60), eintrag: e, server: nil), .hochladen)
        XCTAssertEqual(WolkeStand.aktion(lokal: t, eintrag: nil, server: nil), .hochladen)    // in der Dateien-App neu abgelegt
        XCTAssertEqual(WolkeStand.aktion(lokal: t, eintrag: nil, server: "x"), .konflikt)     // gleicher Name schon in der Wolke
    }

    func testNamen() {
        XCTAssertEqual(WolkeStand.konfliktName("A/Plan.pdf"), "A/Plan (iPhone).pdf")
        XCTAssertEqual(WolkeStand.konfliktName("Notiz"), "Notiz (iPhone)")
        XCTAssertEqual(WolkeStand.freierName("Foto.jpg", belegt: ["Foto.jpg", "Foto 2.jpg"]), "Foto 3.jpg")
        XCTAssertEqual(WolkeStand.ordner("A/B/c.pdf"), "A/B")
        XCTAssertEqual(WolkeStand.ordner("c.pdf"), "")
    }

    func testSucheUndPfade() {
        let xml = """
        <d:multistatus xmlns:d="DAV:"><d:response><d:href>/remote.php/dav/files/clevertouch/Schule/Pl%C3%A4ne/Woche%201.pdf</d:href><d:propstat><d:prop>\
        <d:getetag>&quot;e1&quot;</d:getetag><d:getcontentlength>12</d:getcontentlength><d:resourcetype/><d:getlastmodified>Mon, 07 Dec 2026 09:46:06 GMT</d:getlastmodified></d:prop></d:propstat></d:response></d:multistatus>
        """
        let l = Nextcloud.lesen(xml, mitErstem: true)
        XCTAssertEqual(l.first?.pfad, "Schule/Pläne/Woche 1.pdf")
        XCTAssertEqual(l.first?.geaendert, Date(timeIntervalSince1970: 1796636766))
        let a = Nextcloud.suchAnfrage("A&B", benutzer: "clevertouch", pfad: "Schule", hoechstens: 50)
        XCTAssertTrue(a.contains("<d:href>/files/clevertouch/Schule</d:href>"))
        XCTAssertTrue(a.contains("%A&amp;B%"))
    }
}
