import XCTest
import ConduitCore

final class ConduitMarkGeometryTests: XCTestCase {
    func testMarkGeometryFitsCanvas() {
        let geometry = ConduitMarkGeometry(size: 44, inset: 5)

        XCTAssertGreaterThanOrEqual(geometry.arcBounds.minX, 0)
        XCTAssertGreaterThanOrEqual(geometry.arcBounds.minY, 0)
        XCTAssertLessThanOrEqual(geometry.arcBounds.maxX, 44)
        XCTAssertLessThanOrEqual(geometry.arcBounds.maxY, 44)
        XCTAssertEqual(geometry.dotFrame.midX, 22, accuracy: 0.01)
        XCTAssertEqual(geometry.dotFrame.midY, 22, accuracy: 0.01)
    }

    func testMotionPolicyHonorsReducedMotionAndOffline() {
        XCTAssertFalse(ConduitMarkMotionPolicy.animates(state: .responding, reduceMotion: true))
        XCTAssertFalse(ConduitMarkMotionPolicy.animates(state: .offline, reduceMotion: false))
        XCTAssertTrue(ConduitMarkMotionPolicy.animates(state: .thinking, reduceMotion: false))
    }
}
