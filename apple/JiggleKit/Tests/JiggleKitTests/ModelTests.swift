import Foundation
import JinxJSON
import JinxStore
import Testing
@testable import JiggleKit

// photo makes a Photo as the mirror would hold it, with only what a test
// cares about given.
func photo(_ id: String, visibility: String = "public", added: String? = nil) -> Photo {
  var v: [String: JSONValue] = ["type": "photo", "visibility": .string(visibility)]
  if let added { v["added"] = .string(added) }
  return Photo(key: LocalKey(0), id: id, value: .object(v))!
}

// checkStack checks which of some photos the stack holds, and in what
// order.
func checkStack(_ photos: [Photo], is expected: [String], sourceLocation: SourceLocation = #_sourceLocation) {
  #expect(Library.stack(of: photos).map(\.id) == expected, sourceLocation: sourceLocation)
}

// checkDate checks that a time the server writes reads as the given
// moment, or doesn't read at all if that's nil.
func checkDate(_ text: String, is expected: TimeInterval?, sourceLocation: SourceLocation = #_sourceLocation) {
  #expect(parseDate(text)?.timeIntervalSince1970 == expected, sourceLocation: sourceLocation)
}

@Test func dates() {
  checkDate("2026-11-29T19:20:13-05:00", is: 1_795_998_013)
  checkDate("2026-11-30T00:20:13Z", is: 1_795_998_013)
  checkDate("2026-11-30T00:20:13", is: 1_795_998_013)
  checkDate("2026-11-30T00:20:13.5Z", is: 1_795_998_013)
  checkDate("2026-11-30T05:35:13+05:15", is: 1_795_998_013)
  checkDate("2026-02-30T12:00:00Z", is: nil)
  checkDate("2026-11-30", is: nil)
  checkDate("2026", is: nil)
  checkDate("", is: nil)
}

@Test func stackOrder() {
  checkStack([
    photo("a", added: "2026-11-01T00:00:00Z"),
    photo("b", added: "2026-11-03T00:00:00Z"),
    photo("c", added: "2026-11-02T00:00:00Z"),
  ], is: ["b", "c", "a"])

  checkStack([
    photo("y", added: "2026-11-01T00:00:00Z"),
    photo("x", added: "2026-11-01T00:00:00Z"),
    photo("z", added: "2026-11-01T00:00:00Z"),
  ], is: ["x", "y", "z"])

  checkStack([
    photo("old", added: "2026-11-01T00:00:00Z"),
    photo("undated"),
  ], is: ["old", "undated"])
}

@Test func stackHasOnlyPublicPhotos() {
  checkStack([
    photo("pub", visibility: "public"),
    photo("unl", visibility: "unlisted"),
    photo("prv", visibility: "private"),
    photo("pnd", visibility: "pending"),
  ], is: ["pub"])
}

@Test func decodingRenditions() throws {
  let p = try #require(Photo(key: LocalKey(1), id: "p1", value: [
    "type": "video",
    "visibility": "public",
    "renditions": [
      "h480.webp": ["blobId": "R1", "width": 853, "height": 480, "size": 1000],
      "broken": ["width": 10],
    ],
  ]))
  #expect(p.kind == .video)
  #expect(p.renditions.keys.sorted() == ["h480.webp"])
  #expect(p.renditions["h480.webp"] == Rendition(["blobId": "R1", "width": 853, "height": 480, "size": 1000]))
}
