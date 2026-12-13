import Foundation
import Observation

// Shares entries with the memory the person connected, one at a time, and keeps the
// record of what went where.
@MainActor @Observable final class MemoryStore {
  private(set) var connection: MemoryConnection?
  /// Newest first. Nil when the record can't be read, which stops any sharing.
  private(set) var shared: [SharedEntry]? = []

  @ObservationIgnored private let store: VaultStore
  @ObservationIgnored private let service: MemoryService
  @ObservationIgnored private let vault: ConnectionVault
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let now: () -> ContinuousClock.Instant
  @ObservationIgnored private var revision: String?
  /// When this store first tried to stop a copy that was still being sent.
  @ObservationIgnored private var firstStopped: [String: ContinuousClock.Instant] = [:]

  /// How long after listing a copy its text may still be sent. One request takes at most a
  /// minute, so nothing arrives later than `settled`.
  private static let sendLimit: Duration = .seconds(2 * 60)
  /// How long after first stopping a copy that was being sent it is sure to have stopped
  /// arriving. It was listed before that, so each device can go by its own timer: two
  /// devices' clocks may not agree.
  private static let settled: Duration = .seconds(5 * 60)

  /// Says only that this install made a connection. The keychain outlives the app, so a
  /// connection without this mark was left by an install since deleted.
  static let connectedKey = "memory.connected"

