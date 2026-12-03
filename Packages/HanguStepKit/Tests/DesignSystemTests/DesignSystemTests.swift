@testable import DesignSystem
import XCTest

final class DesignSystemTests: XCTestCase {
    func testViewStateValueAndLoading() {
        XCTAssertEqual(ViewState<Int>.loaded(3).value, 3)
        XCTAssertNil(ViewState<Int>.loading.value)
        XCTAssertTrue(ViewState<Int>.loading.isLoading)
        XCTAssertFalse(ViewState<Int>.failed(message: "x").isLoading)
    }

    func testCircledNumbersFollowTOPIKConvention() {
        XCTAssertEqual(CircledNumber.label(for: 0), "①")
        XCTAssertEqual(CircledNumber.label(for: 3), "④")
        XCTAssertEqual(CircledNumber.label(for: 19), "⑳")
        XCTAssertEqual(CircledNumber.label(for: 20), "21")
        XCTAssertEqual(CircledNumber.label(for: -1), "0")
    }

    func testScriptLineSpacingOnlyForKhmer() {
        XCTAssertEqual(Script.khmer.lineSpacing, 4)
        XCTAssertEqual(Script.hangul.lineSpacing, 0)
        XCTAssertEqual(Script.latin.lineSpacing, 0)
    }

    func testBlankInPromptIsSpokenAsWord() {
        XCTAssertEqual(HangulText.spokenForm(of: "다리가 아파서 ______ 걸어요."), "다리가 아파서 빈칸 걸어요.")
        XCTAssertEqual(HangulText.spokenForm(of: "학교_에"), "학교_에")
        XCTAssertEqual(HangulText.spokenForm(of: "학교"), "학교")
    }

    func testHighlightedPartsAreUnderlinedEverywhereTheyOccur() {
        let marked = HangulText.marked("저는 가요 그리고 가요", ["가요", "", "없는 말"])
        let underlined = marked.runs.filter { $0.underlineStyle != nil }.map { String(marked[$0.range].characters) }
        XCTAssertEqual(underlined, ["가요", "가요"])
        XCTAssertEqual(String(marked.characters), "저는 가요 그리고 가요", "the text itself is unchanged")
        XCTAssertTrue(HangulText.marked("저는 가요", []).runs.allSatisfy { $0.underlineStyle == nil })
    }
}
