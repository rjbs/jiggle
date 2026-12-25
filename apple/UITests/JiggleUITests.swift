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

  /// A pinch zooms into the photo, and a swipe then pans it instead of
  /// moving on; a double tap zooms back out, and in again.
  func testZoom() throws {
    let first = photoId(tiles.element(boundBy: 0))
    let second = photoId(tiles.element(boundBy: 1))
    tiles.element(boundBy: 0).tap()
    checkShowing(first, "the tapped photo")
    let photo = app.descendants(matching: .any)["viewer.photo.\(first)"]
    checkZoom(photo, "fit", "on opening")

    photo.pinch(withScale: 3, velocity: 1)
    checkZoom(photo, "zoomed", "after a pinch")
    screenshot("pinched")

    app.swipeLeft()
    checkShowing(first, "after a swipe while zoomed")
    screenshot("panned")

    photo.doubleTap()
    checkZoom(photo, "fit", "after a double tap while zoomed")
    photo.doubleTap()
    checkZoom(photo, "zoomed", "after a double tap while fit")
    screenshot("double-tapped")
    photo.doubleTap()
    checkZoom(photo, "fit", "after another double tap")

    app.swipeLeft()
    checkShowing(second, "after a swipe once fit again")
  }

  /// Waits for a photo in the viewer to be zoomed, or fit.
  func checkZoom(_ photo: XCUIElement, _ zoom: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
    let found = expectation(for: NSPredicate(format: "value == %@", zoom), evaluatedWith: photo)
    XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: 5), .completed, "\(what): \(photo.value ?? "nothing"), not \(zoom)", file: file, line: line)
  }

  var albums: XCUIElementQuery {
    app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'album.'"))
  }

  /// The scratch server's albums: "Snacks" and "Vienna" are listed, and
  /// "Kept private", of private photos only, isn't.  "Vienna" shows its
  /// dozen photos, one unlisted, and opens in the viewer like the stack.
  ///
  /// The list's order is checked by JiggleKit's live tests, not here: the
  /// order a query gives the cells in isn't their order on the screen, and
  /// the frames XCUITest reports for this grid's cells aren't where they're
  /// drawn either.
  func testAlbums() throws {
    app.tabBars.buttons["Albums"].tap()
    XCTAssertTrue(albums.firstMatch.waitForExistence(timeout: 5), "no albums appeared")
    XCTAssertEqual(Set(albums.allElementsBoundByIndex.map { String($0.label.prefix(6)) }), ["Snacks", "Vienna"])
    sleep(1)
    screenshot("albums")

    albums.matching(NSPredicate(format: "label BEGINSWITH 'Vienna'")).firstMatch.tap()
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

extension JiggleUITests {
  /// Sends a photo from the simulator's photo library: the newest, which
  /// bin/ui-test has just put there.  The server imports it, and the photo
  /// is deleted from the simulator.  The photo the server made is destroyed
  /// afterward, so the scratch library is as it was.
  ///
  /// The system's photo picker runs in another process, whose photos this
  /// can't see, so the photo and the picker's checkmark are tapped by
  /// where they are on the "Jiggle iPhone" simulator's screen.
  func testUpload() async throws {
    let before = try await photoIds()

    app.buttons["upload.open"].tap()
    XCTAssertTrue(app.buttons["upload.choose"].waitForExistence(timeout: 5), "the uploader didn't open")
    app.buttons["upload.choose"].tap()
    // The picker can take a while to load, the first time.
    XCTAssertTrue(app.staticTexts["Select Items"].waitForExistence(timeout: 30), "the picker never loaded")
    sleep(1)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.42)).tap()
    sleep(1)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.12)).tap()

    // The first time, the system asks for access to the photo library.
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.buttons["Allow Full Access"].firstMatch
    if allow.waitForExistence(timeout: 5) { allow.tap() }

    let imported = app.staticTexts["Imported"]
    XCTAssertTrue(imported.waitForExistence(timeout: 60), "the photo never imported")
    screenshot("imported")

    let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete 1 Photo'")).firstMatch
    XCTAssertTrue(delete.isEnabled)
    delete.tap()
    // The system asks before deleting, as an alert in the app or from
    // SpringBoard.
    let confirm = app.alerts.buttons["Delete"].exists ? app.alerts.buttons["Delete"] : springboard.alerts.buttons["Delete"]
    if confirm.waitForExistence(timeout: 5) { confirm.tap() }
    XCTAssertTrue(imported.waitForNonExistence(timeout: 10), "the photo wasn't deleted from the iPhone")
    screenshot("deleted")

    let made = try await photoIds().subtracting(before)
    XCTAssertEqual(made.count, 1, "the server didn't get one new photo")
    _ = try await jmap("Photo/set", ["destroy": Array(made)])
  }

  /// Every photo id on the test server.
  func photoIds() async throws -> Set<String> {
    let result = try await jmap("Photo/query", [:])
    return Set(result["ids"] as? [String] ?? [])
  }

  /// One method call to the test server, which needs no authentication;
  /// its response's arguments.
  func jmap(_ method: String, _ arguments: [String: Any]) async throws -> [String: Any] {
    var args = arguments
    args["accountId"] = "photos"
    let body: [String: Any] = [
      "using": ["urn:ietf:params:jmap:core", "https://semiotic.systems/jmap/jiggle"],
      "methodCalls": [[method, args, "0"]],
    ]
    var request = URLRequest(url: URL(string: testServer)!.appending(path: "jmap/api"))
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (data, _) = try await URLSession.shared.data(for: request)
    let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    let responses = json?["methodResponses"] as? [[Any]]
    return responses?.first?[1] as? [String: Any] ?? [:]
  }
}

extension XCUIElement {
  /// Deletes whatever is in a text field.
  func clearText() {
    guard let text = value as? String, !text.isEmpty else { return }
    typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
  }
}
