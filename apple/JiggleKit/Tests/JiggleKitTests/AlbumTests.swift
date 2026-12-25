import Foundation
import JinxJSON
import JinxStore
import Testing
@testable import JiggleKit

// album makes an Album as the mirror would hold it.
func album(_ id: String, _ title: String, created: String? = nil, cover: String? = nil, photos: [String] = []) -> Album {
  var v: [String: JSONValue] = [
    "slug": .string(id), "title": .string(title),
    "photoIds": .array(photos.map { .string($0) }),
  ]
  if let created { v["created"] = .string(created) }
  if let cover { v["coverPhotoId"] = .string(cover) }
  return Album(key: LocalKey(0), id: id, value: .object(v))!
}

// library makes the photos an album test needs, by id, each with the
// visibility its id begins with: "pub", "unl", "prv", or "pnd".
func library(_ ids: [String]) -> [String: Photo] {
  let visibility = ["pub": "public", "unl": "unlisted", "prv": "private", "pnd": "pending"]
  return Dictionary(uniqueKeysWithValues: ids.map { ($0, photo($0, visibility: visibility[String($0.prefix(3))]!)) })
}

// checkAlbumList checks which albums are listed, and in what order.
func checkAlbumList(_ albums: [Album], photos: [String: Photo], is expected: [String], sourceLocation: SourceLocation = #_sourceLocation) {
  #expect(Library.albumList(of: albums, photos: photos).map(\.id) == expected, sourceLocation: sourceLocation)
}

// checkAlbumPhotos checks which of an album's photos it shows, in order.
func checkAlbumPhotos(_ album: Album, photos: [String: Photo], is expected: [String], sourceLocation: SourceLocation = #_sourceLocation) {
  #expect(Library.photos(of: album, in: photos).map(\.id) == expected, sourceLocation: sourceLocation)
}

@Test func albumOrder() {
  let photos = library(["pub1"])
  checkAlbumList([
    album("old", "Old", created: "2024-01-01T00:00:00Z", photos: ["pub1"]),
    album("undated-b", "beta", photos: ["pub1"]),
    album("new", "New", created: "2026-01-01T00:00:00Z", photos: ["pub1"]),
    album("undated-a", "Alpha", photos: ["pub1"]),
    album("offset", "Offset", created: "2025-06-01T00:00:00-05:00", photos: ["pub1"]),
  ], photos: photos, is: ["new", "offset", "old", "undated-a", "undated-b"])
}

@Test func albumsListed() {
  let photos = library(["pub1", "unl1", "prv1", "pnd1"])
  checkAlbumList([
    album("public", "A", photos: ["prv1", "pub1"]),
    album("unlisted", "B", photos: ["unl1"]),
    album("private", "C", photos: ["prv1", "pnd1"]),
    album("missing", "D", photos: ["gone"]),
    album("empty", "E"),
  ], photos: photos, is: ["public"])
}

@Test func albumPhotos() {
  let photos = library(["pub1", "pub2", "unl1", "prv1", "pnd1"])
  checkAlbumPhotos(album("a", "A", photos: ["pub2", "prv1", "unl1", "pnd1", "gone", "pub1"]),
                   photos: photos, is: ["pub2", "unl1", "pub1"])
}

// checkAlbumsWith checks which albums a photo is said to be in, in order.
func checkAlbumsWith(_ photo: Photo, _ albums: [Album], is expected: [String], sourceLocation: SourceLocation = #_sourceLocation) {
  #expect(Library.albums(with: photo, in: albums).map(\.id) == expected, sourceLocation: sourceLocation)
}

@Test func albumsWithPhoto() {
  checkAlbumsWith(photo("p"), [
    album("old", "Old", created: "2024-01-01T00:00:00Z", photos: ["q", "p"]),
    album("without", "Without", created: "2025-01-01T00:00:00Z", photos: ["q"]),
    album("new", "New", created: "2026-01-01T00:00:00Z", photos: ["p"]),
  ], is: ["new", "old"])
}
