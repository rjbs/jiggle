import Foundation
import Jinx
import JinxJSON
import JinxStore
import JinxWire
import Observation

public let jiggleCapability = "https://semiotic.systems/jmap/jiggle"

public enum LibraryError: Error, LocalizedError {
  case noAccount

  public var errorDescription: String? {
    switch self {
    case .noAccount: "The server has no Jiggle account."
    }
  }
}

/// The photo library: a Jinx mirror of the server's Photos and Albums,
/// kept in sync in the background, with an in-memory index of all of them
/// for the views.  Nothing here changes the library.
///
/// The index is built once from the store after the first sync, then kept
/// current from Jinx's change stream, so a sync that changes three photos
/// costs three decodes, not twelve thousand.
@MainActor @Observable
public final class Library {
  public enum Phase: Equatable, Sendable {
    /// The first sync, with how many photos have arrived so far.
    case syncing(fetched: Int, total: Int?)
    case ready
    case failed(String)
  }

  public private(set) var phase: Phase = .syncing(fetched: 0, total: nil)
  public private(set) var photos: [String: Photo] = [:]
  public private(set) var albums: [String: Album] = [:]
  /// The public photos, newest first by when they were added.
  public private(set) var stack: [Photo] = []
  /// The albums the site lists, in its order; see `albumList(of:photos:)`.
  public private(set) var albumList: [Album] = []
  /// The last sync failure, if the most recent sync failed.
  public private(set) var syncFailure: String?

  @ObservationIgnored let engine: SyncEngine<GRDBSyncStore>
  @ObservationIgnored let blobs: BlobStore<GRDBSyncStore>
  /// The server, for the calls made outside the mirror: importing.
  @ObservationIgnored let transport: JMAPClient
  @ObservationIgnored let accountId: String
  @ObservationIgnored var session: Session?
  /// The grid's images, every one kept on the device.
  public let thumbnails: Thumbnails
  /// Renditions decoded for drawing.
  @ObservationIgnored public private(set) var images: ImageCache!
  @ObservationIgnored private var ids: [LocalKey: String] = [:]
  @ObservationIgnored private var tasks: [Task<Void, Never>] = []

  init(engine: SyncEngine<GRDBSyncStore>, blobs: BlobStore<GRDBSyncStore>, transport: JMAPClient, accountId: String, directory: URL) {
    self.engine = engine
    self.blobs = blobs
    self.transport = transport
    self.accountId = accountId
    self.thumbnails = Thumbnails(blobs: blobs, file: directory.appending(path: "thumbnails.json"))
    self.images = ImageCache(library: self)
  }

  /// Opens the library for the server at `server`, keeping its mirror and
  /// its renditions under `directory`.
  ///
  /// The server names the account, and the name is remembered in
  /// `directory`, so once a library has been opened it opens again with
  /// the server unreachable.  Only a first open needs the server.
  public static func open(server: URL, directory: URL) async throws -> Library {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 15
    let transport = JMAPClient(
      sessionUrl: server.appending(path: ".well-known/jmap"),
      authenticator: NoAuthentication(),
      urlSession: URLSession(configuration: config)
    )
    let accountId = try await account(from: transport, rememberedIn: directory.appending(path: "account"))
    try? Data(server.absoluteString.utf8).write(to: directory.appending(path: "server"))
    let store = try GRDBSyncStore(path: directory.appending(path: "library.sqlite").path)
    let engine = try SyncEngine(
      configuration: SyncConfiguration(
        accountId: accountId,
        types: [
          // Renditions' blob ids are inside `renditions`, where Jinx
          // doesn't look for them, but they're digests of their bytes, so
          // a rendition made again is a new blob, never a changed one.
          TypeDescriptor(name: "Photo", capability: jiggleCapability, blobProperties: ["blobId"]),
          TypeDescriptor(name: "Album", capability: jiggleCapability, syncAfter: ["Photo"]),
        ]
      ),
      transport: transport,
      store: store
    )
    // The grid's images are pinned, and don't count against the limit,
    // which is for the larger renditions, fetched as they're looked at.
    let blobs = await engine.makeBlobStore(.init(
      directory: directory.appending(path: "renditions"),
      cacheLimit: 1024 * 1024 * 1024
    ))
    return Library(engine: engine, blobs: blobs, transport: transport, accountId: accountId, directory: directory)
  }

