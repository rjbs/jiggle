import Foundation
import Jinx
import JinxJSON
import JinxStore

// The Jiggle object types, as doc/types.md defines them, decoded from the
// JSON that Jinx mirrors.  Only what the app uses is decoded.  An object
// that fails to decode is left out rather than shown half-formed; the
// server makes every required property present.

/// A photo or a video.
public struct Photo: Identifiable, Hashable, Sendable {
  public enum Kind: String, Sendable {
    case photo
    case video
  }

  public var key: LocalKey
  public var id: String
  public var kind: Kind
  public var title: String
  /// `public`, `unlisted`, `private`, or `pending`.
  public var visibility: String
  /// The time on the clock when it was taken, as the server has it, with
  /// a UTC offset only if one is known.  Nil if nothing says.
  public var taken: String?
  /// When it was added to the library.
  public var added: Date?
  /// The original.  Nil for a photo whose first import isn't done.
  public var blobId: String?
  /// Its renditions, by name, like `h480.webp`.
  public var renditions: [String: Rendition]

  public var isPublic: Bool { visibility == "public" }

  public init?(_ object: SyncedObject) {
    self.init(key: object.key, id: object.id, value: object.value)
  }

  public init?(key: LocalKey, id: String?, value v: JSONValue) {
    guard let id,
          let kind = v["type"]?.stringValue.flatMap(Kind.init(rawValue:)),
          let visibility = v["visibility"]?.stringValue else { return nil }
    self.key = key
    self.id = id
    self.kind = kind
    self.title = v["title"]?.stringValue ?? ""
    self.visibility = visibility
    self.taken = v["taken"]?.stringValue
    self.added = v["added"]?.stringValue.flatMap(parseDate)
    self.blobId = v["blobId"]?.stringValue
    self.renditions = (v["renditions"]?.objectValue ?? [:]).compactMapValues(Rendition.init)
  }
}

/// An image or video made from a photo's original.  Its size is as it's
/// shown: a photo's renditions are already turned upright.
public struct Rendition: Hashable, Sendable {
  public var blobId: String
  public var width: Int
  public var height: Int
  /// Bytes.
  public var size: Int

  init?(_ v: JSONValue) {
    guard let blobId = v["blobId"]?.stringValue,
          let width = v["width"]?.intValue,
          let height = v["height"]?.intValue else { return nil }
    self.blobId = blobId
    self.width = width
    self.height = height
    self.size = v["size"]?.intValue ?? 0
  }
}

/// An ordered list of photos.
public struct Album: Identifiable, Hashable, Sendable {
  public var key: LocalKey
  public var id: String
  public var slug: String
  public var title: String
  /// The photo that stands for the album; if nil, its first.
  public var coverPhotoId: String?
  public var photoIds: [String]

  public init?(_ object: SyncedObject) {
    self.init(key: object.key, id: object.id, value: object.value)
  }

  public init?(key: LocalKey, id: String?, value v: JSONValue) {
    guard let id,
          let slug = v["slug"]?.stringValue,
          let title = v["title"]?.stringValue else { return nil }
    self.key = key
    self.id = id
    self.slug = slug
    self.title = title
    self.coverPhotoId = v["coverPhotoId"]?.stringValue
    self.photoIds = v["photoIds"]?.arrayValue?.compactMap(\.stringValue) ?? []
  }
}

/// Reads a time as the server writes one that's set by the server, like
/// `added`: RFC 3339, with a UTC offset.
func parseDate(_ s: String) -> Date? {
  try? Date(s, strategy: .iso8601)
}
