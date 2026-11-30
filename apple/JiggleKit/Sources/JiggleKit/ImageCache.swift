import CoreGraphics
import Foundation
import ImageIO

/// Renditions as images ready to draw: fetched through the blob store,
/// decoded at the size they're shown, and kept in memory, so the grid
/// scrolls back without decoding the same image twice.
@MainActor
public final class ImageCache {
  private unowned let library: Library
  private let images = NSCache<NSString, CGImage>()
  private var loading: [String: Task<CGImage?, Never>] = [:]

  init(library: Library) {
    self.library = library
    // A limit in bytes, not images: a grid tile is a few hundred KB
    // decoded, but a full-screen image is ten megabytes or more.
    images.totalCostLimit = 256 * 1024 * 1024
  }

  /// The image if it's decoded already, to draw without waiting.
  public func cached(_ rendition: Rendition, maxPixels: Int) -> CGImage? {
    images.object(forKey: key(rendition.blobId, maxPixels))
  }

  /// The image, fetched and decoded if need be, at most `maxPixels` on a
  /// side.  Nil when it can't be had, such as offline with nothing kept.
  /// Asking twice for one image while it's coming waits once.
  public func image(_ rendition: Rendition, maxPixels: Int) async -> CGImage? {
    let k = key(rendition.blobId, maxPixels)
    if let image = images.object(forKey: k) { return image }
    if let task = loading[k as String] { return await task.value }
    let task = Task<CGImage?, Never> { [library] in
      guard let url = try? await library.file(for: rendition) else { return nil }
      return await Self.decode(url, maxPixels: maxPixels)
    }
    loading[k as String] = task
    let image = await task.value
    loading[k as String] = nil
    if let image { images.setObject(image, forKey: k, cost: image.bytesPerRow * image.height) }
    return image
  }

  private func key(_ blobId: String, _ maxPixels: Int) -> NSString {
    "\(blobId)@\(maxPixels)" as NSString
  }

  /// Decodes an image file scaled down to fit `maxPixels`, off the main
  /// actor.
  private nonisolated static func decode(_ url: URL, maxPixels: Int) async -> CGImage? {
    await Task.detached(priority: .userInitiated) {
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      ]
      return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }.value
  }
}
