import XCTest

@testable import ProtemCore

final class LogBufferTests: XCTestCase {
  func testChunkingCommitsOnlyCompleteLines() {
    let buffer = LogBuffer()
    buffer.append(Data("one\ntwo".utf8))
    XCTAssertEqual(buffer.lines.map(\.text), ["one"])
    XCTAssertEqual(buffer.pendingPartial, "two")
    buffer.append(Data("\nthree\n".utf8))
    XCTAssertEqual(buffer.lines.map(\.text), ["one", "two", "three"])
    XCTAssertEqual(buffer.pendingPartial, "")
    XCTAssertEqual(buffer.committedText, "one\ntwo\nthree\n")
    XCTAssertEqual(buffer.firstID, 0)
    XCTAssertEqual(buffer.lastID, 2)
  }

  func testEmptyLinesPreserved() {
    let buffer = LogBuffer()
    buffer.append(Data("a\n\nb\n".utf8))
    XCTAssertEqual(buffer.lines.map(\.text), ["a", "", "b"])
  }

  func testPartialUTF8HeldUntilComplete() {
    let buffer = LogBuffer()
    // First two bytes of U+00E9 (é = 0xC3 0xA9), then the rest + newline.
    buffer.append(Data([0xC3]))
    XCTAssertTrue(buffer.lines.isEmpty)
    buffer.append(Data([0xA9, 0x0A]))
    XCTAssertEqual(buffer.lines.map(\.text), ["é"])
  }

  func testTruncatedLeadByteAtEndHeldBack() {
    let buffer = LogBuffer()
    var bytes = Data("ok\n".utf8)
    bytes.append(contentsOf: [0xF0, 0x9F])  // partial 4-byte emoji, no newline
    buffer.append(bytes)
    XCTAssertEqual(buffer.lines.map(\.text), ["ok"])
    // A newline ends the pending line; the incomplete bytes are
    // lossily decoded into it (documented behaviour).
    buffer.append(Data("\n".utf8))
    XCTAssertEqual(buffer.lines.count, 2)
    XCTAssertEqual(buffer.lines.first?.text, "ok")
  }

  func testFlushPartialCommitsTrailingLine() {
    let buffer = LogBuffer()
    XCTAssertFalse(buffer.flushPartial())
    buffer.append(Data("tail".utf8))
    XCTAssertTrue(buffer.flushPartial())
    XCTAssertEqual(buffer.lines.map(\.text), ["tail"])
    XCTAssertFalse(buffer.flushPartial())
  }

  func testResetKeepsIDsMonotonic() {
    let buffer = LogBuffer()
    buffer.append(Data("a\n".utf8))
    buffer.reset()
    XCTAssertTrue(buffer.isEmpty)
    buffer.append(Data("b\n".utf8))
    XCTAssertEqual(buffer.lines, [LogLine(id: 1, text: "b")])
  }

  func testTrimKeepsLastN() {
    let buffer = LogBuffer()
    buffer.append(Data("1\n2\n3\n4\n".utf8))
    buffer.trim(keepLast: 2)
    XCTAssertEqual(buffer.lines.map(\.text), ["3", "4"])
    buffer.trim(keepLast: 5)  // no-op when within limit
    XCTAssertEqual(buffer.lines.count, 2)
  }

  func testLoadInitialKeepsFirstLine() {
    let buffer = LogBuffer()
    buffer.loadInitial(Data("partial first\nsecond\n".utf8))
    XCTAssertEqual(buffer.lines.map(\.text), ["partial first", "second"])
  }

  func testLoadInitialKeepsUnterminatedFirstLineAsPending() {
    let buffer = LogBuffer()
    buffer.loadInitial(Data("only line".utf8))
    XCTAssertTrue(buffer.lines.isEmpty)
    XCTAssertEqual(buffer.pendingPartial, "only line")
  }

  func testAppendLineBypassesSplitting() {
    let buffer = LogBuffer()
    buffer.appendLine("--- separator ---")
    XCTAssertEqual(buffer.lines.map(\.text), ["--- separator ---"])
  }
}
