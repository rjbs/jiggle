#if os(iOS)
import JiggleKit
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Photos and videos from this iPhone's photo library, sent to the server
/// one at a time and imported there, pending, as `jiggle ingest` would.
/// Once the server has imported one, it can be deleted from the iPhone.
///
/// The library view owns this, not the sheet that shows it, so sending
/// goes on with the sheet closed.
@MainActor @Observable
final class Uploader {
  /// One photo or video from the photo library, and how far it has got.
  struct Item: Identifiable {
    /// The asset's local identifier in the photo library.
    let id: String
    var name: String
    var step: Step
  }

  enum Step: Equatable {
    case waiting
    case sending
    /// Asked of the server; how it went is the photo's, in the mirror.
    case sent(photoId: String)
    case failed(String)
  }

  /// What became of an item, with what the mirror says of its photo.
  enum Status: Equatable {
    case waiting
    case sending
    case importing
    case imported
    case failed(String)
  }

  private(set) var items: [Item] = []
  /// Why the photo library can't be read, if it can't.
  private(set) var accessProblem: String?
  @ObservationIgnored private let library: Library
  @ObservationIgnored private var running = false

  init(library: Library) {
    self.library = library
  }

  func status(of item: Item) -> Status {
    switch item.step {
    case .waiting: return .waiting
    case .sending: return .sending
    case .failed(let why): return .failed(why)
    case .sent(let photoId):
      guard let photo = library.photos[photoId] else { return .importing }
      if photo.isImported { return .imported }
      if let error = photo.importError { return .failed(error) }
      return .importing
    }
  }

  /// The items whose photos the server has imported, and which can be
  /// deleted from the iPhone.
  var deletable: [Item] {
    items.filter { status(of: $0) == .imported }
  }

  /// Adds photo library assets, by local identifier, and starts sending
  /// them.  One already listed isn't added again.
  func add(_ identifiers: [String]) {
    let known = Set(items.map(\.id))
    for id in identifiers where !known.contains(id) {
      items.append(Item(id: id, name: "…", step: .waiting))
    }
    if !running {
      running = true
      Task { await run() }
    }
  }

  /// Takes the waiting items in turn until none is left.  The system gives
  /// an app some minutes to finish what it's doing after it's sent to the
  /// background, which is asked for here.
  private func run() async {
    let background = UIApplication.shared.beginBackgroundTask(withName: "Sending photos")
    defer {
      running = false
      UIApplication.shared.endBackgroundTask(background)
    }
    guard await authorize() else { return }
    while let i = items.firstIndex(where: { $0.step == .waiting }) {
      items[i].step = .sending
      let id = items[i].id
      let step: Step
      do {
        step = try await send(id)
      } catch {
        step = .failed(error.localizedDescription)
      }
      if let j = items.firstIndex(where: { $0.id == id }) { items[j].step = step }
    }
  }

  private func authorize() async -> Bool {
    let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    switch status {
    case .authorized:
      accessProblem = nil
      return true
    case .limited:
      accessProblem = "Jiggle can see only some of your photos.  Those it can't see won't be sent; allow access to all photos in Settings to send any of them."
      return true
    default:
      accessProblem = "Jiggle isn't allowed to read your photo library.  Allow it in Settings to send photos."
      for i in items.indices where items[i].step == .waiting || items[i].step == .sending {
        items[i].step = .failed("No access to the photo library")
      }
      return false
    }
  }

  /// Sends one asset's original, as it was taken: not as edited in Photos,
  /// and not converted, so an iPhone's HEIC goes as HEIC.
  private func send(_ id: String) async throws -> Step {
    let dir = FileManager.default.temporaryDirectory.appending(path: "upload-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let exported: Exported
    switch try await Self.export(id, into: dir) {
    case .success(let e): exported = e
    case .failure(let why): return .failed(why.message)
    }
    if let i = items.firstIndex(where: { $0.id == id }) { items[i].name = exported.name }

    switch try await library.importFile(at: exported.file, name: exported.name, modified: exported.created, contentType: exported.contentType) {
    case .importing(let photoId), .alreadyInLibrary(let photoId):
      return .sent(photoId: photoId)
    }
  }

  /// An asset's original, written to a file to send.
  struct Exported: Sendable {
    var file: URL
    var name: String
    var contentType: String
    var created: Date?
  }

  struct ExportFailure: Error {
    var message: String
  }

  /// Writes an asset's original to a file in `dir`, fetching it from iCloud
  /// if the iPhone keeps only a smaller copy.
  ///
  /// This and `delete` are nonisolated because PhotoKit calls back on its
  /// own queues: a closure made on the main actor traps when it runs there.
  /// PhotoKit's objects aren't Sendable either, so all of the work with
  /// them is done here, and only plain values come back.
  private nonisolated static func export(_ id: String, into dir: URL) async throws -> Result<Exported, ExportFailure> {
    guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
      return .failure(ExportFailure(message: "Not in the photo library, or not visible to Jiggle"))
    }
    let resources = PHAssetResource.assetResources(for: asset)
    guard let original = resources.first(where: { $0.type == .photo || $0.type == .video }) ?? resources.first else {
      return .failure(ExportFailure(message: "No original to send"))
    }
    let file = dir.appending(path: original.originalFilename)
    let options = PHAssetResourceRequestOptions()
    options.isNetworkAccessAllowed = true
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      PHAssetResourceManager.default().writeData(for: original, toFile: file, options: options) { error in
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
      }
    }
    return .success(Exported(
      file: file,
      name: original.originalFilename,
      contentType: UTType(original.uniformTypeIdentifier)?.preferredMIMEType ?? "application/octet-stream",
      created: asset.creationDate
    ))
  }

  /// Deletes from the photo library what the server has imported.  The
  /// system asks first, and keeps them in Recently Deleted for 30 days.
  func deleteImported() async throws {
    let doomed = deletable.map(\.id)
    guard !doomed.isEmpty else { return }
    try await Self.delete(doomed)
    items.removeAll { doomed.contains($0.id) }
  }

  private nonisolated static func delete(_ identifiers: [String]) async throws {
    try await PHPhotoLibrary.shared().performChanges {
      PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil))
    }
  }

  /// Forgets the items that are done, imported or failed.
  func clearFinished() {
    items.removeAll { item in
      switch status(of: item) {
      case .imported, .failed: true
      default: false
      }
    }
  }
}
#endif
