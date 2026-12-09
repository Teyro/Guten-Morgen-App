import XCTest
@testable import MorgenKern

final class FlurfunkMeldenTests: XCTestCase {
    func testFlurfunkRaumErkannt() {
        XCTAssertTrue(ChatMelden.istFlurfunk("Flurfunk", flurfunkRaum: "Flurfunk"))
        XCTAssertTrue(ChatMelden.istFlurfunk("Flurfunk Öjendorfer Damm", flurfunkRaum: " flurfunk "))
        XCTAssertFalse(ChatMelden.istFlurfunk("Kollegium", flurfunkRaum: "Flurfunk"))
        XCTAssertFalse(ChatMelden.istFlurfunk("Flurfunk", flurfunkRaum: ""))
    }

    func testAntwortImVerlauf() {
        let v = StoerungVerlauf(eintraege: [.init(autor: "Technik", zeit: "", text: "Beamer  in Raum 12\ngeht wieder?")], formular: nil)
        XCTAssertTrue(StoerungVerlauf.enthaelt(v, "beamer in raum 12 geht wieder?"))
        XCTAssertFalse(StoerungVerlauf.enthaelt(v, "Danke, erledigt"))
    }
}
