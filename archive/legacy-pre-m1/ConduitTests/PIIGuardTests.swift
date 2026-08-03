import XCTest
@testable import Conduit

final class PIIGuardTests: XCTestCase {
    
    func testEmailIsDetected() {
        let text = "Contact me at john.doe@example.com"
        let analysis = PIIGuard.containsPII(text)
        XCTAssertTrue(analysis.hasPII)
        XCTAssertTrue(analysis.findings.contains { $0.type == .email })
    }
    
    func testCreditCardIsDetected() {
        let text = "Card: 4111-1111-1111-1111"
        let analysis = PIIGuard.containsPII(text)
        XCTAssertTrue(analysis.hasPII)
        XCTAssertTrue(analysis.findings.contains { $0.type == .creditCard })
    }
    
    func testPhoneNumberIsDetected() {
        let text = "Call me at (555) 123-4567"
        let analysis = PIIGuard.containsPII(text)
        XCTAssertTrue(analysis.hasPII)
        XCTAssertTrue(analysis.findings.contains { $0.type == .phone })
    }
    
    func testCleanTextPassesThrough() {
        let text = "The project deadline is next Friday."
        let analysis = PIIGuard.containsPII(text)
        XCTAssertFalse(analysis.hasPII)
        XCTAssertEqual(analysis.findings.count, 0)
    }
    
    func testMultiplePIITypesAreAllRedacted() {
        let text = "Email john@example.com or call 555-123-4567"
        let analysis = PIIGuard.containsPII(text)
        XCTAssertTrue(analysis.hasPII)
        XCTAssertTrue(analysis.findings.contains { $0.type == .email })
        XCTAssertTrue(analysis.findings.contains { $0.type == .phone })
    }
    
    func testRedactEmail() {
        let text = "Contact me at john.doe@example.com"
        let redacted = PIIGuard.redact(text)
        XCTAssertFalse(redacted.contains("john.doe@example.com"))
        XCTAssertTrue(redacted.contains("[EMAIL_REDACTED]"))
    }
    
    func testRedactPhone() {
        let text = "Call me at (555) 123-4567"
        let redacted = PIIGuard.redact(text)
        XCTAssertFalse(redacted.contains("(555) 123-4567"))
        XCTAssertTrue(redacted.contains("[PHONE_REDACTED]"))
    }
    
    func testCleanTextRedactPassesThrough() {
        let text = "The project deadline is next Friday."
        let redacted = PIIGuard.redact(text)
        XCTAssertEqual(redacted, text)
    }
}
