import Domain
import Foundation
@testable import Persistence
import XCTest

/// Loading and validating the private past-paper pack (ADR-017).
final class BundledPastPapersTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pastpapers-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("audio"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ json: String, name: String = "83-II-listening.json") throws {
        try Data(json.utf8).write(to: directory.appendingPathComponent(name))
    }

    private static func paper(answer: Int = 2, options: String = #"["가","나","다","라"]"#, number2: Int = 22) -> String {
        """
        {"id":"83-II-listening","title":"제83회 TOPIK II 듣기","items":[
          {"id":"21-22","audio":"audio/83-21.m4a","script":"여자: 교수님.\\n남자: 네.","questions":[
            {"number":21,"instruction":"남자의 중심 생각으로 가장 알맞은 것을 고르십시오.","options":\(options),"answer":\(answer)},
            {"number":\(number2),"instruction":"들은 내용과 같은 것을 고르십시오.","options":["가","나","다","라"],"answer":4}]}]}
        """
    }

    func testMissingPackIsEmpty() throws {
        let papers = try BundledPastPapers(directory: directory.appendingPathComponent("nothing")).load()
        XCTAssertTrue(papers.isEmpty)
    }

    func testLoadsPaperWithZeroBasedAnswersAndAudio() throws {
        try write(Self.paper())
        try Data().write(to: directory.appendingPathComponent("audio/83-21.m4a"))
        let papers = try BundledPastPapers(directory: directory).load()
        XCTAssertEqual(papers.count, 1)
        let item = try XCTUnwrap(papers.first?.items.first)
        XCTAssertEqual(item.questions.map(\.answer), [1, 3])
        XCTAssertEqual(item.audio?.lastPathComponent, "83-21.m4a")
        XCTAssertEqual(papers.first?.questionCount, 2)
    }

    func testMissingAudioLeavesItemWithoutRecording() throws {
        try write(Self.paper())
        XCTAssertNil(try BundledPastPapers(directory: directory).load().first?.items.first?.audio)
    }

    func testRejectsBadAnswerOptionsAndDuplicates() throws {
        try write(Self.paper(answer: 5))
        XCTAssertThrowsError(try BundledPastPapers(directory: directory).load())
        try write(Self.paper(options: #"["가","나","다"]"#))
        XCTAssertThrowsError(try BundledPastPapers(directory: directory).load())
        try write(Self.paper(number2: 21))
        XCTAssertThrowsError(try BundledPastPapers(directory: directory).load())
    }
}
