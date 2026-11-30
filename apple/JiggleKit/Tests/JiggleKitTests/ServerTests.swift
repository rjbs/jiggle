import Foundation
import Testing
@testable import JiggleKit

// These run against a live server, named by JIGGLE_TEST_SERVER, and are
// skipped without one.  bin/scratch-server, at the top of the repository,
// serves one at http://localhost:8740.
let testServer = ProcessInfo.processInfo.environment["JIGGLE_TEST_SERVER"].flatMap(URL.init(string:))

// openLibrary syncs a fresh mirror of the test server into a temporary
// directory and waits for its index.
@MainActor
func openLibrary() async throws -> Library {
  let dir = FileManager.default.temporaryDirectory.appending(path: "jigglekit-\(UUID())")
  let server = try #require(testServer)
  let library = try await Library.open(server: server, directory: dir)
  library.start()
  while case .syncing = library.phase { try await Task.sleep(for: .milliseconds(50)) }
  #expect(library.phase == .ready)
  return library
}

// The scratch server publishes all but four of its photos, leaving two
// pending and making two private.
@Test(.enabled(if: testServer != nil))
@MainActor
func sync() async throws {
  let library = try await openLibrary()
  defer { library.stop() }
  #expect(library.photos.count > 4)
  #expect(library.stack.count == library.photos.count - 4)
  #expect(library.stack.allSatisfy { $0.isPublic })
  #expect(library.stack.allSatisfy { $0.renditions["h480.webp"] != nil })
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

// Every photo in the stack has its grid image kept, pinned, and it can be
// decoded at the size the grid wants.
@Test(.enabled(if: testServer != nil))
@MainActor
func thumbnails() async throws {
  let library = try await openLibrary()
  defer { library.stop() }
  let thumbnails = library.thumbnails
  #expect(thumbnails.wanted == library.stack.count)
  try await eventually("every image kept") { thumbnails.present == thumbnails.wanted }
  for photo in library.stack {
    let rendition = try #require(photo.renditions[Thumbnails.rendition])
    let record = try await library.blobs.status(rendition.blobId)
    #expect(record?.isPinned == true && record?.isComplete == true, "\(photo.id)")
  }
  let first = try #require(library.stack.first?.renditions[Thumbnails.rendition])
  let image = try #require(await library.images.image(first, maxPixels: 300))
  #expect(max(image.width, image.height) == 300)
}
