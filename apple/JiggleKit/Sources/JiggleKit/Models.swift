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
  /// Markdown.  May be empty.
  public var description: String
  /// The photo's tags, in order of name, as the site shows them.
  public var tags: [String]
  /// `public`, `unlisted`, `private`, or `pending`.
  public var visibility: String
  /// The time on the clock when it was taken, as the server has it, with
  /// a UTC offset only if one is known.  Nil if nothing says.
  public var taken: String?
  /// Where it was taken, if that's known.
  public var location: Location?
  /// When it was added to the library.
  public var added: Date?
  /// The original.  Nil for a photo whose first import isn't done.
  public var blobId: String?
  /// Facts about the original.
  public var original: Original?
  /// Why the photo's last import failed, if it did.
  public var importError: String?
  /// Whether an import of the photo is under way.
  public var isImporting: Bool
  /// Its renditions, by name, like `h480.webp`.
  public var renditions: [String: Rendition]
  /// Its title, description, and tags, folded for searching; see
  /// `Library.search(_:in:)`.  A tag is there as written and with its
  /// hyphens as spaces, so `high-st` is found by "high st".
  let searchText: String

  /// Whether the site lists the photo: on its home page, in its search,
  /// and so on.
  public var isPublic: Bool { visibility == "public" }
  /// Whether the server has the photo's original and has made its
  /// renditions: its first import is done, and no other is under way.
  public var isImported: Bool { blobId != nil && !isImporting && importError == nil }

  /// Whether the site has a page for the photo at all: an unlisted photo
  /// does, which only its albums link to.
  public var isPublished: Bool { visibility == "public" || visibility == "unlisted" }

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
    self.description = v["description"]?.stringValue ?? ""
    self.tags = (v["tags"]?.objectValue ?? [:]).filter { $0.value.boolValue == true }.keys.sorted()
    self.visibility = visibility
    self.taken = v["taken"]?.stringValue
    self.location = v["location"].flatMap(Location.init)
    self.added = v["added"]?.stringValue.flatMap(parseDate)
    self.blobId = v["blobId"]?.stringValue
    self.original = v["original"].flatMap(Original.init)
    let job = v["importJob"]?.objectValue
    self.importError = job?["error"]?.stringValue
    self.isImporting = job != nil && importError == nil
    self.renditions = (v["renditions"]?.objectValue ?? [:]).compactMapValues(Rendition.init)
    self.searchText = foldForSearch(([title, description] + tags + tags.map { $0.replacingOccurrences(of: "-", with: " ") }).joined(separator: "\n"))
  }
}

extension Photo {
  /// When the photo was taken, as the site writes it, like "6 January
  /// 2008, 19:36": the time on the clock there, whatever the offset.  Nil
  /// if nothing says.
  public var displayDate: String? {
    guard let taken, !taken.isEmpty else { return nil }
    guard let m = taken.prefixMatch(of: /(\d{4})-(\d\d)-(\d\d)T(\d\d:\d\d)/),
          let month = Int(m.2), Self.months.indices.contains(month - 1) else { return taken }
    return "\(Int(m.3)!) \(Self.months[month - 1]) \(Int(m.1)!), \(m.4)"
  }

  /// What the photo is called, as the site has it: its title, or, having
  /// none, when it was taken, or "Untitled".
  public var displayTitle: String {
    title.isEmpty ? displayDate ?? "Untitled" : title
  }

  private static let months = [
    "January", "February", "March", "April", "May", "June", "July",
    "August", "September", "October", "November", "December",
  ]
}

/// Where a photo was taken.
public struct Location: Hashable, Sendable {
  public var latitude: Double
  public var longitude: Double
  /// Whether the site is to keep it to itself.
  public var isPrivate: Bool

  init?(_ v: JSONValue) {
    guard let latitude = v["lat"]?.doubleValue,
          let longitude = v["lon"]?.doubleValue else { return nil }
    self.latitude = latitude
    self.longitude = longitude
    self.isPrivate = v["isPrivate"]?.boolValue ?? false
  }
}

/// Facts about a photo's original, any of which may be missing.
public struct Original: Hashable, Sendable {
  /// The name of the file it came from.
  public var name: String?
  /// Bytes.
  public var size: Int?
  /// Its size in pixels, upright.
  public var width: Int?
  public var height: Int?
  /// The length of a video, in seconds.
  public var duration: Double?

  init?(_ v: JSONValue) {
    guard v.objectValue != nil else { return nil }
    self.name = v["name"]?.stringValue
    self.size = v["size"]?.intValue
    self.width = v["width"]?.intValue
    self.height = v["height"]?.intValue
    self.duration = v["duration"]?.doubleValue
  }

  /// The length of a video as the site writes it: "0:42", or "1:02:03".
  public var displayDuration: String? {
    guard let duration else { return nil }
    let s = Int(duration + 0.5)
    let (h, m) = (s / 3600, s % 3600 / 60)
    let seconds = String(format: "%02d", s % 60)
    return h > 0 ? "\(h):\(String(format: "%02d", m)):\(seconds)" : "\(m):\(seconds)"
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
  /// Markdown.  May be empty.
  public var description: String
  /// When the album was made, if that's known.
  public var created: Date?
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
    self.description = v["description"]?.stringValue ?? ""
    self.created = v["created"]?.stringValue.flatMap(parseDate)
    self.coverPhotoId = v["coverPhotoId"]?.stringValue
    self.photoIds = v["photoIds"]?.arrayValue?.compactMap(\.stringValue) ?? []
  }
}

/// Text as it's compared in a search: without case or accents.
func foldForSearch(_ text: String) -> String {
  text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
}

/// Reads a time the server wrote, like `added` or an album's `created`, as
/// the site does: RFC 3339, perhaps with fractions of a second, which are
/// dropped, and with a UTC offset or `Z`, or neither, which is read as UTC.
/// Anything else, or a date that doesn't exist, is nil.
func parseDate(_ s: String) -> Date? {
  let pattern = /^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.\d+)?(Z|[+-]\d\d:\d\d)?$/
  guard let m = s.wholeMatch(of: pattern) else { return nil }
  let n = [m.1, m.2, m.3, m.4, m.5, m.6].map { Int($0)! }
  var utc = Calendar(identifier: .gregorian)
  utc.timeZone = TimeZone(identifier: "UTC")!
  let parts = DateComponents(year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4], second: n[5])
  guard let date = utc.date(from: parts),
        utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date) == parts else { return nil }
  guard let zone = m.7, zone != "Z" else { return date }
  let sign = zone.first == "-" ? -1.0 : 1.0
  let offset = Double(Int(zone.dropFirst().prefix(2))! * 3600 + Int(zone.suffix(2))! * 60)
  return date.addingTimeInterval(-sign * offset)
}
