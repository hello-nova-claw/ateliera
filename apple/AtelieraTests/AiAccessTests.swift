import XCTest

@testable import Ateliera

// Which notes any AI or memory service may be given (#189). The rule and the config text
// are golden-matched to packages/domain/src/ai-access.test.ts; change both together.
@MainActor
final class AiAccessTests: XCTestCase {
  private func note(_ aiAccess: String, rooms: [String] = []) -> StudioNote {
    var note = StudioNote.capture(
      title: nil, body: "An invented line.", id: "n1", created: "2026-01-10T08:00:00.000+11:00")
    note.rooms = rooms
    note.privacy.aiAccess = aiAccess
    return note
  }

  func testMayReadGolden() {
    let closed = AiAccessConfig(readable: true, neverRooms: ["inbox"])
    struct Case {
      let name: String
      let note: StudioNote
      let config: AiAccessConfig
      let expected: Bool
    }
    let cases = [
      Case(name: "no mark", note: note("ask", rooms: ["uncharted"]), config: .open, expected: true),
      Case(name: "selected", note: note("selected"), config: .open, expected: true),
      Case(name: "scoped", note: note("scoped"), config: .open, expected: true),
      Case(
        name: "a note mark", note: note("never", rooms: ["uncharted"]), config: .open,
        expected: false),
      Case(name: "an unknown mark", note: note("sometimes"), config: .open, expected: false),
      Case(
        name: "a closed room", note: note("ask", rooms: ["inbox"]), config: closed, expected: false),
      Case(
        name: "one closed room of two", note: note("ask", rooms: ["uncharted", "inbox"]),
        config: closed, expected: false),
      Case(
        name: "an open mark in a closed room", note: note("scoped", rooms: ["inbox"]),
        config: closed, expected: false),
      Case(
        name: "another room", note: note("ask", rooms: ["uncharted"]), config: closed,
        expected: true),
      Case(name: "no room", note: note("ask"), config: closed, expected: true),
      Case(
        name: "an unreadable config", note: note("scoped"), config: .unreadable, expected: false),
    ]
    for test in cases {
      XCTAssertEqual(test.config.mayRead(test.note), test.expected, test.name)
    }
  }

  // Details explains why a note is kept, so it must not blame a room for a broken file.
  func testWhyANoteIsKept() {
    let closed = closing("inbox")
    XCTAssertNil(closed.closure(of: note("ask", rooms: ["wisdom-garden"])))
    XCTAssertEqual(closed.closure(of: note("ask", rooms: ["inbox"])), .room)
    XCTAssertEqual(closed.closure(of: note("never", rooms: ["inbox"])), .note)
    XCTAssertEqual(AiAccessConfig.unreadable.closure(of: note("ask")), .unreadable)
    XCTAssertEqual(AiAccessConfig.unreadable.closure(of: note("never")), .note)
  }

  // A closed room covers every note the person sees in it, however the note got there.
  func testAClosedLandscapeCoversEveryNoteOnItsBoard() {
    var anchored = note("ask", rooms: ["inbox"])
    anchored.lifeAreas = ["home"]
    anchored.landscapeAnchor = "vision"
    for subject in [
      note("ask", rooms: ["life-landscape"]), note("ask", rooms: ["landscape"]), anchored,
    ] {
      for key in ["landscape", "life-landscape"] {
        XCTAssertFalse(closing(key).mayRead(subject), "\(subject.rooms) with \(key) closed")
      }
      XCTAssertTrue(closing("uncharted").mayRead(subject))
    }

    var noArea = anchored
    noArea.lifeAreas = []
    XCTAssertTrue(closing("landscape").mayRead(noArea))
    var noAnchor = anchored
    noAnchor.landscapeAnchor = nil
    XCTAssertTrue(closing("landscape").mayRead(noAnchor))
  }

  func testAClosedIdentityStudioCoversAStatementKeptOnlyOnTheFoyer() {
    var onFoyer = note("ask", rooms: ["foyer"])
    onFoyer.cardType = "identity"
    XCTAssertFalse(closing("identity-studio").mayRead(onFoyer))
    onFoyer.cardType = "season"
    XCTAssertTrue(closing("identity-studio").mayRead(onFoyer))
  }

