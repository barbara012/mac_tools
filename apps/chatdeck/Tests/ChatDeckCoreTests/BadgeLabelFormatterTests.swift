import ChatDeckCore
import Foundation
import XCTest

final class BadgeLabelFormatterTests: XCTestCase {
    func testExtractFromLaunchServicesStatusLabelDict() {
        XCTAssertEqual(BadgeLabelFormatter.extractFromStatusLabel(["label": "1"]), "1")
        XCTAssertEqual(BadgeLabelFormatter.extractFromStatusLabel(["label": 7]), "7")
        XCTAssertEqual(BadgeLabelFormatter.extractFromStatusLabel(["label": "99"]), "99")
        XCTAssertEqual(BadgeLabelFormatter.extractFromStatusLabel(["label": "128"]), "99+")
        XCTAssertEqual(BadgeLabelFormatter.extractFromStatusLabel(["label": "99+"]), "99+")
        XCTAssertEqual(BadgeLabelFormatter.extractFromStatusLabel(["label": "•"]), "•")
        XCTAssertNil(BadgeLabelFormatter.extractFromStatusLabel(["label": ""]))
        XCTAssertNil(BadgeLabelFormatter.extractFromStatusLabel(["label": "0"]))
        XCTAssertNil(BadgeLabelFormatter.extractFromStatusLabel(["label": 0]))
        XCTAssertNil(BadgeLabelFormatter.extractFromStatusLabel(nil))
    }

    func testLocalizedDockLabelExtraction() {
        XCTAssertEqual(BadgeLabelFormatter.normalize("3 个新项目"), "3")
        XCTAssertEqual(BadgeLabelFormatter.normalize("120 unread"), "99+")
        XCTAssertNil(BadgeLabelFormatter.normalize("0 个新项目"))
        XCTAssertEqual(BadgeLabelFormatter.normalize("new"), "•")
    }

    func testCombinedBadgeAggregation() {
        XCTAssertNil(BadgeLabelFormatter.combinedBadge(from: []))
        XCTAssertEqual(BadgeLabelFormatter.combinedBadge(from: ["1"]), "1")
        XCTAssertEqual(BadgeLabelFormatter.combinedBadge(from: ["1", "5", "12"]), "18")
        XCTAssertEqual(BadgeLabelFormatter.combinedBadge(from: ["60", "50"]), "99+")
        XCTAssertEqual(BadgeLabelFormatter.combinedBadge(from: ["1", "99+"]), "99+")
        XCTAssertEqual(BadgeLabelFormatter.combinedBadge(from: ["•"]), "•")
        XCTAssertEqual(BadgeLabelFormatter.combinedBadge(from: ["•", "4"]), "4")
    }
}