  init(
    store: VaultStore, service: MemoryService, vault: ConnectionVault,
    defaults: UserDefaults = .standard,
    now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }
  ) {
    self.store = store
    self.service = service
    self.vault = vault
    self.defaults = defaults
    self.now = now
    if defaults.bool(forKey: Self.connectedKey) {
      connection = try? vault.read()
    } else {
      try? vault.delete()
    }
  }

  // MARK: - Connecting

  func names(in account: MemoryAccount) async throws -> [String] {
    try await service.names(in: account)
  }

  func connect(_ connection: MemoryConnection) throws {
    do { try vault.save(connection) } catch { throw MemoryError.connectionNotSaved }
    defaults.set(true, forKey: Self.connectedKey)
    self.connection = connection
  }

  /// Forgets the key and the settings. What was already shared stays there, and stays on
  /// the record, so it can still be removed after connecting again.
  func disconnect() throws {
    do { try vault.delete() } catch { throw MemoryError.connectionNotRemoved }
    defaults.removeObject(forKey: Self.connectedKey)
    connection = nil
  }

  // MARK: - Sharing

  /// Reads the record, and the connection if the keychain couldn't be read at launch.
  func loadRecord() {
    if connection == nil, defaults.bool(forKey: Self.connectedKey) {
      connection = try? vault.read()
    }
    revision = nil
    guard let raw = store.readRawFile(path: ShareRecord.path) else {
      // A file that exists but won't read isn't an empty list.
      shared = store.fileExists(path: ShareRecord.path) == false ? [] : nil
      return
    }
    revision = raw.hash
    shared = ShareRecord.parse(raw.text)
  }

  /// The copy of this note in the memory connected now.
  func current(_ noteId: String) -> SharedEntry? {
    shared?.first { $0.noteId == noteId && $0.isIn(connection?.account) }
  }

  /// Sends an entry the person has just confirmed, in place of any copy already there.
  /// `note` is what they were shown, which may hold changes that aren't saved.
  func share(_ entry: MemoryEntry, of note: StudioNote, from path: String) async throws {
    guard let connection else { throw MemoryError.notConnected }
    if let reason = reasonNotToSend(note, from: path) { throw reason }

    loadRecord()
    guard shared != nil else { throw MemoryError.recordUnreadable }
    while let old = current(note.id) { try await stopSharing(old) }

    // On the record before it is sent, so nothing can be out there unlisted.
    let listed = now()
    let copy = SharedEntry(
      noteId: note.id, session: SharedEntry.newSession(),
      server: connection.account.server, workspace: connection.account.workspace,
      sharedAt: NoteFactory.utcTimestamp(), sending: true)
    try updateRecord { [copy] + $0 }

    do {
      try await service.share(entry, as: copy.session, with: connection) {
        self.reasonNotToSend(note, from: path) ?? self.reasonItIsNotListed(copy)
          ?? (self.now() - listed < Self.sendLimit ? nil : .noReply)
      }
      // Stopped while the entry was on its way, after the check before it was sent.
      if reasonItIsNotListed(copy) == .stoppedElsewhere {
        throw ShareFailure(reason: .stoppedElsewhere, remains: .perhapsTheEntry)
      }
      // It has arrived either way. Left as sending, it only takes longer to stop.
      try? listAsSent(copy)
    } catch {
      let failure =
        error as? ShareFailure
        ?? ShareFailure(reason: .unexpectedReply, remains: .perhapsTheEntry)
      try await takeBack(copy, after: failure)
      throw failure.reason
    }
  }

  /// Removes whatever a failed share left in the memory. If that fails too, the copy stays
  /// on the record, or goes back on it, so the person can still delete it later.
  private func takeBack(_ copy: SharedEntry, after failure: ShareFailure) async throws {
    if failure.remains == .nothing { return try forget(copy) }
    do {
      try await delete(copy)
    } catch {
      try? listAsSent(copy)
      throw failure.remains == .perhapsTheEntry
        ? MemoryError.mayHaveArrived : MemoryError.emptyCopyLeft
    }
  }

  /// Why this note may not be sent now, or nil. Both what the person was shown and what is
  /// saved have to be open: either may be in a room the other isn't.
  private func reasonNotToSend(_ shown: StudioNote, from path: String) -> MemoryError? {
    guard let saved = store.beginEdit(path: path)?.note, saved.id == shown.id else {
      return .entryMoved
    }
    let access = AiAccessStore(store: store).config
    return access.mayRead(saved) && access.mayRead(shown) ? nil : .keptFromAi
  }

  /// Another device can stop a share before there is anything in the memory to delete, which
  /// only takes it off the record.
  private func reasonItIsNotListed(_ copy: SharedEntry) -> MemoryError? {
    loadRecord()
    guard let shared else { return .recordUnreadable }
    return shared.contains { $0.session == copy.session } ? nil : .stoppedElsewhere
  }

  /// Puts a copy on the record, or back on it, as one this store has finished sending.
  private func listAsSent(_ copy: SharedEntry) throws {
    var sent = copy
    sent.sending = nil
    try updateRecord { [sent] + $0.filter { $0.session != copy.session } }
  }

  /// Deletes a shared copy from the memory, then from the record. If the memory doesn't
  /// confirm it, the record still says the entry is shared. It also does while another device
  /// may still be sending it, because that device may not have heard that it was stopped.
  func stopSharing(_ copy: SharedEntry) async throws {
    let settled = hasSettled(copy)  // asked first: what arrives after the delete isn't deleted
    try await delete(copy, keepListed: !settled)
    if !settled { throw MemoryError.mayStillArrive }
  }

  private func hasSettled(_ copy: SharedEntry) -> Bool {
    loadRecord()
    let listed = shared?.first { $0.session == copy.session } ?? copy
    guard listed.sending == true else { return true }
    let first = firstStopped[copy.session] ?? now()
    firstStopped[copy.session] = first
    return now() - first >= Self.settled
  }

  private func delete(_ copy: SharedEntry, keepListed: Bool = false) async throws {
    guard let account = connection?.account, copy.isIn(account) else {
      throw MemoryError.sharedElsewhere(address: copy.address, workspace: copy.workspace)
    }
    try await service.delete(copy.session, from: account)
    if keepListed { return }
    try updateRecord { $0.filter { $0.session != copy.session } }
  }

  /// Takes a copy off the record without deleting it, for a memory the person can no
  /// longer reach.
  func forget(_ copy: SharedEntry) throws {
    try updateRecord { $0.filter { $0.session != copy.session } }
  }

  private func updateRecord(_ change: ([SharedEntry]) -> [SharedEntry]) throws {
    loadRecord()  // the file may have changed through iCloud or another app
    guard let shared else { throw MemoryError.recordUnreadable }
    guard let text = ShareRecord.serialize(change(shared)),
      store.writeRawFile(
        path: ShareRecord.path, text: text, expectedHash: revision, createNew: revision == nil)
        != nil
    else { throw MemoryError.recordNotSaved }
    loadRecord()
  }
}
