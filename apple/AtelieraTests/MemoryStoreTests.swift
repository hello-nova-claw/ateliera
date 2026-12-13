import XCTest

@testable import Ateliera

// Sharing an entry, the record of it, and taking it back (#279).
@MainActor
final class MemoryStoreTests: XCTestCase {
  private struct Setup {
    let dir: URL
    let store: VaultStore
    let service: StubMemory
    let vault: StubVault
    let memory: MemoryStore
    let path: String
    let defaults: UserDefaults
  }

  private func makeSetup(connected: Bool = true) throws -> Setup {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("memory-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    let suite = "memory-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = VaultStore(discovering: false, defaults: defaults)
    try store.openForTesting(at: dir)
    XCTAssertTrue(
      store.capture(
        title: nil, body: "An invented line.", room: "uncharted", cardType: "possibility",
        semanticType: "uncharted"))
    let path = try XCTUnwrap(store.notes.first?.id)
    let service = StubMemory()
    let vault = StubVault()
    let memory = MemoryStore(store: store, service: service, vault: vault, defaults: defaults)
    if connected { try memory.connect(MemoryFixture.connection()) }
    return Setup(
      dir: dir, store: store, service: service, vault: vault, memory: memory, path: path,
      defaults: defaults)
  }

  private func entry(_ setup: Setup) throws -> MemoryEntry {
    let note = try XCTUnwrap(setup.store.beginEdit(path: setup.path)).note
    return try XCTUnwrap(MemoryFixture.entry(note))
  }

  private func assertShareThrows(
    _ expected: MemoryError, _ setup: Setup, line: UInt = #line
  ) async throws {
    let entry = try entry(setup)
    do {
      try await setup.memory.share(entry, from: setup.path)
      XCTFail("Expected \(expected)", line: line)
    } catch {
      XCTAssertEqual(error as? MemoryError, expected, line: line)
    }
  }

  func testAVaultWithItsOwnDefaultsLeavesTheAppsAlone() throws {
    let setup = try makeSetup()
    // The end of the folder's name is in every key kept for a vault, however it's encoded.
    let vault = setup.dir.lastPathComponent.suffix(12)
    func keys(_ defaults: [String: Any]) -> [String] { defaults.keys.filter { $0.contains(vault) } }
    XCTAssertEqual(keys(UserDefaults.standard.dictionaryRepresentation()), [])
    XCTAssertEqual(keys(setup.defaults.dictionaryRepresentation()).count, 2)
  }

  func testSharingSendsTheEntryAndRecordsItWithoutItsTextOrTheKey() async throws {
    let setup = try makeSetup()
    let entry = try entry(setup)
    try await setup.memory.share(entry, from: setup.path)
    XCTAssertEqual(Array(setup.service.copies.values), [entry])

    setup.memory.loadRecord()
    let copy = try XCTUnwrap(setup.memory.shared?.first)
    XCTAssertEqual(setup.service.copies.keys.first, copy.session)
    XCTAssertEqual(copy.workspace, "garden")
    XCTAssertEqual(copy.address, "memory.example")
    XCTAssertFalse(copy.session.contains(copy.noteId))
    let text = try XCTUnwrap(setup.store.readRawFile(path: ShareRecord.path)?.text)
    for secret in ["An invented line", MemoryFixture.key, "Robin", "Wren"] {
      XCTAssertFalse(text.contains(secret), secret)
    }
  }

  func testTheRecordIsExported() async throws {
    let setup = try makeSetup()
    try await setup.memory.share(entry(setup), from: setup.path)
    let plan = VaultExporter.plan(store: setup.store)
    XCTAssertTrue("\(plan)".contains(ShareRecord.path))
  }

  func testNothingIsSentWithoutAConnection() async throws {
    let setup = try makeSetup(connected: false)
    try await assertShareThrows(.notConnected, setup)
    XCTAssertEqual(setup.service.calls, 0)
  }

  // The preview was made while the note was open; by the time it is confirmed it isn't.
  func testANoteClosedAfterThePreviewIsNotSent() async throws {
    let setup = try makeSetup()
    let editable = try XCTUnwrap(setup.store.beginEdit(path: setup.path))
    var note = editable.note
    note.privacy.keptFromAi = true
    let stale = try entry(setup)
    XCTAssertTrue(setup.store.saveEdit(editable, updatedNote: note))
    do {
      try await setup.memory.share(stale, from: setup.path)
      XCTFail("Expected the share to be refused")
    } catch {
      XCTAssertEqual(error as? MemoryError, .keptFromAi)
    }
    XCTAssertEqual(setup.service.calls, 0)
  }

  func testARoomClosedAfterThePreviewIsNotSent() async throws {
    let setup = try makeSetup()
    XCTAssertTrue(AiAccessStore(store: setup.store).setRoom("uncharted", keptFromAi: true))
    try await assertShareThrows(.keptFromAi, setup)
    XCTAssertEqual(setup.service.calls, 0)
  }

  // Closed while the service was still making the session, after the first check had passed.
  func testARoomClosedWhileSharingIsNotSent() async throws {
    let setup = try makeSetup()
    setup.service.beforeSending = {
      XCTAssertTrue(AiAccessStore(store: setup.store).setRoom("uncharted", keptFromAi: true))
    }
    try await assertShareThrows(.keptFromAi, setup)
    XCTAssertTrue(setup.service.copies.isEmpty)
    XCTAssertEqual(setup.memory.shared, [])
  }

  func testAnUnreadableRecordStopsSharingAndIsLeftAlone() async throws {
    let setup = try makeSetup()
    XCTAssertNotNil(
      setup.store.writeRawFile(
        path: ShareRecord.path, text: "{\"version\":2}", expectedHash: nil, createNew: true))
    try await assertShareThrows(.recordUnreadable, setup)
    XCTAssertEqual(setup.service.calls, 0)
    XCTAssertEqual(setup.store.readRawFile(path: ShareRecord.path)?.text, "{\"version\":2}")
  }

  func testSharingAgainReplacesTheCopy() async throws {
    let setup = try makeSetup()
    try await setup.memory.share(entry(setup), from: setup.path)
    let first = try XCTUnwrap(setup.memory.shared?.first?.session)
    try await setup.memory.share(entry(setup), from: setup.path)
    XCTAssertEqual(setup.service.copies.count, 1)
    XCTAssertNil(setup.service.copies[first])
    XCTAssertEqual(setup.memory.shared?.map(\.session), Array(setup.service.copies.keys))
  }

  func testStoppingDeletesTheCopyThenTheRecord() async throws {
    let setup = try makeSetup()
    try await setup.memory.share(entry(setup), from: setup.path)
    let copy = try XCTUnwrap(setup.memory.shared?.first)
    try await setup.memory.stopSharing(copy)
    XCTAssertTrue(setup.service.copies.isEmpty)
    XCTAssertEqual(setup.memory.shared, [])
  }

  func testAFailedDeleteLeavesTheEntryOnTheRecord() async throws {
    let setup = try makeSetup()
    try await setup.memory.share(entry(setup), from: setup.path)
    let copy = try XCTUnwrap(setup.memory.shared?.first)
    setup.service.deleteError = .unreachable
    do {
      try await setup.memory.stopSharing(copy)
      XCTFail("Expected the delete to fail")
    } catch {
      XCTAssertEqual(error as? MemoryError, .unreachable)
    }
    setup.memory.loadRecord()
    XCTAssertEqual(setup.memory.shared, [copy])
  }

  func testAFailedShareStaysOnTheRecordUnlessNothingIsThere() async throws {
    struct Case {
      let reason: MemoryError
      let remains: ShareFailure.Remains
      let delete: MemoryError?
      let thrown: MemoryError
      let listed: Int
    }
    for test in [
      Case(
        reason: .unreachable, remains: .nothing, delete: .unreachable, thrown: .unreachable,
        listed: 0),
      Case(
        reason: .keyRefused, remains: .emptySession, delete: nil, thrown: .keyRefused, listed: 0),
      Case(
        reason: .keyRefused, remains: .emptySession, delete: .keyRefused, thrown: .emptyCopyLeft,
        listed: 1),
      Case(
        reason: .noReply, remains: .perhapsTheEntry, delete: nil, thrown: .noReply, listed: 0),
      Case(
        reason: .noReply, remains: .perhapsTheEntry, delete: .unreachable, thrown: .mayHaveArrived,
        listed: 1),
    ] {
      let setup = try makeSetup()
      setup.service.shareFailure = ShareFailure(reason: test.reason, remains: test.remains)
      setup.service.deleteError = test.delete
      try await assertShareThrows(test.thrown, setup)
      XCTAssertEqual(setup.memory.shared?.count, test.listed, "\(test)")
    }
  }

  // A 404 from another workspace would look like the copy was already gone.
  func testACopyInAnotherWorkspaceIsNeverCalledDeleted() async throws {
    let setup = try makeSetup()
    try await setup.memory.share(entry(setup), from: setup.path)
    let copy = try XCTUnwrap(setup.memory.shared?.first)
    try setup.memory.connect(MemoryFixture.connection(workspace: "orchard"))
    XCTAssertNil(setup.memory.current(copy.noteId))
    let calls = setup.service.calls
    do {
      try await setup.memory.stopSharing(copy)
      XCTFail("Expected the delete to be refused")
    } catch {
      XCTAssertEqual(
        error as? MemoryError, .sharedElsewhere(address: "memory.example", workspace: "garden"))
    }
    XCTAssertEqual(setup.service.calls, calls)
    XCTAssertEqual(setup.memory.shared, [copy])
  }

  // The record is a vault file, so an import or another app can change it. A name like
  // ".." would turn deleting a copy into deleting the whole workspace.
  func testACopyAtelieraDidNotNameIsNotOnTheRecord() async throws {
    let setup = try makeSetup()
    try await setup.memory.share(entry(setup), from: setup.path)
    let copy = try XCTUnwrap(setup.memory.shared?.first)
    let raw = try XCTUnwrap(setup.store.readRawFile(path: ShareRecord.path))
    for name in ["..", ".", "", "someone-elses-session", "ateliera-", "\(copy.session)/../.."] {
      let text = raw.text.replacingOccurrences(of: copy.session, with: name)
      XCTAssertEqual(ShareRecord.parse(text), [], name)
    }
    XCTAssertEqual(ShareRecord.parse(raw.text), [copy])
  }

  func testForgettingACopyTakesItOffTheRecordAndSendsNothing() async throws {
    let setup = try makeSetup()
    try await setup.memory.share(entry(setup), from: setup.path)
    let copy = try XCTUnwrap(setup.memory.shared?.first)
    try setup.memory.connect(MemoryFixture.connection(workspace: "orchard"))
    let calls = setup.service.calls
    try setup.memory.forget(copy)
    XCTAssertEqual(setup.memory.shared, [])
    XCTAssertEqual(setup.service.calls, calls)
  }

  // The keychain can't be read while the device is locked, which isn't being disconnected.
  func testAConnectionThatCouldNotBeReadIsTriedAgain() throws {
    let setup = try makeSetup()
    setup.vault.fails = true
    let memory = MemoryStore(
      store: setup.store, service: setup.service, vault: setup.vault, defaults: setup.defaults)
    XCTAssertNil(memory.connection)
    setup.vault.fails = false
    memory.loadRecord()
    XCTAssertEqual(memory.connection, try MemoryFixture.connection())
  }

  func testDisconnectingForgetsTheKeyAndKeepsTheRecord() async throws {
    let setup = try makeSetup()
    try await setup.memory.share(entry(setup), from: setup.path)
    try setup.memory.disconnect()
    XCTAssertNil(setup.vault.connection)
    XCTAssertNil(setup.memory.connection)
    setup.memory.loadRecord()
    XCTAssertEqual(setup.memory.shared?.count, 1)
  }

  func testAFailedDisconnectSaysSoAndStaysConnected() throws {
    let setup = try makeSetup()
    setup.vault.fails = true
    XCTAssertThrowsError(try setup.memory.disconnect()) {
      XCTAssertEqual($0 as? MemoryError, .connectionNotRemoved)
    }
    XCTAssertEqual(setup.memory.connection, try MemoryFixture.connection())
    XCTAssertTrue(setup.defaults.bool(forKey: MemoryStore.connectedKey))
  }

  func testTheKeyIsNeverInUserDefaultsOrTheVault() async throws {
    let setup = try makeSetup()
    try await setup.memory.share(entry(setup), from: setup.path)
    XCTAssertFalse("\(setup.defaults.dictionaryRepresentation())".contains(MemoryFixture.key))
    let files = FileManager.default.enumerator(at: setup.dir, includingPropertiesForKeys: nil)
    while let file = files?.nextObject() as? URL {
      guard let data = try? Data(contentsOf: file) else { continue }
      XCTAssertNil(data.range(of: Data(MemoryFixture.key.utf8)), file.lastPathComponent)
    }
  }

  // The keychain outlives the app, so a new install starts unconnected.
  func testAConnectionLeftByADeletedInstallIsForgotten() throws {
    let setup = try makeSetup()
    let again = MemoryStore(
      store: setup.store, service: setup.service, vault: setup.vault, defaults: setup.defaults)
    XCTAssertEqual(again.connection, try MemoryFixture.connection())

    setup.defaults.removeObject(forKey: MemoryStore.connectedKey)
    let fresh = MemoryStore(
      store: setup.store, service: setup.service, vault: setup.vault, defaults: setup.defaults)
    XCTAssertNil(fresh.connection)
    XCTAssertNil(setup.vault.connection)
  }

  func testTheKeychainItemStaysOnThisDevice() {
    XCTAssertEqual(KeychainConnectionVault.item[kSecAttrSynchronizable] as? Bool, false)
    XCTAssertEqual(
      KeychainConnectionVault.protection, kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
  }

  func testNoMessageCarriesTheKey() {
    let errors: [MemoryError] = [
      .keyRefused, .unreachable, .redirected, .rejected(status: 500), .connectionNotSaved,
      .connectionNotRemoved, .noReply, .tooManyNames, .emptyCopyLeft,
    ]
    for error in errors {
      XCTAssertFalse(error.message.contains(MemoryFixture.key))
      XCTAssertFalse(error.message.isEmpty)
    }
  }
}
