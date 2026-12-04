import XCTest
@testable import MorgenKern

/// Derselbe Plan wie in testVertretungParser – aber so, wie LibreOffice ihn als .odt (content.xml) speichert
final class OdtTests: XCTestCase {
    func testOdtWieDocx() {
        // Raster: Spalte A 1 cm (567), dann vier halbe Spalten à 0,5 cm; ganze Zellen = zwei Rasterspalten verbunden
        func c(_ t: String, _ span: Int = 1) -> String {
            let a = span > 1 ? " table:number-columns-spanned=\"\(span)\"" : ""
            return "<table:table-cell office:value-type=\"string\"\(a)><text:p>\(t)</text:p></table:table-cell>" + String(repeating: "<table:covered-table-cell/>", count: span - 1)
        }
        func tr(_ z: [String]) -> String { "<table:table-row>" + z.joined() + "</table:table-row>" }
        let xml = """
        <office:document-content><office:automatic-styles>
        <style:style style:name="T.A" style:family="table-column"><style:table-column-properties style:column-width="1cm"/></style:style>
        <style:style style:name="T.B" style:family="table-column"><style:table-column-properties style:column-width="0.5cm"/></style:style>
        </office:automatic-styles><office:body><office:text>
        <text:p text:style-name="P1">Freitag, 06.11.2026</text:p>
        <table:table table:name="T"><table:table-column table:style-name="T.A"/><table:table-column table:style-name="T.B" table:number-columns-repeated="4"/>
        """
            + tr([c("Es fehlen:"), c("Kha, Reh, Sta", 4)])
            + tr([c("Klasse"), c("1a", 2), c("1b", 2)])
            + tr([c("1"), c(""), c("Sta"), c(""), "<table:table-cell table:number-columns-repeated=\"1\"/>"])
            + tr([c("3"), c(""), c(""), c("Mey"), c("Sta")])
            + tr([c("4"), c("A", 2), c("A", 2)])
            + tr([c("B"), c("+<text:s/>Sta", 4)].map { $0.replacingOccurrences(of: "+<text:s/>Sta", with: "+Sta") })
            + tr([c("Wichtig!"), c("Sta 4. Std Termin", 2), c("1. Pause"), c("2. Pause")])
            + tr([c(""), c("Haus 4", 2), c("Sta"), c("Wal")])
            + "</table:table></office:text></office:body></office:document-content>"
        let p = Vertretung.auswerten(Vertretung.odtAlsWord(xml), kuerzel: "Sta")
        XCTAssertEqual(p.datum, "2026-11-06")
        XCTAssertEqual(p.aufteilung, ["4": ["1a", "1b"]])
        XCTAssertEqual(p.stunden.map { "\($0.stunde):\($0.klasse)" }, ["1:1a", "3:1b", "6:1a–1b"])
        XCTAssertEqual(p.pausen.map { "\($0.pause)@\($0.ort)" }, ["1. Pause@Haus 4"])
        XCTAssertEqual(p.fehlen, ["Kha", "Reh", "Sta"])
        XCTAssertEqual(p.hinweise, ["Sta 4. Std Termin"])
    }

    func testSenkrechtVerbundenBehaeltLage() {
        // B2 ist senkrecht mit B1 verbunden: in Zeile 2 steht dort eine verdeckte Zelle – C2 muss in Spalte C bleiben
        let xml = "<office:body><table:table table:name=\"X\"><table:table-column table:number-columns-repeated=\"3\"/>"
            + "<table:table-row><table:table-cell><text:p>a</text:p></table:table-cell><table:table-cell table:number-rows-spanned=\"2\"><text:p>b</text:p></table:table-cell><table:table-cell><text:p>c</text:p></table:table-cell></table:table-row>"
            + "<table:table-row><table:table-cell><text:p>d</text:p></table:table-cell><table:covered-table-cell/><table:table-cell><text:p>f</text:p></table:table-cell></table:table-row>"
            + "</table:table></office:body>"
        let z = Vertretung.zeilen(Vertretung.odtAlsWord(xml))
        XCTAssertEqual(z[1].map(\.text), ["d", "", "f"])
        XCTAssertEqual(z[1].map(\.von), [0, 1000, 2000])
    }

    func testDateilisteMitOdt() {
        let xml = """
        <d:multistatus><d:response><d:href>/x/1.%20Montag%200911.odt</d:href><d:getlastmodified>Mon, 09 Nov 2026 06:00:00 GMT</d:getlastmodified></d:response>
        <d:response><d:href>/x/.~lock.1.%20Montag%200911.odt%23</d:href><d:getlastmodified>Mon, 09 Nov 2026 06:01:00 GMT</d:getlastmodified></d:response></d:multistatus>
        """
        XCTAssertEqual(Vertretung.wordDateien(xml).map(\.name), ["1. Montag 0911.odt"])
        XCTAssertEqual(Vertretung.nameDatum("1. Montag 0911.odt", Date(timeIntervalSince1970: 1_794_000_000)), "2026-11-09")
    }
}
