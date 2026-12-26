import Foundation
import JinxWire

extension Library {
  /// Where a rendition can be played from as it's downloaded, which is how
  /// a video is played.  Nothing of it is kept.
  public func streamURL(for rendition: Rendition, contentType: String) async throws -> URL {
    let session = try await currentSession()
    guard let url = session.downloadUrl.expand([
      "accountId": accountId, "blobId": rendition.blobId, "name": "video.mp4", "type": contentType,
    ]) else { throw JMAPError.badSession("downloadUrl") }
    return url
  }
}

extension Photo {
  /// The video to play, if this is one.
  public var video: Rendition? { renditions["video.mp4"] }
}
