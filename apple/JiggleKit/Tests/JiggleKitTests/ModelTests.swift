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
func checkStack(_ photos: [Photo], is expected: [String], showsPrivate: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) {
  let found = showsPrivate
    ? Library.stack(of: photos, showsPrivate: true)
    : Library.stack(of: photos)
  #expect(found.map(\.id) == expected, sourceLocation: sourceLocation)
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

// checkNames checks how a photo's date and title are written, given when
// it was taken and its title.
func checkNames(taken: String?, title: String = "", date: String?, called name: String, sourceLocation: SourceLocation = #_sourceLocation) {
  var v: [String: JSONValue] = ["type": "photo", "visibility": "public", "title": .string(title)]
  if let taken { v["taken"] = .string(taken) }
  let p = Photo(key: LocalKey(0), id: "p", value: .object(v))!
  #expect(p.displayDate == date, sourceLocation: sourceLocation)
  #expect(p.displayTitle == name, sourceLocation: sourceLocation)
}

@Test func names() {
  checkNames(taken: "2008-01-06T19:36:12", date: "6 January 2008, 19:36", called: "6 January 2008, 19:36")
  checkNames(taken: "2026-12-25T00:05:00+02:00", date: "25 December 2026, 00:05", called: "25 December 2026, 00:05")
  checkNames(taken: "2008-01-06T19:36:12", title: "Lunch", date: "6 January 2008, 19:36", called: "Lunch")
  checkNames(taken: "2008", date: "2008", called: "2008")
  checkNames(taken: nil, title: "Lunch", date: nil, called: "Lunch")
  checkNames(taken: nil, date: nil, called: "Untitled")
}

// checkDuration checks how a video's length in seconds is written.
func checkDuration(_ seconds: Double, is expected: String, sourceLocation: SourceLocation = #_sourceLocation) {
  #expect(Original(["duration": .number(seconds)])?.displayDuration == expected, sourceLocation: sourceLocation)
}

@Test func durations() {
  checkDuration(7.165, is: "0:07")
  checkDuration(59.6, is: "1:00")
  checkDuration(3723, is: "1:02:03")
}

@Test func decodingLocationAndOriginal() throws {
  let p = try #require(Photo(key: LocalKey(1), id: "p1", value: [
    "type": "photo",
    "visibility": "public",
    "location": ["lat": 48.25, "lon": 16, "isPrivate": true],
    "original": ["name": "IMG_1.JPG", "size": 1000, "width": 40, "height": 30, "duration": .null],
  ]))
  #expect(p.location == Location(["lat": 48.25, "lon": 16, "isPrivate": true]))
  #expect(p.location?.longitude == 16)
  #expect(p.location?.isPrivate == true)
  #expect(p.original?.name == "IMG_1.JPG")
  #expect(p.original?.displayDuration == nil)
  #expect(photo("bare").location == nil)
  #expect(photo("bare").original == nil)
}

// checkPixels checks how large a photo's original is drawn on a 4K display,
// by its longest side.
func checkPixels(_ width: Int, _ height: Int, rotate: Int = 0, is expected: Int, sourceLocation: SourceLocation = #_sourceLocation) {
  var p = photo("p")
  p.rotate = rotate
  p.original = Original(.object(["width": .number(Double(width)), "height": .number(Double(height))]))
  #expect(p.originalPixels(filling: CGSize(width: 3840, height: 2160)) == expected, sourceLocation: sourceLocation)
}

@Test func originalsOnALargeDisplay() {
  checkPixels(5712, 4284, is: 2880)
  checkPixels(4284, 5712, is: 2160)
  checkPixels(5712, 4284, rotate: 90, is: 2160)
  checkPixels(4284, 5712, rotate: 270, is: 2880)
  checkPixels(5712, 4284, rotate: 180, is: 2880)
  checkPixels(8000, 2000, is: 3840)
  checkPixels(800, 600, is: 800)
}
