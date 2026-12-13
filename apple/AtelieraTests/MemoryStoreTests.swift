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
    let clock: Clock
  }
  private final class Clock { var now = ContinuousClock.now }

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
    let clock = Clock()
    let memory = MemoryStore(
      store: store, service: service, vault: vault, defaults: defaults, now: { clock.now })
    if connected { try memory.connect(MemoryFixture.connection()) }
    return Setup(
      dir: dir, store: store, service: service, vault: vault, memory: memory, path: path,
      defaults: defaults, clock: clock)
  }

  private func note(_ setup: Setup) throws -> StudioNote {
    try XCTUnwrap(setup.store.beginEdit(path: setup.path)).note
  }

  private func entry(_ setup: Setup) throws -> MemoryEntry {
    try XCTUnwrap(MemoryFixture.entry(note(setup)))
  }

  /// Previews the note as it is saved, and sends that.
  private func share(_ setup: Setup) async throws {
    try await setup.memory.share(entry(setup), of: note(setup), from: setup.path)
  }

  private func assertShareThrows(
    _ expected: MemoryError, _ setup: Setup, showing note: StudioNote? = nil, line: UInt = #line
  ) async throws {
    let note = try note ?? self.note(setup)
    let entry = try XCTUnwrap(MemoryFixture.entry(note))
    do {
      try await setup.memory.share(entry, of: note, from: setup.path)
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
    try await share(setup)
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
    try await share(setup)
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
    XCTAssertTrue(setup.store.saveEdit(editable, updatedNote: note))
    try await assertShareThrows(.keptFromAi, setup, showing: editable.note)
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

  // The room is only on the draft, so the saved note alone looks open.
  func testARoomAddedToTheDraftAndClosedSinceIsNotSent() async throws {
    let setup = try makeSetup()
    var draft = try note(setup)
    draft.rooms.append("wisdom-library")
    setup.service.beforeSending = {
      XCTAssertTrue(
        AiAccessStore(store: setup.store).setRoom("wisdom-library", keptFromAi: true))
    }
    try await assertShareThrows(.keptFromAi, setup, showing: draft)
    XCTAssertTrue(setup.service.copies.isEmpty)
    let calls = setup.service.calls
    try await assertShareThrows(.keptFromAi, setup, showing: draft)
    XCTAssertEqual(setup.service.calls, calls, "Refused before the memory was reached")
  }

  // Another app moved the entry and put a different, open one in its place.
  func testAnotherNoteInItsPlaceDoesNotLetItBeSent() async throws {
    let setup = try makeSetup()
    let shown = try note(setup)
    func replaceIt() {
      let file = setup.dir.appendingPathComponent(setup.path)
      let text = try? String(contentsOf: file, encoding: .utf8)
      try? text?.replacingOccurrences(of: shown.id, with: "another-note")
        .write(to: file, atomically: true, encoding: .utf8)
    }
    setup.service.beforeSending = replaceIt
    try await assertShareThrows(.entryMoved, setup, showing: shown)
    XCTAssertNotEqual(try note(setup).id, shown.id)
    XCTAssertTrue(setup.service.copies.isEmpty)
    let calls = setup.service.calls
    try await assertShareThrows(.entryMoved, setup, showing: shown)
    XCTAssertEqual(setup.service.calls, calls, "Refused before the memory was reached")
  }

  // Another device found no copy to delete yet, so it only took the entry off the list.
  func testAShareStoppedElsewhereMeanwhileIsNotLeftInTheMemory() async throws {
    for arrived in [false, true] {
      let setup = try makeSetup()
      let stop: @MainActor () -> Void = {
        XCTAssertNotNil(
          setup.store.writeRawFile(
            path: ShareRecord.path, text: ShareRecord.serialize([]) ?? "",
            expectedHash: setup.store.readRawFile(path: ShareRecord.path)?.hash, createNew: false))
      }
      if arrived { setup.service.afterSending = stop } else { setup.service.beforeSending = stop }
      try await assertShareThrows(.stoppedElsewhere, setup)
      XCTAssertTrue(setup.service.copies.isEmpty)
      XCTAssertEqual(setup.memory.shared, [])

      // If it can't be deleted, it goes back on the list, so it still can be later.
      setup.service.deleteError = .unreachable
      try await assertShareThrows(arrived ? .mayHaveArrived : .emptyCopyLeft, setup)
      XCTAssertEqual(setup.memory.shared?.count, 1)
    }
  }

  // The other device has the record before the copy is in the memory, and what it does to
  // the record never reaches this one. The two devices' clocks are years apart.
  func testACopyStillArrivingStaysListedOnTheDeviceThatStopsIt() async throws {
    let sender = try makeSetup()
    let other = try makeSetup()
    let memory = MemoryStore(
      store: other.store, service: sender.service, vault: other.vault, defaults: other.defaults,
      now: { other.clock.now })
    func stop(expecting expected: MemoryError?) async throws {
      let copy = try XCTUnwrap(memory.shared?.first)
      do {
        try await memory.stopSharing(copy)
        XCTAssertNil(expected)
      } catch {
        XCTAssertEqual(error as? MemoryError, expected)
      }
    }
    sender.service.beforeSending = {
      let text = sender.store.readRawFile(path: ShareRecord.path)?.text ?? ""
      let listed = ShareRecord.parse(text)?.first?.sharedAt ?? ""
      let synced = text.replacingOccurrences(of: listed, with: "2001-01-01T00:00:00.000Z")
      XCTAssertNotEqual(synced, text)
      XCTAssertNotNil(
        other.store.writeRawFile(
          path: ShareRecord.path, text: synced, expectedHash: nil, createNew: true))
      memory.loadRecord()
      do { try await stop(expecting: .mayStillArrive) } catch { XCTFail("\(error)") }
    }
    try await share(sender)
    XCTAssertEqual(sender.service.copies.count, 1)
    XCTAssertEqual(memory.shared?.count, 1, "Still listed, so it can be deleted")

    other.clock.now += .seconds(4 * 60)
    try await stop(expecting: .mayStillArrive)
    other.clock.now += .seconds(60)
    try await stop(expecting: nil)
    XCTAssertTrue(sender.service.copies.isEmpty)
    XCTAssertEqual(memory.shared, [])
  }

  // Once it has arrived there is nothing to wait for, on any device.
  func testACopyThatHasArrivedIsStoppedStraightAway() async throws {
    let setup = try makeSetup()
    var whileSending: Bool?
    setup.service.beforeSending = {
      let text = setup.store.readRawFile(path: ShareRecord.path)?.text
      whileSending = text.flatMap(ShareRecord.parse)?.first?.sending
    }
    try await share(setup)
    XCTAssertEqual(whileSending, true)
    let copy = try XCTUnwrap(setup.memory.shared?.first)
    XCTAssertNil(copy.sending)

    let again = MemoryStore(
      store: setup.store, service: setup.service, vault: setup.vault, defaults: setup.defaults)
    try await again.stopSharing(copy)
    XCTAssertTrue(setup.service.copies.isEmpty)
    XCTAssertEqual(again.shared, [])
  }

  // Another device trusts that nothing arrives this late.
  func testAnEntryIsNotSentLongAfterItWasListed() async throws {
    let setup = try makeSetup()
    setup.service.beforeSending = { setup.clock.now += .seconds(3 * 60) }
    try await assertShareThrows(.noReply, setup)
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
    try await share(setup)
    let first = try XCTUnwrap(setup.memory.shared?.first?.session)
    try await share(setup)
    XCTAssertEqual(setup.service.copies.count, 1)
    XCTAssertNil(setup.service.copies[first])
    XCTAssertEqual(setup.memory.shared?.map(\.session), Array(setup.service.copies.keys))
  }

  func testStoppingDeletesTheCopyThenTheRecord() async throws {
    let setup = try makeSetup()
    try await share(setup)
    let copy = try XCTUnwrap(setup.memory.shared?.first)
    try await setup.memory.stopSharing(copy)
    XCTAssertTrue(setup.service.copies.isEmpty)
    XCTAssertEqual(setup.memory.shared, [])
  }

  func testAFailedDeleteLeavesTheEntryOnTheRecord() async throws {
    let setup = try makeSetup()
    try await share(setup)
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
    try await share(setup)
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
    try await share(setup)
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
    try await share(setup)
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
    try await share(setup)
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
    try await share(setup)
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
      .connectionNotRemoved, .noReply, .tooManyNames, .emptyCopyLeft, .entryMoved,
      .stoppedElsewhere, .mayStillArrive,
    ]
    for error in errors {
      XCTAssertFalse(error.message.contains(MemoryFixture.key))
      XCTAssertFalse(error.message.isEmpty)
    }
  }
}
