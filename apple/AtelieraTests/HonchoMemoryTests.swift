import XCTest

@testable import Ateliera

// The requests Ateliera sends to Honcho (#279), checked against a stub.
final class HonchoMemoryTests: XCTestCase {
  private func entry(_ note: StudioNote = MemoryFixture.note()) throws -> MemoryEntry {
    try XCTUnwrap(MemoryEntry(note: note, access: .open))
  }

  private func json(_ seen: StubServer.Seen) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: seen.body) as? [String: Any])
  }

  private func assertThrows(
    _ expected: MemoryError, _ replies: [StubServer.Reply],
    _ work: (HonchoMemory) async throws -> Void, line: UInt = #line
  ) async {
    do {
      try await work(HonchoMemory(configuration: StubServer.start(replies)))
      XCTFail("Expected \(expected)", line: line)
    } catch {
      XCTAssertEqual(error as? MemoryError, expected, line: line)
    }
  }

  func testSharingMakesASessionTheAgentsWatchThenAddsTheEntry() async throws {
    let memory = HonchoMemory(
      configuration: StubServer.start([.init(), .init(status: 201, body: "[]")]))
    let entry = try entry()
    try await memory.share(entry, as: "ateliera-x", with: MemoryFixture.connection())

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
    try await memory.share(entry(note), as: "ateliera-x", with: MemoryFixture.connection())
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
      await assertThrows(.unreachable, [.init(status: 202)]) {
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
      .redirected, [.init(status: 307, redirect: "https://elsewhere.example/"), .init()]
    ) { _ = try await $0.names(in: account) }
    XCTAssertEqual(StubServer.seen.map(\.url.host), ["memory.example"])
  }

  func testFailuresAreNamed() async throws {
    let account = try MemoryFixture.account()
    let cases: [(StubServer.Reply, MemoryError)] = [
      (.init(status: 401), .keyRefused), (.init(status: 403), .keyRefused),
      (.init(status: 404), .workspaceNotFound), (.init(status: 422), .rejected(status: 422)),
      (.init(body: "<html>"), .unexpectedReply), (.init(fails: true), .unreachable),
    ]
    for (reply, expected) in cases {
      await assertThrows(expected, [reply]) { _ = try await $0.names(in: account) }
    }
  }

  func testAFailureOnlyMayHaveArrivedOnceTheEntryWasSent() async throws {
    let entry = try entry()
    let connection = try MemoryFixture.connection()
    let cases: [([StubServer.Reply], MemoryError)] = [
      ([.init(fails: true)], .unreachable),
      ([.init(), .init(fails: true)], .mayHaveArrived),
      ([.init(), .init(status: 502)], .mayHaveArrived),
      ([.init(), .init(status: 422)], .rejected(status: 422)),
    ]
    for (replies, expected) in cases {
      await assertThrows(expected, replies) {
        try await $0.share(entry, as: "ateliera-x", with: connection)
      }
    }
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