  private static func account(from transport: JMAPClient, rememberedIn file: URL) async throws -> String {
    do {
      let session = try await transport.fetchSession()
      guard let id = session.primaryAccountId(for: jiggleCapability) else { throw LibraryError.noAccount }
      try Data(id.utf8).write(to: file)
      return id
    } catch {
      guard let saved = try? String(contentsOf: file, encoding: .utf8), !saved.isEmpty else { throw error }
      return saved
    }
  }

  /// Builds the index and keeps syncing until `stop`.  With a mirror from
  /// an earlier launch, the library is ready at once and syncs behind;
  /// otherwise the first sync comes first, with progress in `phase`.
  public func start() {
    let engine = engine
    tasks.append(Task { [weak self] in
      // A sync failure is recorded in the engine's status rather than
      // thrown from its run loop, so it's read from there.
      while !Task.isCancelled {
        if let status = try? await engine.currentStatus() {
          self?.syncFailure = status.lastFailure
        }
        try? await Task.sleep(for: .seconds(2))
      }
    })
    tasks.append(Task { [weak self] in
      if (try? await engine.serverState(of: "Photo")) == nil {
        await self?.firstSync()
      }
      do {
        try await self?.loadAll()
      } catch {
        self?.phase = .failed(error.localizedDescription)
        return
      }
      await self?.run()
    })
  }

  /// Syncs an empty mirror, with progress in `phase`.  A first sync that
  /// fails leaves whatever arrived, and the run loop keeps retrying.
  private func firstSync() async {
    let engine = engine
    let progress = Task { [weak self] in
      while !Task.isCancelled {
        if let status = try? await engine.currentStatus(), let p = status.initialSync["Photo"] {
          self?.phase = .syncing(fetched: p.fetched, total: p.total)
        }
        try? await Task.sleep(for: .milliseconds(250))
      }
    }
    do {
      try await engine.sync()
    } catch {
      syncFailure = error.localizedDescription
    }
    progress.cancel()
    await progress.value
  }

  /// Follows changes into the index and runs the sync loop.  Subscribing
  /// only after loadAll skips the change sets loadAll has already read;
  /// nothing else writes before the views appear.
  private func run() async {
    let engine = engine
    let stream = await engine.changes()
    tasks.append(Task { [weak self] in
      for await changeSet in stream {
        try? await self?.apply(changeSet)
      }
    })
    phase = .ready
    await engine.run(pollInterval: .seconds(60))
  }

  public func stop() {
    tasks.forEach { $0.cancel() }
    tasks = []
    thumbnails.stop()
  }

  /// Asks for a sync now, as after the app comes to the foreground.
  public func syncNow() {
    Task { await engine.requestSync() }
  }

  // MARK: - Renditions

  /// A rendition as a local file, downloading it if it isn't here.  The
  /// grid's rendition is pinned as it comes, as the thumbnails would pin
  /// it anyway; any other is cached.
  func file(for rendition: Rendition) async throws -> URL {
    let keep = thumbnails.wants(rendition.blobId)
    // Asking for a download of what's here would do, but it goes through
    // the record of every blob, to see whether the cache is over its limit,
    // and that's too slow to do for each tile.
    if !keep || thumbnails.has(rendition.blobId), let here = try await blobs.url(for: rendition.blobId) {
      return here
    }
    let url = try await blobs.download(rendition.blobId, contentType: "image/webp", pin: keep)
    if keep { thumbnails.noteFetched(rendition.blobId) }
    return url
  }

  /// Starts fetching a rendition into the cache, if it isn't here, so
  /// it's ready when it's looked at.
  public func prefetch(_ rendition: Rendition) {
    Task { _ = try? await file(for: rendition) }
  }

  // MARK: - Index

  private func loadAll() async throws {
    var photos: [String: Photo] = [:]
    var albums: [String: Album] = [:]
    for object in try await engine.objects(type: "Photo") {
      if let p = Photo(object) { photos[p.id] = p; ids[p.key] = p.id }
    }
    for object in try await engine.objects(type: "Album") {
      if let a = Album(object) { albums[a.id] = a; ids[a.key] = a.id }
    }
    self.photos = photos
    self.albums = albums
    reindex()
  }

