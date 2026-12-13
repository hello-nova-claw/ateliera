import XCTest
import notify

// Connecting a memory, sharing an entry after seeing what will be sent, and taking it back
// (#279). The memory is invented: ATELIERA_UITEST_MEMORY keeps the test off the network.
final class ShareWithMemoryUITests: XCTestCase {
  private let entry = "An invented afternoon."

  override func setUp() { continueAfterFailure = false }

  private func launch(memory: String? = nil, release: String? = nil) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchEnvironment["ATELIERA_UITEST"] = "1"
    app.launchEnvironment["ATELIERA_UITEST_MEMORY"] = memory
    app.launchEnvironment["ATELIERA_UITEST_RELEASE"] = release
    app.launch()
    return app
  }

  func testConnectingSharingAndTakingItBack() {
    let app = launch(memory: "1")
    capture(entry, in: app)
    openEntry(in: app)
    XCTAssertFalse(app.buttons["note-share-button"].exists, "Nothing is connected yet")
    AppScreens.dismissSheet(app)

    connect(in: app)
    openEntry(in: app)
    share(in: app)

    // It now says it's shared, and can be taken back.
    AppScreens.tap(app.buttons["note-share-button"])
    let stop = app.buttons["share-stop"]
    AppScreens.scrollTo(stop, in: app)
    attachScreenshot("share-already-shared")
    stop.tap()
    XCTAssertTrue(app.staticTexts["share-done"].waitForExistence(timeout: 5))
  }

  // The names that come back belong to what was typed when they were asked for.
  func testTheAccountCannotChangeWhileItsNamesAreLookedUp() {
    let release = "ateliera.uitest.\(UUID().uuidString)"
    var token: Int32 = 0
    notify_register_check(release, &token)
    defer { notify_cancel(token) }
    let app = launch(memory: "1", release: release)
    openMemorySettings(in: app)
    enterAccount(in: app)
    let workspace = app.textFields["memory-workspace"]
    XCTAssertFalse(app.buttons["memory-continue"].isEnabled, "Still looking")
    XCTAssertFalse(workspace.isEnabled)
    XCTAssertFalse(app.secureTextFields["memory-key"].isEnabled)
    notify_set_state(token, 1)
    notify_post(release)
    XCTAssertTrue(app.buttons["memory-person"].waitForExistence(timeout: 5))
  }

  func testAnEntryKeptFromAiHasNoShareButton() {
    let app = launch(memory: "connected")
    capture(entry, in: app)
    openEntry(in: app)
    XCTAssertTrue(app.buttons["note-share-button"].waitForExistence(timeout: 5))
    AppScreens.tap(app.buttons["note-details-button"])
    let kept = app.switches["metadata-keep-from-ai"]
    AppScreens.scrollTo(kept, in: app)
    flip(kept)
    AppScreens.back(app)
    XCTAssertTrue(app.buttons["note-links-button"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["note-share-button"].exists)
  }

  private func openMemorySettings(in app: XCUIApplication) {
    AppScreens.tab(app, .today)
    AppScreens.tap(app.buttons["settings-button"])
    let link = app.buttons["your-memory-button"]
    AppScreens.scrollTo(link, in: app)
    AppScreens.tap(link)
  }

  private func enterAccount(in app: XCUIApplication) {
    type("garden\n", into: app.textFields["memory-workspace"], in: app)
    type("invented\n", into: app.secureTextFields["memory-key"], in: app)
    let next = app.buttons["memory-continue"]
    AppScreens.scrollTo(next, in: app)
    next.tap()
  }

  private func connect(in app: XCUIApplication) {
    openMemorySettings(in: app)
    attachScreenshot("memory-connect")
    enterAccount(in: app)
    AppScreens.tap(app.buttons["memory-person"])
    AppScreens.tap(app.buttons["Robin"])
    let agent = app.switches["memory-agent-Wren"]
    XCTAssertTrue(agent.waitForExistence(timeout: 5))
    XCTAssertFalse(app.switches["memory-agent-Robin"].exists, "The person isn't an agent")
    flip(agent)
    attachScreenshot("memory-choose-names")
    app.buttons["memory-connect"].tap()
    XCTAssertTrue(app.buttons["memory-disconnect"].waitForExistence(timeout: 5))
    attachScreenshot("memory-connected")
    AppScreens.back(app)
    AppScreens.dismissSheet(app)
  }

  private func share(in app: XCUIApplication) {
    AppScreens.tap(app.buttons["note-share-button"])
    let preview = app.staticTexts["share-preview"]
    XCTAssertTrue(preview.waitForExistence(timeout: 5))
    XCTAssertEqual(preview.label, "An entry from my Ateliera journal.\n\n\(entry)")
    attachScreenshot("share-preview")
    let send = app.buttons["share-send"]
    AppScreens.scrollTo(send, in: app)
    send.tap()
    XCTAssertTrue(app.staticTexts["share-done"].waitForExistence(timeout: 5))
    attachScreenshot("share-done")
    app.buttons["share-close"].tap()
  }

  private func type(_ text: String, into field: XCUIElement, in app: XCUIApplication) {
    AppScreens.scrollTo(field, in: app)
    field.tap()
    _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
    field.typeText(text)
  }

  // A switch's element covers its whole row; only the control at its end responds to a tap.
  private func flip(_ element: XCUIElement) {
    XCTAssertTrue(element.waitForExistence(timeout: 5))
    let before = element.value as? String
    element.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    XCTAssertNotEqual(element.value as? String, before, "The switch didn't move")
  }

  private func capture(_ text: String, in app: XCUIApplication) {
    openInbox(in: app)
    AppScreens.tap(app.buttons["room-capture-button"])
    let body = app.textViews["note-body-editor"]
    AppScreens.tap(body)
    _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
    body.typeText(text)
    AppScreens.tap(app.buttons["note-save-button"])
    let dismiss = app.buttons["develop-offer-dismiss"]
    if dismiss.waitForExistence(timeout: 2) { dismiss.tap() }
  }

  private func openInbox(in app: XCUIApplication) {
    AppScreens.tab(app, .browse)
    let inbox = app.buttons["room-inbox"]
    guard inbox.waitForExistence(timeout: 3) else { return }
    AppScreens.scrollTo(inbox, in: app)
    inbox.tap()
  }

  private func openEntry(in app: XCUIApplication) {
    openInbox(in: app)
    let row = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS %@", entry)).firstMatch
    AppScreens.tap(row)
    XCTAssertTrue(app.buttons["note-links-button"].waitForExistence(timeout: 5))
  }

  private func attachScreenshot(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
