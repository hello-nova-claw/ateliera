import XCTest

@testable import Ateliera

// The requests Ateliera sends to Honcho (#279), checked against a stub.
final class HonchoMemoryTests: XCTestCase {
  private func entry(_ note: StudioNote = MemoryFixture.note()) throws -> MemoryEntry {
    try XCTUnwrap(MemoryFixture.entry(note))
  }

  private func json(_ seen: StubServer.Seen) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: seen.body) as? [String: Any])
  }

  private func assertThrows<Failure: Error & Equatable>(
    _ expected: Failure, _ replies: [StubServer.Reply],
    _ work: (HonchoMemory) async throws -> Void, line: UInt = #line
  ) async {
    do {
      try await work(HonchoMemory(configuration: StubServer.start(replies)))
      XCTFail("Expected \(expected)", line: line)
    } catch {
      XCTAssertEqual(error as? Failure, expected, line: line)
    }
  }

  func testSharingMakesASessionTheAgentsWatchThenAddsTheEntry() async throws {
    let memory = HonchoMemory(
      configuration: StubServer.start([.init(), .init(status: 201, body: "[]")]))
    let entry = try entry()
    try await memory.share(
      entry, as: "ateliera-x", with: MemoryFixture.connection(), ifStillAllowed: { true })

    XCTAssertEqual(StubServer.seen.map(\.method), ["POST", "POST"])
    XCTAssertEqual(
      StubServer.seen.map(\.url.absoluteString),
      [
        "https://memory.example/v3/workspaces/garden/sessions",
        "https://memory.example/v3/workspaces/garden/sessions/ateliera-x/messages",
      ])
    for seen in StubServer.seen {
      XCTAssertEqual(seen.headers["Authorization"], "Bearer \(MemoryFixture.key)")
      XCTAssertEqual(seen.headers["User-Agent"], "Ateliera")
    }
    let session = try json(StubServer.seen[0])
    XCTAssertEqual(Set(session.keys), ["id", "peers"])
    XCTAssertEqual(session["id"] as? String, "ateliera-x")
    let peers = try XCTUnwrap(session["peers"] as? [String: [String: Any]])
    XCTAssertEqual(Set(peers.keys), ["Robin", "Wren", "Finch"])
    XCTAssertEqual(peers["Robin"]?["observe_me"] as? Bool, true)
    XCTAssertEqual(peers["Robin"]?["observe_others"] as? Bool, false)
    XCTAssertEqual(peers["Wren"]?["observe_me"] as? Bool, false)
    XCTAssertEqual(peers["Wren"]?["observe_others"] as? Bool, true)
    XCTAssertEqual(peers["Wren"]?["joined_at"] as? String, "2026-01-09T21:00:00.000+00:00")

    let body = try json(StubServer.seen[1])
    XCTAssertEqual(Set(body.keys), ["messages"])
    let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
    XCTAssertEqual(messages.map { $0["content"] as? String }, entry.parts)
    XCTAssertEqual(Set(messages[0].keys), ["content", "peer_id", "created_at"])
    XCTAssertEqual(messages[0]["peer_id"] as? String, "Robin")
    XCTAssertEqual(messages[0]["created_at"] as? String, "2026-01-09T21:00:00.000+00:00")
  }

  func testNothingElseAboutTheNoteIsSent() async throws {
    var note = MemoryFixture.note()
    note.id = "CANARY-id"
    note.tags = ["CANARY-tag"]
    note.seasons = ["CANARY-season"]
    note.lifeAreas = ["CANARY-area"]
    note.rooms = ["CANARY-room"]
    note.attachments = ["CANARY-attachment.jpg"]
    note.display.cover = "CANARY-cover.jpg"
    note.source = NoteSource(title: "CANARY-source", creator: nil, url: nil)
    note.extraFrontmatter = [("birth", .scalar("CANARY-birth")), ("home", .scalar("CANARY-home"))]
    let memory = HonchoMemory(configuration: StubServer.start([.init(), .init()]))
    try await memory.share(
      entry(note), as: "ateliera-x", with: MemoryFixture.connection(), ifStillAllowed: { true })
    XCTAssertEqual(StubServer.seen.count, 2)
    for seen in StubServer.seen {
      let sent = "\(seen.url) \(seen.headers) \(String(bytes: seen.body, encoding: .utf8) ?? "")"
      XCTAssertFalse(sent.contains("CANARY"), sent)
    }
  }

  func testNamesComeFromEveryPage() async throws {
    let full = (0..<100).map { "{\"id\":\"agent\($0)\"}" }.joined(separator: ",")
    let memory = HonchoMemory(
      configuration: StubServer.start([
        .init(body: "{\"items\":[\(full)]}"), .init(body: "{\"items\":[{\"id\":\"Robin\"}]}"),
      ]))
    let names = try await memory.names(in: MemoryFixture.account())
    XCTAssertEqual(names.count, 101)
    XCTAssertTrue(names.contains("Robin"))
    XCTAssertEqual(
      StubServer.seen.map(\.url.absoluteString),
      [1, 2].map {
        "https://memory.example/v3/workspaces/garden/peers/list?page=\($0)&size=100"
      })
  }

  private func fullPage(_ page: Int) -> StubServer.Reply {
    let items = (0..<100).map { "{\"id\":\"agent\(page)-\($0)\"}" }.joined(separator: ",")
    return .init(body: "{\"items\":[\(items)]}")
  }

  func testAWorkspaceWithOverAThousandNamesListsThemAll() async throws {
    let replies = (1...10).map(fullPage) + [.init(body: "{\"items\":[{\"id\":\"Robin\"}]}")]
    let memory = HonchoMemory(configuration: StubServer.start(replies))
    let names = try await memory.names(in: MemoryFixture.account())
    XCTAssertEqual(names.count, 1_001)
    XCTAssertTrue(names.contains("Robin"))
  }

  // A server that never runs out of pages must not keep the app asking for ever.
  func testAListThatNeverEndsIsAFailureNotAShortList() async throws {
    let account = try MemoryFixture.account()
    await assertThrows(MemoryError.tooManyNames, (1...60).map(fullPage)) {
      _ = try await $0.names(in: account)
    }
    XCTAssertEqual(StubServer.seen.count, 50)
  }

  func testDeletingRemovesTheSessionAndAcceptsOneAlreadyGone() async throws {
    let memory = HonchoMemory(
      configuration: StubServer.start([.init(status: 202), .init(status: 404)]))
    try await memory.delete("ateliera-x", from: MemoryFixture.account())
    try await memory.delete("ateliera-x", from: MemoryFixture.account())
    XCTAssertEqual(StubServer.seen.map(\.method), ["DELETE", "DELETE"])
    XCTAssertEqual(
      StubServer.seen[0].url.absoluteString,
      "https://memory.example/v3/workspaces/garden/sessions/ateliera-x")
  }

  func testANameThatCouldChangeTheAddressIsNeverSent() async throws {
    let account = try MemoryFixture.account()
    for name in ["..", ".", "", "a/b", "a%2Fb", "a?b", "a\n"] {
      await assertThrows(MemoryError.unreachable, [.init(status: 202)]) {
        try await $0.delete(name, from: account)
      }
      XCTAssertTrue(StubServer.seen.isEmpty, name)
    }
  }

  func testTheAddressShownSaysExactlyWhere() throws {
    let cases = [
      ("https://api.honcho.dev", "api.honcho.dev"), ("https://api.honcho.dev/", "api.honcho.dev"),
      ("https://memory.example:8443/team-a", "memory.example:8443/team-a"),
    ]
    for (server, shown) in cases {
      XCTAssertEqual(try MemoryFixture.account(server: server).address, shown)
    }
  }

  func testARedirectIsRefusedAndNeverFollowed() async throws {
    let account = try MemoryFixture.account()
    await assertThrows(
      MemoryError.redirected, [.init(status: 307, redirect: "https://elsewhere.example/"), .init()]
    ) { _ = try await $0.names(in: account) }
    XCTAssertEqual(StubServer.seen.map(\.url.host), ["memory.example"])
  }

  func testFailuresAreNamed() async throws {
    let account = try MemoryFixture.account()
    let cases: [(StubServer.Reply, MemoryError)] = [
      (.init(status: 401), .keyRefused), (.init(status: 403), .keyRefused),
      (.init(status: 404), .workspaceNotFound), (.init(status: 422), .rejected(status: 422)),
      (.init(body: "<html>"), .unexpectedReply), (.init(failure: .networkConnectionLost), .noReply),
      (.init(failure: .notConnectedToInternet), .unreachable),
    ]
    for (reply, expected) in cases {
      await assertThrows(expected, [reply]) { _ = try await $0.names(in: account) }
    }
  }

  func testAFailureSaysWhatItMayHaveLeftBehind() async throws {
    let entry = try entry()
    let connection = try MemoryFixture.connection()
    let lost = StubServer.Reply(failure: .networkConnectionLost)
    let cases: [([StubServer.Reply], ShareFailure)] = [
      ([.init(failure: .notConnectedToInternet)], .init(reason: .unreachable, remains: .nothing)),
      ([.init(status: 401)], .init(reason: .keyRefused, remains: .nothing)),
      ([lost], .init(reason: .noReply, remains: .emptySession)),
      ([.init(status: 503)], .init(reason: .rejected(status: 503), remains: .emptySession)),
      (
        [.init(), .init(failure: .notConnectedToInternet)],
        .init(reason: .unreachable, remains: .emptySession)
      ),
      ([.init(), .init(status: 401)], .init(reason: .keyRefused, remains: .emptySession)),
      (
        [.init(), .init(status: 422)], .init(reason: .rejected(status: 422), remains: .emptySession)
      ),
      ([.init(), lost], .init(reason: .noReply, remains: .perhapsTheEntry)),
      (
        [.init(), .init(status: 502)],
        .init(reason: .rejected(status: 502), remains: .perhapsTheEntry)
      ),
    ]
    for (replies, expected) in cases {
      await assertThrows(expected, replies) {
        try await $0.share(
          entry, as: "ateliera-x", with: connection, ifStillAllowed: { true })
      }
    }
  }

  func testTheEntryIsNotSentOnceItIsNoLongerAllowed() async throws {
    let entry = try entry()
    let connection = try MemoryFixture.connection()
    await assertThrows(
      ShareFailure(reason: .keptFromAi, remains: .emptySession), [.init(), .init()]
    ) {
      try await $0.share(entry, as: "ateliera-x", with: connection, ifStillAllowed: { false })
    }
    XCTAssertEqual(StubServer.seen.map(\.url.lastPathComponent), ["sessions"])
  }

  func testOnlyAPlainHttpsAddressIsAccepted() {
    for server in [
      "http://memory.example", "memory.example", "https://", "ftp://memory.example",
      "https://me:secret@memory.example", "https://memory.example/?key=1",
      "https://memory.example/#top", "",
    ] {
      XCTAssertNil(MemoryAccount(server: server, workspace: "garden", key: "k"), server)
    }
    for workspace in ["", "two words", "../other", "a/b"] {
      XCTAssertNil(
        MemoryAccount(server: "https://memory.example", workspace: workspace, key: "k"), workspace)
    }
    for key in ["", "  ", "a b", "a\r\nX: y"] {
      XCTAssertNil(MemoryAccount(server: "https://memory.example", workspace: "garden", key: key))
    }
    XCTAssertEqual(
      MemoryAccount(server: " https://memory.example/honcho ", workspace: "garden", key: " k ")?
        .server.absoluteString, "https://memory.example/honcho")
  }

  func testTheKeyStaysOutOfAnythingPrinted() throws {
    let connection = try MemoryFixture.connection()
    var dumped = ""
    dump(connection, to: &dumped)
    for printed in ["\(connection)", String(reflecting: connection), dumped] {
      XCTAssertFalse(printed.contains(MemoryFixture.key), printed)
    }
  }
}
