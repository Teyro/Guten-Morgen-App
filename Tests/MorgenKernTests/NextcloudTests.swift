import XCTest
@testable import MorgenKern

final class NextcloudTests: XCTestCase {
    /// PROPFIND-Antwort (wie von der Schul-Nextcloud, Ordner „DammAPP“)
    func testOrdnerLesen() {
        let xml = """
        <?xml version="1.0"?><d:multistatus xmlns:d="DAV:"><d:response><d:href>/remote.php/dav/files/clevertouch/DammAPP/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
        <d:response><d:href>/remote.php/dav/files/clevertouch/DammAPP/Fu%c3%9fballplatz_Haus1_Pausenbelegung.pdf</d:href><d:propstat><d:prop><d:getetag>&quot;abc123&quot;</d:getetag><d:getcontentlength>163810</d:getcontentlength><d:resourcetype/></d:prop></d:propstat></d:response>
        <d:response><d:href>/remote.php/dav/files/clevertouch/DammAPP/Fu%c3%9fballplatz_TH_Pausenbelegung.pdf</d:href><d:propstat><d:prop><d:getetag>&quot;def&quot;</d:getetag><d:getcontentlength>175404</d:getcontentlength><d:resourcetype/></d:prop></d:propstat></d:response></d:multistatus>
        """
        let l = Nextcloud.lesen(xml)
        XCTAssertEqual(l.map(\.name), ["Fußballplatz_Haus1_Pausenbelegung.pdf", "Fußballplatz_TH_Pausenbelegung.pdf"])
        XCTAssertEqual(l[0].etag, "abc123"); XCTAssertEqual(l[0].groesse, 163810); XCTAssertFalse(l[0].ordner)
        XCTAssertEqual(Nextcloud.planName(l[0].name), "Haus 1")
        XCTAssertEqual(Nextcloud.planName(l[1].name), "Turnhalle")
        XCTAssertEqual(Nextcloud(server: "https://cloudfiles.s5586.schuldock.de/", benutzer: "clevertouch", passwort: "x").url("DammAPP/Pläne")?.absoluteString,
                       "https://cloudfiles.s5586.schuldock.de/remote.php/dav/files/clevertouch/DammAPP/Pl%C3%A4ne")
        // volle WebDAV-Adresse samt Datenordner (Schuldock: ID ≠ Anmeldename)
        let voll = Nextcloud(server: "https://cloudfiles.s5586.schuldock.de/remote.php/dav/files/abc-1/NAS/cleverTouch/App Daten", benutzer: "abc-1", passwort: "x")
        XCTAssertEqual(voll.url("DammAPP/kuerzel.json")?.absoluteString, "https://cloudfiles.s5586.schuldock.de/remote.php/dav/files/abc-1/NAS/cleverTouch/App%20Daten/DammAPP/kuerzel.json")
        XCTAssertEqual(Nextcloud.cloudServer("https://cloudfiles.s5586.schuldock.de/remote.php/dav/files/abc-1/NAS", iserv: ""), "https://cloudfiles.s5586.schuldock.de/remote.php/dav/files/abc-1/NAS")
    }
}
