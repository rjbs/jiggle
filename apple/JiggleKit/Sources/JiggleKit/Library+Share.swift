import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ShareError: Error, LocalizedError {
  case unavailable

  public var errorDescription: String? {
    switch self {
    case .unavailable: "The photo couldn't be fetched from the server."
    }
  }
}

extension Library {
  /// Writes a photo's largest rendition as a JPEG, for giving to another
  /// app, and returns the file.  It's made from the rendition, not the
  /// original, because it holds nothing but the picture: no location, and
  /// no other metadata.
  public func shareableFile(for photo: Photo) async throws -> URL {
    guard let rendition = photo.largestImage,
          let image = await images.image(rendition, maxPixels: max(rendition.width, rendition.height)) else {
      throw ShareError.unavailable
    }
    return try await Self.writeJPEG(image, named: photo.displayTitle)
  }

  private nonisolated static func writeJPEG(_ image: CGImage, named name: String) async throws -> URL {
    try await Task.detached {
      let directory = FileManager.default.temporaryDirectory.appending(path: "Shared/\(UUID().uuidString)")
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let safe = name.map { "/:\\".contains($0) ? "-" : String($0) }.joined()
      let file = directory.appending(path: "\(safe.prefix(80)).jpg")
      guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
      }
      CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
      guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
      return file
    }.value
  }
}

extension Photo {
  /// The largest still image made for the site, or for a video, its
  /// poster.
  public var largestImage: Rendition? {
    renditions["2048.webp"] ?? renditions["1024.webp"] ?? renditions[Thumbnails.rendition]
  }
}
