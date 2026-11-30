import XCTest

// These drive the iOS app in the simulator against a live server: by
// default the scratch server (bin/scratch-server, on localhost:8740), or
// the one named by JIGGLE_TEST_SERVER, which xcodebuild passes through
// when it's given as TEST_RUNNER_JIGGLE_TEST_SERVER.  They change nothing
// on the server.
//
// Each test saves screenshots as attachments; bin/ui-test exports them.

let testServer = ProcessInfo.processInfo.environment["JIGGLE_TEST_SERVER"] ?? "http://localhost:8740"

/// The first sync of a full library in the simulator takes a while.
let syncTimeout: TimeInterval = 180

@MainActor
final class JiggleUITests: XCTestCase {
  var app: XCUIApplication!

  override func setUp() async throws {
    continueAfterFailure = false
    app = XCUIApplication()
    // A launch argument "-key value" lands in UserDefaults' argument
    // domain, where the app looks for its server.
    app.launchArguments = ["-serverURL", testServer]
    app.launch()
    XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: syncTimeout), "the stack never appeared")
  }

  var tiles: XCUIElementQuery {
    app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tile.'"))
  }

  /// The id of the photo a tile shows.
  func photoId(_ tile: XCUIElement) -> String {
    String(tile.identifier.dropFirst("tile.".count))
  }

  func screenshot(_ name: String) {
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  /// Waits for the viewer to show the photo with this id.
  func checkShowing(_ id: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
    let close = app.buttons["viewer.close"]
    let showing = NSPredicate(format: "value == %@", id)
    let found = expectation(for: showing, evaluatedWith: close)
    XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: 5), .completed, "\(what): showing \(close.value ?? "nothing"), not \(id)", file: file, line: line)
  }

  func testViewer() throws {
    screenshot("stack")
    let first = photoId(tiles.element(boundBy: 0))
    let second = photoId(tiles.element(boundBy: 1))

    tiles.element(boundBy: 0).tap()
    checkShowing(first, "the tapped photo")
    sleep(2)
    screenshot("viewer")

    app.swipeLeft()
    checkShowing(second, "after a swipe left")
    sleep(1)
    screenshot("swiped")

    app.swipeRight()
    checkShowing(first, "after a swipe back")

    app.buttons["viewer.close"].tap()
    XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 5), "the stack didn't come back")
    screenshot("closed")
  }

  var albums: XCUIElementQuery {
    app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'album.'"))
  }

  /// The scratch server's albums, as the site would list them: "Snacks",
  /// the newer, then "Vienna"; "Kept private", of private photos only, not
  /// at all.  "Vienna" shows its dozen photos, one unlisted, and opens in
  /// the viewer like the stack.
  func testAlbums() throws {
    app.tabBars.buttons["Albums"].tap()
    XCTAssertTrue(albums.firstMatch.waitForExistence(timeout: 5), "no albums appeared")
    XCTAssertEqual(albums.count, 2)
    XCTAssertTrue(albums.element(boundBy: 0).label.hasPrefix("Snacks"), albums.element(boundBy: 0).label)
    XCTAssertTrue(albums.element(boundBy: 1).label.hasPrefix("Vienna"), albums.element(boundBy: 1).label)
    sleep(1)
    screenshot("albums")

    albums.element(boundBy: 1).tap()
    XCTAssertTrue(app.navigationBars["Vienna"].waitForExistence(timeout: 5), "Vienna didn't open")
    let description = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'and around it'"))
    XCTAssertTrue(description.firstMatch.exists, "no description")
    XCTAssertEqual(tiles.count, 12)
    sleep(1)
    screenshot("vienna")

    let first = photoId(tiles.element(boundBy: 0))
    tiles.element(boundBy: 0).tap()
    checkShowing(first, "the album's first photo")
    app.buttons["viewer.close"].tap()
    XCTAssertTrue(app.navigationBars["Vienna"].waitForExistence(timeout: 5), "the album didn't come back")
  }

  /// Searching the scratch server: "sachertorte" finds the one listed
  /// photo so titled, not the unlisted or private ones; "vienna" finds the
  /// two photos with that tag; and nonsense finds nothing.
  func testSearch() throws {
    app.tabBars.buttons["Search"].tap()
    let field = app.searchFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5), "no search field")
    field.tap()

    field.typeText("sachertorte")
    XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 5), "nothing found")
    XCTAssertEqual(tiles.count, 1)
    screenshot("sachertorte")

    let found = photoId(tiles.element(boundBy: 0))
    tiles.element(boundBy: 0).tap()
    checkShowing(found, "the photo found")
    app.buttons["viewer.close"].tap()

    field.tap()
    field.clearText()
    field.typeText("vienna")
    XCTAssertTrue(app.staticTexts["search.count"].waitForExistence(timeout: 5), "nothing found")
    XCTAssertEqual(tiles.count, 2)

    field.clearText()
    field.typeText("zzyzx")
    XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'zzyzx'")).firstMatch.waitForExistence(timeout: 5), "no word of nothing found")
    XCTAssertEqual(tiles.count, 0)
    screenshot("nothing")
  }
}

extension XCUIElement {
  /// Deletes whatever is in a text field.
  func clearText() {
    guard let text = value as? String, !text.isEmpty else { return }
    typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
  }
}
