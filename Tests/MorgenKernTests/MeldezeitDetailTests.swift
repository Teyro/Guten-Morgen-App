import XCTest
@testable import MorgenKern

/// Meldezeit „Erstellt am“ von der IServ-Detailseite (echte Seite 05.12.2026: Name, Abwesenheitszeit, Erstellt am als eigene Zeilen)
final class MeldezeitDetailTests: XCTestCase {
    func testDetailMitDivs() {
        let html = """
        <h1>Lisa Muster-Beispiel — 04.12.2026 - 09.12.2026</h1>
        <div class="row"><div class="col"><strong>Name</strong></div><div class="col">Lisa Muster-Beispiel</div></div>
        <div><strong>Klasse/Information</strong></div><div></div>
        <div><strong>Abwesenheitszeit</strong></div><div>04.12.2026 - 09.12.2026</div>
        <div><strong>Dauer</strong></div><div>6 Tage</div>
        <div><strong>Erstellt von</strong></div><div>Lisa Muster-Beispiel</div>
        <div><strong>Erstellt am</strong></div><div>05.12.2026 07:51</div>
        """
        let d = Abwesenheiten.ausDetail(html)
        XCTAssertEqual(d?.von, "2026-12-04"); XCTAssertEqual(d?.gemeldet, "2026-12-05T07:51")
    }

    func testNamenUndKennungen() {
        XCTAssertTrue(Abwesenheiten.gleicherName("Muster-Beispiel, Lisa", "Lisa Muster-Beispiel"))
        XCTAssertFalse(Abwesenheiten.gleicherName("Lisa Muster", "Lisa Muster-Beispiel"))
        XCTAssertEqual(Abwesenheiten.detailIDs(#"{"data":[{"DT_RowId":"row_812","id":812}]}"#), ["812", "812"])
    }
}