  private func apply(_ changeSet: ChangeSet) async throws {
    for (type, changes) in changeSet.types {
      let keys = changes.created + changes.updated
      let objects = keys.isEmpty ? [] : try await engine.objects(keys: keys)
      switch type {
      case "Photo":
        for o in objects { if let p = Photo(o) { photos[p.id] = p; ids[p.key] = p.id } }
        for k in changes.destroyed { if let id = ids.removeValue(forKey: k) { photos[id] = nil } }
      case "Album":
        for o in objects { if let a = Album(o) { albums[a.id] = a; ids[a.key] = a.id } }
        for k in changes.destroyed { if let id = ids.removeValue(forKey: k) { albums[id] = nil } }
      default:
        break
      }
    }
    if !changeSet.types.isEmpty { reindex() }
  }

  /// Rebuilds what's made from the photos and albums together: the stack,
  /// the album list, and so which grid images are kept.  Those are the
  /// stack's, then those of the unlisted photos in listed albums, which
  /// only an album shows.
  private func reindex() {
    stack = Self.stack(of: photos.values)
    albumList = Self.albumList(of: albums.values, photos: photos)
    var kept = stack
    var seen = Set(stack.map(\.id))
    for album in albumList {
      for photo in photos(of: album) where seen.insert(photo.id).inserted {
        kept.append(photo)
      }
    }
    thumbnails.reconcile(kept)
  }

  /// The photos that match a search: those in the stack whose title,
  /// description, or tags hold every word of `query`, ignoring case and
  /// accents, newest first.  The site searches only the photos it lists,
  /// so an unlisted photo isn't found.
  public func search(_ query: String) -> [Photo] {
    Self.search(query, in: stack)
  }

  nonisolated static func search(_ query: String, in photos: [Photo]) -> [Photo] {
    let words = foldForSearch(query).split(whereSeparator: \.isWhitespace)
    if words.isEmpty { return [] }
    return photos.filter { photo in words.allSatisfy { photo.searchText.contains($0) } }
  }

  /// An album's photos, in its order: those the site publishes, public
  /// and unlisted, as the site's album page shows them.
  public func photos(of album: Album) -> [Photo] {
    Self.photos(of: album, in: photos)
  }

  /// The photo that stands for an album: its cover, if that's one of the
  /// photos it shows, else its first.
  public func cover(of album: Album) -> Photo? {
    let shown = photos(of: album)
    return shown.first { $0.id == album.coverPhotoId } ?? shown.first
  }

  nonisolated static func photos(of album: Album, in photos: [String: Photo]) -> [Photo] {
    album.photoIds.compactMap { photos[$0] }.filter(\.isPublished)
  }

  /// The albums a photo is in, in the site's order, as the site's page for
  /// the photo names them.
  public func albums(with photo: Photo) -> [Album] {
    Self.albums(with: photo, in: albums.values)
  }

  nonisolated static func albums(with photo: Photo, in albums: some Sequence<Album>) -> [Album] {
    inSiteOrder(albums.filter { $0.photoIds.contains(photo.id) })
  }

  /// The albums the site lists, in its order: each with a public photo.
  nonisolated static func albumList(of albums: some Sequence<Album>, photos: [String: Photo]) -> [Album] {
    inSiteOrder(albums.filter { album in album.photoIds.contains { photos[$0]?.isPublic == true } })
  }

  /// Albums newest first by when they were made, those with no date last,
  /// by title.
  nonisolated private static func inSiteOrder(_ albums: [Album]) -> [Album] {
    albums.sorted { a, b in
      if (a.created == nil) != (b.created == nil) { return a.created != nil }
      if let x = a.created, let y = b.created, x != y { return x > y }
      // As the site does: titles case-folded, compared by code point.
      return a.title.folding(options: .caseInsensitive, locale: nil) < b.title.folding(options: .caseInsensitive, locale: nil)
    }
  }

  /// The public photos among `photos`, newest first by when they were
  /// added.  Photos added together, as by one `ingest`, come out in order
  /// of id, so the order is the same every time.
  nonisolated static func stack(of photos: some Sequence<Photo>) -> [Photo] {
    photos.filter(\.isPublic).sorted { a, b in
      if a.added != b.added { return (a.added ?? .distantPast) > (b.added ?? .distantPast) }
      return a.id < b.id
    }
  }
}