  // These rooms show a note by its type, whatever its `rooms` says.
  func testAClosedRoomCoversTheNotesItShowsByType() {
    var plain = note("ask", rooms: ["inbox"])
    plain.semanticType = "growth"
    var reflection = plain
    reflection.semanticType = "reflection"
    var celebration = plain
    celebration.semanticType = "celebration"
    var possibility = plain
    possibility.semanticType = "uncharted"
    var season = plain
    season.cardType = "season"
    for (room, subject) in [
      ("reflection-garden", reflection), ("reflection-garden", celebration),
      ("uncharted", possibility), ("current-season", season),
    ] {
      let name = "\(room): \(subject.semanticType) \(subject.cardType)"
      XCTAssertTrue(closing(room).mayRead(plain), name)
      XCTAssertFalse(closing(room).mayRead(subject), name)
      XCTAssertTrue(closing("wisdom-garden").mayRead(subject), name)
    }
  }

  // Every destination a capture can go to has a switch that closes it.
  func testClosingEveryRoomClosesEveryCaptureDestination() {
    let destinations: [CaptureDestination] =
      [
        .quickCapture, .landscape(lifeArea: "home", anchor: .vision, horizon: nil),
        .wisdom(kind: "insight", themes: [], source: nil, sourceNoteIds: nil),
        .uncharted(beyond: false), .uncharted(beyond: true), .celebration, .reflectionEntry,
      ] + FoyerSlot.allCases.map { .foyer($0) } + IdentitySection.allCases.map { .identity($0) }
    let everyRoom = AiAccessConfig(readable: true, neverRooms: AiAccessStore.rooms.map(\.key))
    for destination in destinations {
      var subject = note("ask", rooms: destination.metadata.rooms)
      subject.cardType = destination.metadata.cardType
      subject.semanticType = destination.metadata.semanticType
      XCTAssertFalse(everyRoom.mayRead(subject), "\(destination)")
    }
  }

  private func closing(_ rooms: String...) -> AiAccessConfig {
    AiAccessConfig(readable: true, neverRooms: rooms)
  }

  func testSerializeGolden() {
    XCTAssertEqual(
      AiAccessConfig.serialize([]), "{\n  \"version\": 1,\n  \"neverRooms\": []\n}\n")
    XCTAssertEqual(
      AiAccessConfig.serialize(["inbox", "uncharted"]),
      "{\n  \"version\": 1,\n  \"neverRooms\": [\n    \"inbox\",\n    \"uncharted\"\n  ]\n}\n")
  }

  func testParseGolden() {
    XCTAssertEqual(
      AiAccessConfig.parse(AiAccessConfig.serialize(["inbox"])),
      AiAccessConfig(readable: true, neverRooms: ["inbox"]))
    for text in [
      "{", "[]", "null", "{\"version\":2,\"neverRooms\":[]}", "{\"version\":1}",
      "{\"version\":1,\"neverRooms\":\"inbox\"}", "{\"version\":1,\"neverRooms\":[1]}",
      "{\"version\":true,\"neverRooms\":[]}",
    ] {
      XCTAssertEqual(AiAccessConfig.parse(text), .unreadable, text)
    }
  }

  // MARK: Store

  private func openStore() throws -> (URL, VaultStore) {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("ai-access-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let suite = "ai-access-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = VaultStore(discovering: false, defaults: defaults)
    try store.openForTesting(at: dir)
    return (dir, store)
  }

  func testNoVaultClosesEverything() {
    XCTAssertEqual(AiAccessStore(store: VaultStore(discovering: false)).config, .unreadable)
  }

  func testAVaultWithoutTheFileClosesNothing() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    XCTAssertEqual(AiAccessStore(store: store).config, .open)
  }

  func testClosingAndOpeningARoomIsSavedInTheVault() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    let access = AiAccessStore(store: store)

    XCTAssertTrue(access.setRoom("uncharted", keptFromAi: true))
    XCTAssertTrue(access.setRoom("inbox", keptFromAi: true))
    XCTAssertTrue(access.setRoom("inbox", keptFromAi: true))
    XCTAssertEqual(AiAccessStore(store: store).config.neverRooms, ["inbox", "uncharted"])

