import XCTest

@testable import Ateliera

// What leaves the device when an entry is shared (#279), and what never does.
final class MemoryEntryTests: XCTestCase {
  func testItSaysWhatTheEntryIsThenItsTitleAndText() throws {
    var note = MemoryFixture.note("The gate was open.")
    note.title = "A walk"
    let entry = try XCTUnwrap(MemoryFixture.entry(note))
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
      try XCTUnwrap(MemoryFixture.entry($0)?.parts.first)
    }
    XCTAssertTrue(openings[0].hasPrefix("A dream, from my Ateliera journal. It didn't happen."))
    for opening in openings.dropFirst() {
      XCTAssertTrue(opening.contains("It hasn't happened."), opening)
    }
  }

  func testANoteKeptFromAiCannotBecomeAnEntry() {
    var marked = MemoryFixture.note()
    marked.privacy.aiAccess = "never"
    XCTAssertNil(MemoryFixture.entry(marked))
    let closed = AiAccessConfig(readable: true, neverRooms: ["inbox"])
    XCTAssertNil(MemoryFixture.entry(access: closed))
    XCTAssertNil(MemoryFixture.entry(access: .unreadable))
  }

  func testAnEmptyEntryCannotBeShared() {
    XCTAssertNil(MemoryFixture.entry(MemoryFixture.note("  \n")))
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
      // What is left after a line break can be too long for the next character.
      "\naaaaaaaaa👩‍👩‍👧",
      // One character can be longer than a whole part.
      "a\ne" + String(repeating: "\u{301}", count: 24) + "b",
    ]
    for text in texts {
      let parts = MemoryEntry.split(text, limit: 10)
      XCTAssertEqual(parts.joined(), text)
      for part in parts { XCTAssertLessThanOrEqual(part.unicodeScalars.count, 10, part) }
    }
    XCTAssertEqual(MemoryEntry.split("one\ntwo\nthree", limit: 9), ["one\ntwo\n", "three"])
  }
}
