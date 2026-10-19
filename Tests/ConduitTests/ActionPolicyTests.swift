@testable import Conduit
import Testing

@Suite struct ActionPolicyTests {
    @Test func r4IsHardBlocked() {
        #expect(ActionPolicy.isHardBlocked(.r4High))
    }
}
