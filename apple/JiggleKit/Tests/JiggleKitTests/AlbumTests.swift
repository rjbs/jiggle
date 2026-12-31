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
func checkAlbumList(_ albums: [Album], photos: [String: Photo], is expected: [String], showsPrivate: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) {
  let found = showsPrivate
    ? Library.albumList(of: albums, photos: photos, showsPrivate: true)
    : Library.albumList(of: albums, photos: photos)
  #expect(found.map(\.id) == expected, sourceLocation: sourceLocation)
}

// checkAlbumPhotos checks which of an album's photos it shows, in order.
func checkAlbumPhotos(_ album: Album, photos: [String: Photo], is expected: [String], showsPrivate: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) {
  let found = showsPrivate
    ? Library.photos(of: album, in: photos, showsPrivate: true)
    : Library.photos(of: album, in: photos)
  #expect(found.map(\.id) == expected, sourceLocation: sourceLocation)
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

// GH#46: "Show private photos". The setting adds the library's private
// photos to the stack, the albums, and the search.  An unlisted photo is not
// a private one, and the setting changes nothing about it.

@Test func privatePhotosInTheStack() {
  let photos = library(["pub1", "unl1", "prv1", "pnd1"])

  checkStack(Array(photos.values), is: ["pub1"])
  checkStack(Array(photos.values), is: ["pub1", "prv1"], showsPrivate: true)
}

// checkStack checks which of some photos the stack holds, and in what order.
// It is declared in ModelTests; the same helper is used here.

@Test func privatePhotosInAlbums() {
  let photos = library(["pub1", "unl1", "prv1", "pnd1"])

  // The site lists an album only when it has a public photo.
  checkAlbumList([album("all-private", "All private", photos: ["prv1", "pnd1"])],
                 photos: photos, is: [])
  checkAlbumList([album("all-private", "All private", photos: ["prv1", "pnd1"])],
                 photos: photos, is: ["all-private"], showsPrivate: true)

  // An album with a public photo is listed either way, and the setting only
  // adds the private ones to what it shows.
  checkAlbumPhotos(album("a", "A", photos: ["pub1", "prv1", "unl1"]),
                   photos: photos, is: ["pub1", "unl1"])
  checkAlbumPhotos(album("a", "A", photos: ["pub1", "prv1", "unl1"]),
                   photos: photos, is: ["pub1", "prv1", "unl1"], showsPrivate: true)
}

@Test func unlistedPhotosAreUnaffected() {
  let photos = library(["unl1", "prv1"])
  // Unlisted is shown in its albums and not in the stack, with or without
  // the setting: it is not private.  The private one is, of course.
  checkStack(Array(photos.values), is: [])
  checkStack(Array(photos.values), is: ["prv1"], showsPrivate: true)
  checkAlbumPhotos(album("a", "A", photos: ["unl1", "prv1"]), photos: photos, is: ["unl1"])
  checkAlbumPhotos(album("a", "A", photos: ["unl1", "prv1"]), photos: photos,
                   is: ["unl1", "prv1"], showsPrivate: true)
}

@Test func aPrivatePhotoDoesNotComeAheadOfAPublicOne() {
  // Both added at the same moment, as one `ingest` would: the order of id
  // decides, and a private one never precedes a public one at the same time.
  let photos = library(["pub1", "prv1"])
  let all = [photos["pub1"]!, photos["prv1"]!]
  #expect(Library.stack(of: all, showsPrivate: true).map(\.id) == ["pub1", "prv1"])
}
