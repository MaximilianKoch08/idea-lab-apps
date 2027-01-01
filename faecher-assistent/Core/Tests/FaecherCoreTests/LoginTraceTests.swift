import XCTest
@testable import FaecherCore

final class LoginTraceTests: XCTestCase {
    func testSaysWhereButNothingSecret() {
        XCTAssertEqual(LoginTrace.place(URL(string: "https://login.tum.de/idp/profile/SAML2/Redirect/SSO?execution=e1s2"), method: "POST"), "POST login.tum.de/SSO e1s2")
        XCTAssertEqual(LoginTrace.place(URL(string: "https://login.tum.de/idp/profile/SAML2/Redirect/SSO?SAMLRequest=geheim&RelayState=x")), "login.tum.de/SSO")
        XCTAssertEqual(LoginTrace.place(URL(string: "https://sso.example.de/auth?execution=3f2a9c1e-geheim&session_code=abc"), method: "GET"), "GET sso.example.de/auth")
        XCTAssertEqual(LoginTrace.place(URL(string: "https://moodle.example.de")), "moodle.example.de/")
        XCTAssertEqual(LoginTrace.place(URL(string: "https://idp.example.de/idp/SSO;jsessionid=6A3F99?x=1")), "idp.example.de/SSO")
        XCTAssertEqual(LoginTrace.place(URL(string: "https://idp.example.de/login/3f2a9c1e77b2d4")), "idp.example.de/…")
        XCTAssertEqual(LoginTrace.place(nil), "?")
    }

    func testKeepsTheEnd() {
        var t = LoginTrace(timeZone: TimeZone(identifier: "Europe/Berlin")!)
        for i in 1...40 { t.note("Schritt \(i)", at: Date(timeIntervalSince1970: 1_798_826_700 + Double(i))) }
        XCTAssertEqual(t.lines.count, 24)
        XCTAssertEqual(t.lines.last, "19:05:40 Schritt 40")
        XCTAssertTrue(t.text.hasPrefix("19:05:17 Schritt 17\n"))
    }

    func testDeadEnds() {
        for s in ["TUM Login - Ungültige Anfrage", "Web Login Service - Stale Request", "TUM Login - Invalid Request", "opensaml::FatalProfileException"] { XCTAssertTrue(LoginTrace.isDeadEnd(s), s) }
        for s in ["TUM Shibboleth IdP - Login", "TUM Login - Loading Session Information", "Anmelden bei 'TUM-Moodle'", "Benutzername oder Passwort falsch"] { XCTAssertFalse(LoginTrace.isDeadEnd(s), s) }
    }
}
