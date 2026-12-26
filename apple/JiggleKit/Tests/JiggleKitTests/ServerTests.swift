import CoreGraphics
import Foundation
import ImageIO
import JinxJSON
import Testing
import UniformTypeIdentifiers
@testable import JiggleKit

// These run against a live server, named by JIGGLE_TEST_SERVER, and are
// skipped without one.  bin/scratch-server, at the top of the repository,
// serves one at http://localhost:8740.
let testServer = ProcessInfo.processInfo.environment["JIGGLE_TEST_SERVER"].flatMap(URL.init(string:))

func newDirectory() -> URL {
  FileManager.default.temporaryDirectory.appending(path: "jigglekit-\(UUID())")
}

// openLibrary syncs a fresh mirror of the test server into a temporary
// directory and waits for its index.
@MainActor
func openLibrary(in directory: URL? = nil) async throws -> Library {
  let dir = directory ?? newDirectory()
  let server = try #require(testServer)
  let library = try await Library.open(server: server, directory: dir)
  library.start()
  while case .syncing = library.phase { try await Task.sleep(for: .milliseconds(50)) }
  #expect(library.phase == .ready)
  return library
}

// eventually waits, by default up to ten seconds, for a condition.
@MainActor
func eventually(_ what: String, within seconds: Double = 10, _ condition: () async throws -> Bool) async throws {
  for _ in 0..<Int(seconds * 20) {
    if try await condition() { return }
    try await Task.sleep(for: .milliseconds(50))
  }
  Issue.record("never: \(what)")
}

// newJPEG writes a small JPEG of random pixels, so that no library has it
// already, and returns its file.
func newJPEG() throws -> URL {
  let side = 64
  var pixels = (0..<(side * side * 4)).map { _ in UInt8.random(in: 0...255) }
  let context = try #require(CGContext(
    data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
  ))
  let image = try #require(context.makeImage())
  let file = FileManager.default.temporaryDirectory.appending(path: "jigglekit-\(UUID()).jpg")
  let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
  CGImageDestinationAddImage(destination, image, nil)
  #expect(CGImageDestinationFinalize(destination))
  return file
}

// The live tests run one at a time: importing adds a photo to the server
// for a moment, which another test counting photos mustn't see.
@Suite(.serialized, .enabled(if: testServer != nil))
@MainActor
struct LiveServer {
  // The scratch server publishes all but five of its photos to the stack:
  // it leaves two pending, makes two private, and makes one unlisted.
  @Test func sync() async throws {
    let library = try await openLibrary()
    defer { library.stop() }
    #expect(library.photos.count > 4)
    #expect(library.stack.count == library.photos.count - 5)
    #expect(library.stack.allSatisfy { $0.isPublic })
    #expect(library.stack.allSatisfy { $0.renditions["h480.webp"] != nil })
  }

  // Every photo in the stack has its grid image kept, pinned, and it can be
  // decoded at the size the grid wants.
  @Test func thumbnails() async throws {
    let library = try await openLibrary()
    defer { library.stop() }
    let thumbnails = library.thumbnails
    // The unlisted photo is in an album, so its image is kept too.
    #expect(thumbnails.wanted == library.stack.count + 1)
    try await eventually("every image kept") { thumbnails.present == thumbnails.wanted }
    for photo in library.photos.values where photo.isPublished {
      let rendition = try #require(photo.renditions[Thumbnails.rendition])
      let record = try await library.blobs.status(rendition.blobId)
      #expect(record?.isPinned == true && record?.isComplete == true, "\(photo.id)")
    }
    let first = try #require(library.stack.first?.renditions[Thumbnails.rendition])
    let image = try #require(await library.images.image(first, maxPixels: 300))
    #expect(max(image.width, image.height) == 300)
  }

  // A library opened before opens again from what it kept, waiting for no
  // answer: this server's address is one that never gives any.
  @Test func openingAgainOffline() async throws {
    let dir = newDirectory()
    let before = try await openLibrary(in: dir)
    try await eventually("every image kept") { before.thumbnails.present == before.thumbnails.wanted }
    before.stop()

    let silent = try #require(URL(string: "http://192.0.2.1"))
    let started = ContinuousClock.now
    let library = try await Library.open(server: silent, directory: dir)
    defer { library.stop() }
    library.start()
    try await eventually("the front of the stack") { library.phase == .ready }
    #expect(library.stack.map(\.id) == Array(before.stack.map(\.id).prefix(library.stack.count)))
    let first = try #require(library.stack.first?.renditions[Thumbnails.rendition])
    #expect(await library.images.image(first, maxPixels: 300) != nil)
    #expect(ContinuousClock.now - started < .seconds(5))

    try await eventually("the rest of the library") { library.isIndexed }
    #expect(library.stack == before.stack)
    #expect(library.albumList == before.albumList)
    #expect(library.thumbnails.present == library.thumbnails.wanted)
  }

