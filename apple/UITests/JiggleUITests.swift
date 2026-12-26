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

  func screenshot(_ name: String, of screen: XCUIScreen = .main) {
    // The app's own screenshot is turned and cropped in landscape.
    let shot = XCTAttachment(screenshot: screen.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  /// A photo in the viewer, which has the neighbors of the one showing too.
  func viewed(_ id: String) -> XCUIElement {
    app.descendants(matching: .any)["viewer.photo.\(id)"]
  }

  /// Waits for something to be so, and fails if it never is.
  func check(_ element: XCUIElement, _ format: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
    let found = expectation(for: NSPredicate(format: format), evaluatedWith: element)
    XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: 5), .completed, "\(what): never \(format)", file: file, line: line)
  }

  /// Waits for the viewer to show the photo with this id.
  func checkShowing(_ id: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
    check(viewed(id), "exists == true AND hittable == true", "\(what), \(id)", file: file, line: line)
  }

  /// Waits for the viewer to be gone, and the tile of the photo it showed
  /// to be there in the grid.
  func checkClosed(on id: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
    check(viewed(id), "exists == false", what, file: file, line: line)
    check(app.buttons["tile.\(id)"], "exists == true AND hittable == true", "\(what), the photo's tile", file: file, line: line)
  }

  /// Drags a finger over the screen, between points given as fractions of
  /// its size, and lets go without a flick.
  func drag(from start: CGVector, to end: CGVector) {
    app.coordinate(withNormalizedOffset: start)
      .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: end), withVelocity: 500, thenHoldForDuration: 0.3)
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
    checkClosed(on: first, "after the back button")
    screenshot("closed")
  }

  /// A tap on the photo hides the controls, and another shows them.
  func testControls() throws {
    let id = photoId(tiles.element(boundBy: 0))
    tiles.element(boundBy: 0).tap()
    checkShowing(id, "the tapped photo")
    let back = app.buttons["viewer.close"]
    check(back, "hittable == true", "the controls, on opening")
    XCTAssertTrue(app.descendants(matching: .any)["viewer.caption"].exists, "no caption")
    XCTAssertTrue(app.buttons["viewer.share"].exists, "no share button")

    viewed(id).tap()
    check(back, "exists == false", "the controls, after a tap")
    screenshot("bare")
    viewed(id).tap()
    check(back, "exists == true AND hittable == true", "the controls, after another tap")
    screenshot("controls")
  }

  /// A drag down closes the viewer, from whichever photo it's on, unless
  /// it's a short one; and closing it where it was opened leaves the grid
  /// where it was.
  func testDragAway() throws {
    app.swipeUp()
    let seen = tiles.allElementsBoundByIndex.filter(\.isHittable)
    let tile = seen[seen.count / 2]
    let id = photoId(tile)
    let frame = tile.frame
    tile.tap()
    checkShowing(id, "the tapped photo")
    sleep(1)

    drag(from: CGVector(dx: 0.5, dy: 0.5), to: CGVector(dx: 0.6, dy: 0.55))
    checkShowing(id, "after a short drag down")

    drag(from: CGVector(dx: 0.5, dy: 0.4), to: CGVector(dx: 0.7, dy: 0.75))
    checkClosed(on: id, "after a drag down")
    XCTAssertEqual(app.buttons["tile.\(id)"].frame, frame, "the grid moved")
    screenshot("closed")

    app.buttons["tile.\(id)"].tap()
    checkShowing(id, "opened again")
    var last = id
    for _ in 1...8 {
      app.swipeLeft()
      sleep(1)
      last = try XCTUnwrap(showing(), "nothing showing")
    }
    XCTAssertNotEqual(last, id)
    app.swipeDown()
    checkClosed(on: last, "after swiping along and then down")
    screenshot("closed further on")
  }

  /// On its side, an iPhone has safe areas at its left and right, which the
  /// photo ignores and the controls don't.
  func testLandscape() throws {
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    sleep(2)
    let id = photoId(tiles.element(boundBy: 1))
    tiles.element(boundBy: 1).tap()
    checkShowing(id, "the tapped photo")
    sleep(1)
    XCTAssertEqual(viewed(id).frame.midX, app.frame.midX, accuracy: 1, "the photo isn't in the middle")
    check(app.buttons["viewer.details"], "exists == true AND hittable == true", "the details button")
    screenshot("wide")

    app.swipeUp()
    check(app.staticTexts["details.title"], "exists == true AND hittable == true", "the details, after a swipe up")
    sleep(1)
    screenshot("wide details")
    app.swipeDown()
    check(app.staticTexts["details.title"], "exists == false", "the details, after a swipe down")

    drag(from: CGVector(dx: 0.4, dy: 0.3), to: CGVector(dx: 0.6, dy: 0.8))
    checkClosed(on: id, "after a drag down")
  }

  /// The id of the photo in the viewer: the one in the middle of the screen.
  func showing() -> String? {
    let middle = app.frame.midX
    return app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'viewer.photo.'"))
      .allElementsBoundByIndex.first { $0.frame.minX < middle && $0.frame.maxX > middle }
      .map { String($0.identifier.dropFirst("viewer.photo.".count)) }
  }

  /// A drag up brings up the details, which stay for the next photo, and
  /// scroll; a drag down puts them away, and another closes the viewer.
  func testDetails() throws {
    let first = photoId(tiles.element(boundBy: 0))
    let second = photoId(tiles.element(boundBy: 1))
    tiles.element(boundBy: 0).tap()
    checkShowing(first, "the tapped photo")
    sleep(1)

    let title = app.staticTexts["details.title"]
    XCTAssertFalse(title.exists, "details before they were asked for")
    app.swipeUp()
    check(title, "exists == true AND hittable == true", "the details, after a swipe up")
    sleep(2)
    screenshot("details")

    drag(from: CGVector(dx: 0.8, dy: 0.25), to: CGVector(dx: 0.1, dy: 0.25))
    checkShowing(second, "after a swipe left with details")
    check(title, "exists == true AND hittable == true", "the next photo's details")
    sleep(1)
    screenshot("next")

    drag(from: CGVector(dx: 0.5, dy: 0.85), to: CGVector(dx: 0.5, dy: 0.6))
    XCTAssertTrue(viewed(second).exists, "scrolling the details closed the viewer")
    screenshot("scrolled")

    drag(from: CGVector(dx: 0.5, dy: 0.2), to: CGVector(dx: 0.5, dy: 0.6))
    check(title, "exists == false", "the details, after a drag down")
    checkShowing(second, "with the details put away")

    app.buttons["viewer.details"].tap()
    check(title, "exists == true", "the details, after their button")
    viewed(second).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    check(title, "exists == false", "the details, after a tap on the photo")

    app.swipeDown()
    checkClosed(on: second, "after a swipe down")
  }

  /// A pinch zooms into the photo, and a swipe then pans it instead of
  /// moving on; a double tap zooms back out, and in again.
  func testZoom() throws {
    let first = photoId(tiles.element(boundBy: 0))
    let second = photoId(tiles.element(boundBy: 1))
    tiles.element(boundBy: 0).tap()
    checkShowing(first, "the tapped photo")
    let photo = viewed(first)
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
    app.swipeDown()
    checkShowing(first, "after a swipe down while zoomed")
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

  /// With a TV connected, it shows the viewer's photo, following a swipe,
  /// and stops when the viewer's closed.  A real one then mirrors the
  /// iPhone, but the simulator's goes black.  See bin/ui-test --tv.
  @MainActor
  func testPresenting() throws {
    try XCTSkipIf(XCUIScreen.screens.count < 2, "no TV is connected")
    checkTV("the stack", showsPhoto: false)
    let first = photoId(tiles.element(boundBy: 1))
    let second = photoId(tiles.element(boundBy: 2))
    tiles.element(boundBy: 1).tap()
    checkShowing(first, "the tapped photo")
    checkTV("a photo", showsPhoto: true)
    let before = tv().screenshot().pngRepresentation
    app.swipeLeft()
    checkShowing(second, "after a swipe")
    checkTV("swiped", showsPhoto: true)
    XCTAssertNotEqual(tv().screenshot().pngRepresentation, before, "the TV didn't follow a swipe")
    screenshot("iPhone")
    app.buttons["viewer.close"].tap()
    checkTV("closed", showsPhoto: false)
  }

  /// A video plays on a tap, on a TV too if there is one, until it's swiped
  /// away, or it ends, or the system's own close button closes the viewer.
  @MainActor
  func testVideo() throws {
    var found: XCUIElement?
    for _ in 0..<12 where found == nil {
      found = tiles.allElementsBoundByIndex.first { $0.isHittable && $0.label == "Video" }
      if found == nil { app.swipeUp() }
    }
    let id = photoId(try XCTUnwrap(found, "no video in the stack"))
    app.buttons["tile.\(id)"].tap()
    checkShowing(id, "the video")
    let play = viewed(id).buttons["viewer.play"]
    play.tap()
    check(play, "exists == false", "the play mark, while playing")
    sleep(2)
    for screen in XCUIScreen.screens { checkMoving(screen) }
    screenshot("playing")

    app.swipeUp()
    check(app.staticTexts["details.title"], "exists == true AND hittable == true", "the details of a video playing")
    app.swipeDown()
    check(app.staticTexts["details.title"], "exists == false", "the details, put away")

    app.swipeLeft()
    sleep(1)
    XCTAssertNotEqual(showing(), id, "a swipe didn't leave the video")
    app.swipeRight()
    checkShowing(id, "the video, swiped back to")
    check(play, "exists == true AND hittable == true", "the play mark, swiped back to")

    play.tap()
    check(play, "exists == false", "the play mark, playing again")
    XCTAssertTrue(play.waitForExistence(timeout: 30), "the video didn't end")
    check(app.buttons["viewer.close"], "exists == true AND hittable == true", "the controls, once it's ended")

    play.tap()
    sleep(2)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap()
    let close = app.buttons["Close"]
    XCTAssertTrue(close.waitForExistence(timeout: 3), "the system's controls didn't appear")
    screenshot("controls")
    close.tap()
    checkClosed(on: id, "after the system's close button")
    screenshot("closed")
  }

  /// Checks that what's on a screen is changing.
  func checkMoving(_ screen: XCUIScreen, file: StaticString = #filePath, line: UInt = #line) {
    let before = screen.screenshot().pngRepresentation
    sleep(1)
    XCTAssertNotEqual(screen.screenshot().pngRepresentation, before, "nothing's moving", file: file, line: line)
  }

  func tv() -> XCUIScreen {
    XCUIScreen.screens.first { $0 != XCUIScreen.main }!
  }

  /// Checks whether the TV has a photo on it, by whether it's black down
  /// the middle, as the simulator's is when it's not the app's.
  func checkTV(_ name: String, showsPhoto: Bool, file: StaticString = #filePath, line: UInt = #line) {
    sleep(3)
    screenshot(name, of: tv())
    let image = tv().screenshot().image.cgImage!
    let strip = image.cropping(to: CGRect(x: image.width / 2, y: image.height / 4, width: 4, height: image.height / 2))!
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
      data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.interpolationQuality = .medium
    context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    XCTAssertEqual(pixel[0...2].contains { $0 > 8 }, showsPhoto, "\(name): the TV has \(pixel)", file: file, line: line)
  }

  /// A photo's details link to its album: from the stack, that's opened
  /// over the stack, and from the album itself, it's only gone back to.
  @MainActor
  func testAlbumLinks() throws {
    app.tabBars.buttons["Albums"].tap()
    albums.matching(NSPredicate(format: "label BEGINSWITH 'Vienna'")).firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Vienna"].waitForExistence(timeout: 5), "Vienna didn't open")
    let inVienna = Set(tiles.allElementsBoundByIndex.map(photoId))
    let first = photoId(tiles.element(boundBy: 0))
    openAlbum("Vienna", from: first)
    app.navigationBars["Vienna"].buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.navigationBars["Albums"].waitForExistence(timeout: 5), "Vienna was opened over itself")

    app.tabBars.buttons["Photos"].tap()
    var found: String?
    for _ in 0..<12 where found == nil {
      found = tiles.allElementsBoundByIndex.first { $0.isHittable && inVienna.contains(photoId($0)) }.map(photoId)
      if found == nil { app.swipeUp() }
    }
    let id = try XCTUnwrap(found, "no photo from Vienna in the stack")
    openAlbum("Vienna", from: id)
    sleep(1)
    screenshot("from the stack")
    app.navigationBars["Vienna"].buttons.element(boundBy: 0).tap()
    checkClosed(on: id, "back from the album")
  }

  /// Opens a photo from the grid showing, and then an album from its details.
  func openAlbum(_ title: String, from id: String, file: StaticString = #filePath, line: UInt = #line) {
    app.buttons["tile.\(id)"].tap()
    checkShowing(id, "the tapped photo", file: file, line: line)
    app.buttons["viewer.details"].tap()
    let link = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'details.album.' AND label == %@", title)).firstMatch
    check(link, "exists == true AND hittable == true", "the link to \(title)", file: file, line: line)
    sleep(1)
    screenshot("link")
    link.tap()
    check(viewed(id), "exists == false", "after the link to \(title)", file: file, line: line)
    XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "\(title) didn't open", file: file, line: line)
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
    checkClosed(on: found, "after the back button")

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
