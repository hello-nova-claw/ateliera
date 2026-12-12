import XCTest

@testable import Ateliera

// What leaves the device when an entry is shared (#279), and what never does.
final class MemoryEntryTests: XCTestCase {
  func testItSaysWhatTheEntryIsThenItsTitleAndText() throws {
    var note = MemoryFixture.note("The gate was open.")
    note.title = "A walk"
    let entry = try XCTUnwrap(MemoryEntry(note: note, access: .open))
    XCTAssertEqual(
      entry.parts, ["An entry from my Ateliera journal.\n\nA walk\n\nThe gate was open."])
    XCTAssertEqual(entry.written, NoteTime.instant("2026-01-09T21:00:00.000Z"))
  }

  func testAnythingImaginedSaysItHasNotHappened() throws {
    var dream = MemoryFixture.note()
    dream.resurfaceKind = "dream"
    var possibility = MemoryFixture.note()
    possibility.cardType = "possibility"
    var vision = MemoryFixture.note()
    vision.cardType = "vision"
    let openings = try [dream, possibility, vision].map {
      try XCTUnwrap(MemoryEntry(note: $0, access: .open)?.parts.first)
    }
    XCTAssertTrue(openings[0].hasPrefix("A dream, from my Ateliera journal. It didn't happen."))
    for opening in openings.dropFirst() {
      XCTAssertTrue(opening.contains("It hasn't happened."), opening)
    }
  }

  func testANoteKeptFromAiCannotBecomeAnEntry() {
    var marked = MemoryFixture.note()
    marked.privacy.aiAccess = "never"
    XCTAssertNil(MemoryEntry(note: marked, access: .open))
    let closed = AiAccessConfig(readable: true, neverRooms: ["inbox"])
    XCTAssertNil(MemoryEntry(note: MemoryFixture.note(), access: closed))
    XCTAssertNil(MemoryEntry(note: MemoryFixture.note(), access: .unreadable))
  }

  func testAnEmptyEntryCannotBeShared() {
    XCTAssertNil(MemoryEntry(note: MemoryFixture.note("  \n"), access: .open))
  }

  func testADateInTheFutureBecomesNow() throws {
    let now = try XCTUnwrap(NoteTime.instant("2026-01-01T00:00:00.000Z"))
    XCTAssertEqual(
      MemoryEntry(note: MemoryFixture.note(), access: .open, now: now)?.written, now)
  }

  func testSplittingLosesNothingAndKeepsToTheLimit() {
    let texts = [
      "short", "one\ntwo\nthree\nfour", String(repeating: "a", count: 35),
      "a line\r\nwith returns\r\n and more", String(repeating: "👩‍👩‍👧 ", count: 9),
    ]
    for text in texts {
      let parts = MemoryEntry.split(text, limit: 10)
      XCTAssertEqual(parts.joined(), text)
      for part in parts { XCTAssertLessThanOrEqual(part.unicodeScalars.count, 10, part) }
    }
    XCTAssertEqual(MemoryEntry.split("one\ntwo\nthree", limit: 9), ["one\ntwo\n", "three"])
  }
}
