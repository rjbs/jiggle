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
}
