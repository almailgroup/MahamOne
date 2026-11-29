import MahamKit
import UIKit

/// Pictures kept as attachments (employee photos, item pictures): the copy
/// on this iPhone, else downloaded from the cloud once and kept while the
/// app runs (`attachmentContent`).
@MainActor
enum AttachmentImages {
  private static var cache: [String: UIImage] = [:]

  /// The picture on this iPhone, at once (nil while it is only in the cloud).
  static func local(_ file: JSONValue?) -> UIImage? {
    guard let file else { return nil }
    if let cached = cache[key(file)] { return cached }
    guard let url = file.text("dataUrl"), let content = CloudFiles.decode(dataURL: url) else { return nil }
    return UIImage(data: content.data)
  }

  /// The picture, downloaded when it is only in the cloud.
  static func load(_ model: AppModel, id: String?) async -> UIImage? {
    guard let id, let file = model.one.record(.attachments, id) else { return nil }
    if let here = local(file) { return here }
    guard let content = try? await model.one.fileContent(file), let image = UIImage(data: content.data) else {
      return nil
    }
    cache[key(file)] = image
    return image
  }

  private static func key(_ file: JSONValue) -> String { "\(file.rid)-\(file.str("contentHash"))" }
}
