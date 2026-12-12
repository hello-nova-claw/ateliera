import XCTest

// Keeping a room, then a single note, away from any AI (#189): both switches are reachable,
// and a note says when its room has already decided.
final class KeepFromAiUITests: XCTestCase {
  override func setUp() { continueAfterFailure = false }

  func testClosingARoomShowsOnItsNotesAndANoteCanBeClosedAlone() {
    let app = XCUIApplication()
    app.launchEnvironment["ATELIERA_UITEST"] = "1"
    app.launch()
    capture("An invented afternoon.", in: app)

    openDetails(in: app)
    XCTAssertFalse(app.staticTexts["metadata-kept-by-room"].exists)
    let noteSwitch = app.switches["metadata-keep-from-ai"]
    AppScreens.scrollTo(noteSwitch, in: app)
    XCTAssertEqual(noteSwitch.value as? String, "0")
    AppScreens.back(app)
    AppScreens.dismissSheet(app)

    AppScreens.tab(app, .today)
    AppScreens.tap(app.buttons["settings-button"])
    let link = app.buttons["keep-from-ai-button"]
    AppScreens.scrollTo(link, in: app)
    AppScreens.tap(link)
    flip(app.switches["keep-from-ai-inbox"])
    attachScreenshot("keep-from-ai")
    AppScreens.back(app)
    AppScreens.dismissSheet(app)

    openDetails(in: app)
    AppScreens.scrollTo(noteSwitch, in: app)
    XCTAssertTrue(app.staticTexts["metadata-kept-by-room"].waitForExistence(timeout: 5))
    attachScreenshot("details-kept-by-room")
    flip(noteSwitch)
    XCTAssertFalse(app.staticTexts["metadata-kept-by-room"].exists)
    attachScreenshot("details-kept")
    AppScreens.back(app)
    AppScreens.tap(app.buttons["note-save-button"])

    openDetails(in: app)
    AppScreens.scrollTo(noteSwitch, in: app)
    XCTAssertEqual(noteSwitch.value as? String, "1", "The note's own mark is saved")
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

  // The tab keeps the room that was open, so the room's button may already be gone.
  private func openInbox(in app: XCUIApplication) {
    AppScreens.tab(app, .browse)
    let inbox = app.buttons["room-inbox"]
    guard inbox.waitForExistence(timeout: 3) else { return }
    AppScreens.scrollTo(inbox, in: app)
    inbox.tap()
  }

  private func openDetails(in app: XCUIApplication) {
    openInbox(in: app)
    let row = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS %@", "An invented afternoon.")).firstMatch
    AppScreens.tap(row)
    AppScreens.tap(app.buttons["note-details-button"])
  }

  private func attachScreenshot(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
