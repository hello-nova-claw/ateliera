import Foundation
import notify

// An invented memory for UI tests, chosen by ATELIERA_UITEST_MEMORY, so no test needs a
// server, a key or the keychain. "connected" starts with it already connected. With
// ATELIERA_UITEST_RELEASE, it lists its names only once the test has released that name.
final class FakeMemory: MemoryService, ConnectionVault {
  private var connection: MemoryConnection?
  private var release: String?

  static func forUITests(
    _ environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> FakeMemory? {
    guard environment["ATELIERA_UITEST"] == "1", let mode = environment["ATELIERA_UITEST_MEMORY"]
    else { return nil }
    let fake = FakeMemory()
    fake.release = environment["ATELIERA_UITEST_RELEASE"]
    if mode == "connected",
      let account = MemoryAccount(
        server: "https://memory.example", workspace: "garden", key: "invented")
    {
      fake.connection = MemoryConnection(
        account: account, person: "Robin", agents: ["Finch", "Wren"])
    }
    return fake
  }

  func names(in account: MemoryAccount) async throws -> [String] {
    if let release { await Self.released(release) }
    return ["Finch", "Robin", "Wren"]
  }

  /// Returns once the name's state is 1. The state stays set, so it doesn't matter whether
  /// the test releases it before or after this starts to wait.
  @MainActor private static func released(_ name: String) async {
    await withCheckedContinuation { (waiting: CheckedContinuation<Void, Never>) in
      var held: CheckedContinuation<Void, Never>? = waiting
      func check(_ token: Int32) {
        var state: UInt64 = 0
        notify_get_state(token, &state)
        guard state == 1, let waiting = held else { return }
        held = nil
        notify_cancel(token)
        waiting.resume()
      }
      var token: Int32 = 0
      notify_register_dispatch(name, &token, .main) { check($0) }
      check(token)
    }
  }

  func share(
    _ entry: MemoryEntry, as session: String, with connection: MemoryConnection,
    lastCheck: @MainActor @Sendable () -> MemoryError?
  ) async throws {}
  func delete(_ session: String, from account: MemoryAccount) async throws {}

  func read() throws -> MemoryConnection? { connection }
  func save(_ connection: MemoryConnection) throws { self.connection = connection }
  func delete() throws { connection = nil }
}

extension MemoryStore {
  /// The app's own store, or the invented one when a UI test asks for it.
  static func make(for store: VaultStore) -> MemoryStore {
    guard let fake = FakeMemory.forUITests() else {
      return MemoryStore(store: store, service: HonchoMemory(), vault: KeychainConnectionVault())
    }
    // Its own defaults, so a test can't change or inherit the app's.
    let name = "uitest-memory"
    let defaults = UserDefaults(suiteName: name) ?? .standard
    defaults.removePersistentDomain(forName: name)
    defaults.set((try? fake.read()) != nil, forKey: connectedKey)
    return MemoryStore(store: store, service: fake, vault: fake, defaults: defaults)
  }
}