    XCTAssertTrue(access.setRoom("inbox", keptFromAi: false))
    XCTAssertEqual(
      try String(contentsOf: dir.appendingPathComponent(AiAccessConfig.path), encoding: .utf8),
      AiAccessConfig.serialize(["uncharted"]))
  }

  // Another tool may close the Landscape by the key its cards are saved under.
  func testARoomClosedByItsOtherKeyShowsAsClosedAndOpens() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    _ = store.writeRawFile(
      path: AiAccessConfig.path, text: AiAccessConfig.serialize(["inbox", "life-landscape"]),
      expectedHash: nil, createNew: true)
    let access = AiAccessStore(store: store)
    XCTAssertTrue(access.config.closes("landscape"))
    XCTAssertTrue(access.setRoom("landscape", keptFromAi: false))
    XCTAssertEqual(access.config.neverRooms, ["inbox"])
  }

  // The file can change under the app, through iCloud or the web app.
  func testAChangeFromElsewhereIsKept() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    let access = AiAccessStore(store: store)
    XCTAssertTrue(AiAccessStore(store: store).setRoom("uncharted", keptFromAi: true))

    XCTAssertTrue(access.setRoom("inbox", keptFromAi: true))
    XCTAssertEqual(access.config.neverRooms, ["inbox", "uncharted"])
  }

  func testABrokenFileClosesEverythingUntilItIsReplaced() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    _ = store.writeRawFile(
      path: AiAccessConfig.path, text: "{", expectedHash: nil, createNew: true)
    let access = AiAccessStore(store: store)
    XCTAssertEqual(access.config, .unreadable)
    XCTAssertFalse(access.setRoom("inbox", keptFromAi: false), "It must not guess the list")

    XCTAssertTrue(access.startAgain())
    XCTAssertEqual(access.config.neverRooms, AiAccessStore.rooms.map(\.key).sorted())
  }

  // A newer app's list, or one damaged past reading as text, must not be lost.
  func testStartingAgainKeepsACopyOfTheFileItReplaces() throws {
    for bytes in [Data("{\"version\":2}".utf8), Data([0xFF, 0x00, 0x7B])] {
      let (dir, store) = try openStore()
      defer { try? FileManager.default.removeItem(at: dir) }
      let file = dir.appendingPathComponent(AiAccessConfig.path)
      let folder = file.deletingLastPathComponent()
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try bytes.write(to: file)
      let access = AiAccessStore(store: store)
      XCTAssertEqual(access.config, .unreadable)

      XCTAssertTrue(access.startAgain())
      XCTAssertEqual(access.config.neverRooms, AiAccessStore.rooms.map(\.key).sorted())
      let copies = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        .filter { $0 != file.lastPathComponent }
      XCTAssertEqual(copies.count, 1)
      let copy = try XCTUnwrap(copies.first)
      XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(copy)), bytes)
      XCTAssertEqual(PortableManifest.disposition(".studio/config/\(copy)"), .include)

      // The same damage again reuses the copy rather than failing on it.
      try bytes.write(to: file)
      XCTAssertTrue(access.startAgain())
      XCTAssertTrue(access.config.readable)
    }
  }

  func testStartingAgainLeavesAListThatHasBecomeReadable() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent(AiAccessConfig.path)
    _ = store.writeRawFile(
      path: AiAccessConfig.path, text: "{", expectedHash: nil, createNew: true)
    let access = AiAccessStore(store: store)
    try Data(AiAccessConfig.serialize(["inbox"]).utf8).write(to: file)

    XCTAssertTrue(access.startAgain())
    XCTAssertEqual(access.config.neverRooms, ["inbox"])
  }

  // The bytes judged unreadable are the only ones it may replace.
  func testAListThatArrivesWhileStartingAgainIsKept() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    _ = store.writeRawFile(
      path: AiAccessConfig.path, text: AiAccessConfig.serialize(["inbox"]), expectedHash: nil,
      createNew: true)
    let access = AiAccessStore(store: store)

    XCTAssertFalse(access.replace(unreadable: Data("{".utf8)))
    XCTAssertEqual(access.config.neverRooms, ["inbox"])
  }

  func testAFolderThatCannotBeOpenedKeepsEveryRoomClosed() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    XCTAssertTrue(AiAccessStore(store: store).setRoom("inbox", keptFromAi: true))
    let folder = dir.appendingPathComponent(".studio/config").path
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
    }

    XCTAssertNil(store.fileExists(path: AiAccessConfig.path))
    XCTAssertEqual(AiAccessStore(store: store).config, .unreadable)
    XCTAssertFalse(AiAccessStore(store: store).startAgain())
  }

  func testAnUnreadableNoteElsewhereDoesNotStopStartingAgain() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    _ = store.writeRawFile(
      path: AiAccessConfig.path, text: "{", expectedHash: nil, createNew: true)
    try Data([0xFF, 0xFE]).write(to: dir.appendingPathComponent("damaged.md"))
    let access = AiAccessStore(store: store)

    XCTAssertTrue(access.startAgain())
    XCTAssertEqual(access.config.neverRooms, AiAccessStore.rooms.map(\.key).sorted())
    XCTAssertEqual(
      store.readFileBytes(path: AiAccessStore.copyPath(for: Data("{".utf8))), Data("{".utf8))
  }

  func testNothingIsReplacedWhenTheCopyCannotBeKept() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    let bytes = Data([0xFF, 0x00, 0x7B])
    let file = dir.appendingPathComponent(AiAccessConfig.path)
    // A folder where the copy would go, so writing it fails.
    let copy = dir.appendingPathComponent(AiAccessStore.copyPath(for: bytes))
    try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
    try bytes.write(to: file)
    let access = AiAccessStore(store: store)

    XCTAssertFalse(access.startAgain())
    XCTAssertEqual(try Data(contentsOf: file), bytes)
    XCTAssertEqual(access.config, .unreadable)
  }

  func testNothingIsReplacedWhenTheFileCannotBeRead() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    // A folder in its place exists, but has no bytes to copy.
    let file = dir.appendingPathComponent(AiAccessConfig.path)
    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
    let access = AiAccessStore(store: store)

    XCTAssertFalse(access.startAgain())
    XCTAssertEqual(access.config, .unreadable)
    var isFolder: ObjCBool = false
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder))
    XCTAssertTrue(isFolder.boolValue)
  }

  func testStartingAgainAfterTheFileHasGoneClosesEveryRoom() throws {
    let (dir, store) = try openStore()
    defer { try? FileManager.default.removeItem(at: dir) }
    XCTAssertTrue(AiAccessStore(store: store).startAgain())
    XCTAssertEqual(
      AiAccessStore(store: store).config.neverRooms, AiAccessStore.rooms.map(\.key).sorted())
  }

  func testStartingAgainWithNoVaultFails() {
    XCTAssertFalse(AiAccessStore(store: VaultStore(discovering: false)).startAgain())
  }

  func testEveryRoomThatHoldsNotesIsOfferedOnce() {
    XCTAssertEqual(
      AiAccessStore.rooms.map(\.key),
      [
        "reflection-garden", "inbox", "wisdom-garden", "landscape", "identity-studio",
        "uncharted", "current-season",
      ])
    XCTAssertEqual(AiAccessStore.rooms[1].title, "Inbox and Journal")
  }

  // MARK: The note's own mark

  func testKeepingANoteFromAiAndBack() {
    var privacy = NotePrivacy(sensitivity: "private", aiAccess: "scoped")
    XCTAssertFalse(privacy.keptFromAi)
    privacy.keptFromAi = true
    XCTAssertEqual(privacy.aiAccess, "never")
    privacy.keptFromAi = false
    XCTAssertEqual(privacy.aiAccess, "ask", "Opening a note again goes back to asking each time")
  }

  func testLeavingTheMarkAloneKeepsItsValue() {
    var privacy = NotePrivacy(sensitivity: "private", aiAccess: "scoped")
    privacy.keptFromAi = false
    XCTAssertEqual(privacy.aiAccess, "scoped")
  }

  func testAnUnknownMarkShowsAsKeptFromAi() {
    XCTAssertTrue(NotePrivacy(sensitivity: "private", aiAccess: "sometimes").keptFromAi)
  }
}
