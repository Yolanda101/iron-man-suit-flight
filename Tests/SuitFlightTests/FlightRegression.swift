#if SUIT_CHECKS
import Foundation

// The standalone runner is sequential and needs no Xcode test libraries.
class FlightRegression {
    static var assertions = 0
    static var failures = 0

    static func check(_ ok: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        assertions += 1
        if !ok {
            failures += 1
            print("\(file):\(line): \(message)")
        }
    }
}
#else
import XCTest

class FlightRegression: XCTestCase {
    static func check(_ ok: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(ok, message, file: file, line: line)
    }
}
#endif
