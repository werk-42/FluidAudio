import Foundation
import XCTest

@testable import FluidAudio

final class CohereNamesTests: XCTestCase {

    private let vocabulary = [
        0: "\u{2581}Lai", 1: "\u{2581}Lei", 2: "ka", 3: "ca", 4: "\u{2581}and", 5: "\u{2581}Test", 6: "\u{2581}fl",
        7: "ight",
    ]

    private func likeliest(_ values: [Int: Float], after written: [Int], names: [String] = ["Leica"]) -> Int? {
        let logits = (0..<8).map { values[$0] ?? -20 }
        let plain = logits.indices.max { logits[$0] < logits[$1] } ?? 0
        return CohereNames(names, vocabulary: vocabulary)?.likeliest(logits, plain: plain, after: written)
    }

    func testANameNearlyHeardIsWritten() {
        XCTAssertEqual(likeliest([0: 10, 1: 8], after: [4]), 1)
        XCTAssertEqual(likeliest([2: 10, 3: 7], after: [4, 1]), 3)
    }

    func testANameNobodySaidDoesNotBegin() {
        XCTAssertEqual(likeliest([4: 10, 1: 5], after: [4]), 4)
    }

    func testAPieceOfANameIsNoneInAnotherWord() {
        XCTAssertEqual(likeliest([2: 10, 3: 9], after: [4, 0]), 2)
    }

    func testANameOfTwoWordsIsCarriedOverTheSpace() {
        XCTAssertEqual(likeliest([4: 10, 6: 7], after: [5], names: ["Test flight"]), 6)
    }

    func testNoNamesNoLeaning() {
        XCTAssertNil(CohereNames([], vocabulary: vocabulary))
    }
}
