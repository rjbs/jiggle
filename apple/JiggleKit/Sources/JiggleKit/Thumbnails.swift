import Foundation
import Jinx
import JinxStore
import Observation

/// The grid's images, all of them kept on the device: every photo in the
/// stack has its `h480.webp` downloaded and pinned, newest first, so the
/// whole stack scrolls offline once they're here.  A photo that leaves the
/// stack has its image unpinned, not deleted: the cache may keep it until
/// it needs the room.
///
/// Which blobs this has pinned is kept in a file beside the mirror, so it
/// knows what to release across launches.
@MainActor @Observable
public final class Thumbnails {
  /// The rendition the grid draws.
  public nonisolated static let rendition = "h480.webp"

  /// How many of the wanted images are here, and how many are wanted.
  public private(set) var present = 0
  public private(set) var wanted = 0
  /// The last download failure, cleared by the next success.
  public private(set) var failure: String?

  @ObservationIgnored private let blobs: BlobStore<GRDBSyncStore>
  @ObservationIgnored private let file: URL
  /// Blob ids this has pinned, and so may have to release.
  @ObservationIgnored private var pinned: Set<String> = []
  /// The wanted blob ids, in the order they're fetched: the stack's.
  @ObservationIgnored private var queue: [String] = []
  @ObservationIgnored private var desired: Set<String> = []
  @ObservationIgnored private var workers: [Task<Void, Never>] = []
  @ObservationIgnored private var running = 0
  @ObservationIgnored private var next = 0
  @ObservationIgnored private var dirty = false

  /// How many downloads run at once.  The server allows four requests at
  /// a time in all, and the views' own fetches need one now and then.
  static let concurrency = 3

  init(blobs: BlobStore<GRDBSyncStore>, file: URL) {
    self.blobs = blobs
    self.file = file
    if let data = try? Data(contentsOf: file),
       let saved = try? JSONDecoder().decode([String].self, from: data) {
      pinned = Set(saved)
    }
  }

  /// Wants the images of exactly these photos, in this order: releases
  /// what's no longer wanted, and starts fetching what's missing.
  func reconcile(_ stack: [Photo]) {
    queue = stack.compactMap { $0.renditions[Self.rendition]?.blobId }
    desired = Set(queue)
    wanted = desired.count
    present = desired.intersection(pinned).count

    let released = pinned.subtracting(desired)
    if !released.isEmpty {
      pinned.subtract(released)
      save()
      Task { [blobs] in try? await blobs.unpin(Array(released)) }
    }

    next = 0
    if running == 0 { workers = [] }
    while running < Self.concurrency {
      running += 1
      workers.append(Task { [weak self] in await self?.work() })
    }
  }

  /// Takes wanted images from the queue and fetches each that isn't
  /// pinned already, until the queue is done; then the worker ends.  A
  /// failure is waited out and the image tried again.
  private func work() async {
    defer { running -= 1 }
    while !Task.isCancelled {
      guard let blobId = take() else { break }
      do {
        try await blobs.download(blobId, contentType: "image/webp", pin: true)
        failure = nil
        // The image may have stopped being wanted while it came, in
        // which case the pin just made is undone.
        if desired.contains(blobId) {
          if pinned.insert(blobId).inserted { present += 1; markDirty() }
        } else {
          try? await blobs.unpin([blobId])
        }
      } catch {
        if Task.isCancelled { break }
        failure = error.localizedDescription
        try? await Task.sleep(for: .seconds(30))
        next = min(next, queue.firstIndex(of: blobId) ?? next)
      }
    }
  }

  private func take() -> String? {
    while next < queue.count {
      let blobId = queue[next]
      next += 1
      if !pinned.contains(blobId) { return blobId }
    }
    return nil
  }

  /// Whether this blob is one of the images kept.
  func wants(_ blobId: String) -> Bool {
    desired.contains(blobId)
  }

  /// Whether this blob is here and pinned already.
  func has(_ blobId: String) -> Bool {
    pinned.contains(blobId)
  }

  /// Notes that an image has come in for a view, which pins it too, so
  /// the queue needn't fetch it again.
  func noteFetched(_ blobId: String) {
    guard desired.contains(blobId), pinned.insert(blobId).inserted else { return }
    present += 1
    markDirty()
  }

  func stop() {
    workers.forEach { $0.cancel() }
    workers = []
    if dirty { save() }
  }

  /// Saves the pinned set now and then, not after every image: thousands
  /// arrive in a first sync.
  private func markDirty() {
    guard !dirty else { return }
    dirty = true
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(5))
      self?.save()
    }
  }

  private func save() {
    dirty = false
    try? JSONEncoder().encode(pinned.sorted()).write(to: file)
  }
}
