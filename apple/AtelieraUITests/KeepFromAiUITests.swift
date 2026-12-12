import XCTest

// Keeping a room, then a single note, away from any AI (#189): both switches are reachable,
// and a note says when its room has already decided.
final class KeepFromAiUITests: XCTestCase {
  override func setUp() { continueAfterFailure = false }

  func testClosingARoomShowsOnItsNotesAndANoteCanBeClosedAlone() {
    let app = XCUIApplication()
    app.launchEnvironment["ATELIERA_UITEST"] = "1"
    app.launchEnvironment["ATELIERA_UITEST_NOW"] = "2026-03-20T09:30:00Z"
    app.launchEnvironment["ATELIERA_UITEST_TIME_ZONE"] = "Europe/London"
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

  // The audit wrongly says some of these labels can't grow (#282), so this measures them.
  func testEveryRoomGrowsWithTheTextSize() {
    let normal = roomHeights(textSize: "UICTContentSizeCategoryL")
    let largest = roomHeights(textSize: "UICTContentSizeCategoryAccessibilityXXXL")
    XCTAssertEqual(normal.count, 7)
    XCTAssertEqual(Set(normal.keys), Set(largest.keys))
    for (room, height) in normal {
      XCTAssertGreaterThan(largest[room] ?? 0, height * 1.5, room)
    }
  }

  private func roomHeights(textSize: String) -> [String: CGFloat] {
    let app = XCUIApplication()
    app.launchEnvironment["ATELIERA_UITEST"] = "1"
    app.launchEnvironment["ATELIERA_UITEST_NOW"] = "2026-03-20T09:30:00Z"
    app.launchEnvironment["ATELIERA_UITEST_TIME_ZONE"] = "Europe/London"
    app.launchArguments = ["-UIPreferredContentSizeCategoryName", textSize]
    app.launch()
    AppScreens.tab(app, .today)
    AppScreens.tap(app.buttons["settings-button"])
    let link = app.buttons["keep-from-ai-button"]
    AppScreens.scrollTo(link, in: app)
    AppScreens.tap(link)
    XCTAssertTrue(app.switches["keep-from-ai-inbox"].waitForExistence(timeout: 5))
    let rooms = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH 'keep-from-ai-'"))
    var heights: [String: CGFloat] = [:]
    // A form builds its rows as they scroll into view.
    for _ in 0..<5 {
      for room in rooms.allElementsBoundByIndex where room.isHittable {
        heights[room.identifier] = room.frame.height
      }
      app.swipeUp(velocity: .slow)
    }
    return heights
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