  // A library opened with an account the server no longer has says so, and
  // then opens with the one it has.
  @Test func accountChanged() async throws {
    let dir = newDirectory()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data("former".utf8).write(to: dir.appending(path: "account"))
    let former = try await Library.open(server: try #require(testServer), directory: dir)
    var changed = false
    former.accountChanged = { changed = true }
    former.start()
    try await eventually("the account's change is noticed") { changed }
    former.stop()

    let library = try await openLibrary(in: dir)
    defer { library.stop() }
    #expect(!library.stack.isEmpty)
  }

  // The scratch server's albums: "Snacks" and "Vienna" are listed, newest
  // first, and "Kept private", of private photos only, isn't.  "Vienna" has
  // an unlisted photo among its dozen, and its cover set.
  @Test func albums() async throws {
    let library = try await openLibrary()
    defer { library.stop() }
    #expect(library.albums.count == 3)
    #expect(library.albumList.map(\.title) == ["Snacks", "Vienna"])
    let vienna = try #require(library.albumList.first { $0.title == "Vienna" })
    let shown = library.photos(of: vienna)
    #expect(shown.count == 12)
    #expect(shown.contains { $0.visibility == "unlisted" })
    #expect(library.cover(of: vienna)?.id == vienna.coverPhotoId)
    #expect(vienna.description.contains("**Vienna**"))
  }

  // The scratch server titles four photos "Sachertorte" in some way, but
  // only one of them is listed: the others are unlisted and private.
  @Test func searching() async throws {
    let library = try await openLibrary()
    defer { library.stop() }
    #expect(library.search("sachertorte").map(\.title) == ["Sachertorte"])
    #expect(library.search("vienna").count == 2)
    #expect(library.search("cafe sacher").count == 1)
  }

  // A photo to share is a JPEG as large as its largest rendition, named by
  // its title.  Its original says where it was taken, and the JPEG doesn't.
  @Test func sharing() async throws {
    let library = try await openLibrary()
    defer { library.stop() }
    let photo = try #require(library.search("sachertorte").first)
    #expect(photo.location != nil)
    let file = try await library.shareableFile(for: photo)
    #expect(file.lastPathComponent == "Sachertorte.jpg")
    let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
    #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
    let facts = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    #expect(facts[kCGImagePropertyPixelWidth] as? Int == photo.largestImage?.width)
    #expect(facts[kCGImagePropertyGPSDictionary] == nil)
  }

  // A video can be streamed: the server gives any part of it that's asked
  // for, and says that it's a video.
  @Test func streaming() async throws {
    let library = try await openLibrary()
    defer { library.stop() }
    let video = try #require(library.stack.compactMap(\.video).first)
    var request = URLRequest(url: try await library.streamURL(for: video, contentType: "video/mp4"))
    request.setValue("bytes=100-199", forHTTPHeaderField: "Range")
    let (data, response) = try await URLSession.shared.data(for: request)
    let http = try #require(response as? HTTPURLResponse)
    #expect(http.statusCode == 206)
    #expect(http.value(forHTTPHeaderField: "Content-Type") == "video/mp4")
    #expect(data.count == 100)
  }

  // A file the library has already, here a photo's own original, isn't
  // imported again: the server names the photo that has it.
  @Test func importingAgain() async throws {
    let library = try await openLibrary()
    defer { library.stop() }
    let photo = try #require(library.stack.first { $0.kind == .photo })
    let original = try await library.blobs.download(try #require(photo.blobId))
    let outcome = try await library.importFile(at: original, name: "again.jpg", modified: nil, contentType: "image/jpeg")
    #expect(outcome == .alreadyInLibrary(photoId: photo.id))
  }

  // A new file is uploaded and imported, pending, and the mirror learns
  // when the import is done.  The photo is destroyed afterward, so the
  // scratch library is as it was.
  @Test func importingNew() async throws {
    let library = try await openLibrary()
    defer { library.stop() }
    let file = try newJPEG()
    let outcome = try await library.importFile(at: file, name: "noise.jpg", modified: Date(), contentType: "image/jpeg")
    guard case .importing(let id) = outcome else {
      Issue.record("not imported: \(outcome)")
      return
    }
    try await eventually("the import done", within: 60) { library.photos[id]?.isImported == true }
    let photo = try #require(library.photos[id])
    #expect(photo.visibility == "pending")
    #expect(photo.renditions[Thumbnails.rendition] != nil)

    _ = try await library.call("Photo/set", ["destroy": .array([.string(id)])])
    library.syncNow()
    try await eventually("the photo gone") { library.photos[id] == nil }
  }

  // A file that isn't a photo or a video is refused.
  @Test func importingNonsense() async throws {
    let library = try await openLibrary()
    defer { library.stop() }
    let file = FileManager.default.temporaryDirectory.appending(path: "jigglekit-\(UUID()).txt")
    try Data("not a photo, \(UUID())\n".utf8).write(to: file)
    await #expect(throws: ServerRefusal.self) {
      try await library.importFile(at: file, name: "nonsense.txt", modified: nil, contentType: "text/plain")
    }
  }
}
