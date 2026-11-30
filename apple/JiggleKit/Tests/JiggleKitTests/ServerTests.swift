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
