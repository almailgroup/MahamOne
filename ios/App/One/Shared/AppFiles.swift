import MahamKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

extension AppModel {
  /// Opens an attachment in the iPhone's own viewer, where it can be shared,
  /// printed or saved (the web's `openStoredAttachment`): its content on this
  /// iPhone, or downloaded from the cloud now.
  func openFile(_ attachment: JSONValue) {
    guard openingFile == nil else { return }
    let id = attachment.rid
    openingFile = id
    Task { @MainActor in
      defer { openingFile = nil }
      do {
        let content = try await one.fileContent(attachment)
        let key = attachment["contentHash"]?.string ?? id
        let url = try AppFiles.write(content.data, name: attachment.str("name"), type: content.type, key: key)
        FileViewer.show(url)
      } catch {
        toast = Toast(kind: .error, message: AppFiles.message(error))
      }
    }
  }
}

/// The iPhone's file viewer (Quick Look), over whatever is on screen, dialogs
/// included: share, print, save to Files and mark up from there.
@MainActor
enum FileViewer {
  /// The viewer's list of one file (Quick Look holds its data source weakly).
  private static var source: Source?

  static func show(_ url: URL) {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    guard let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first,
      var top = window.rootViewController
    else { return }
    while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
    let source = Source(url: url)
    self.source = source
    let controller = QLPreviewController()
    controller.dataSource = source
    top.present(controller, animated: true)
  }

  private final class Source: NSObject, QLPreviewControllerDataSource {
    let url: URL
    init(url: URL) { self.url = url }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
      url as NSURL
    }
  }
}

/// Files opened on this iPhone: kept in the caches, by content, under their own names.
enum AppFiles {
  /// Where they are kept.
  private static var root: URL {
    let caches =
      FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return caches.appendingPathComponent("Maham/files", isDirectory: true)
  }

  static func write(_ data: Data, name: String, type: String, key: String) throws -> URL {
    let safeKey = key.filter { $0.isLetter || $0.isNumber || $0 == "-" }
    let folder = root.appendingPathComponent(safeKey.isEmpty ? "file" : safeKey, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(fileName(name, type: type))
    // Payslips, papers and cost sheets among them: unreadable while the iPhone is locked.
    try data.write(to: url, options: [.atomic, .completeFileProtection])
    return url
  }

  /// Every file opened or made here goes: on a switch of company, on leaving
  /// one, and when the role no longer sees People. The website keeps none (it
  /// opens them from short-lived links), so a payslip opened as an accountant
  /// must not outlast the role that could open it.
  static func clear() {
    try? FileManager.default.removeItem(at: root)
  }

  /// The name to show: without slashes, with the extension of its type when it has none.
  static func fileName(_ name: String, type: String) -> String {
    var base = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    if base.isEmpty { base = t("File") }
    if (base as NSString).pathExtension.isEmpty, let ext = UTType(mimeType: type)?.preferredFilenameExtension {
      base += ".\(ext)"
    }
    return base
  }

  /// Why a file didn't open, in the reader's language.
  static func message(_ error: Error) -> String {
    if let failure = error as? WriteFailure { return t(failure.message, failure.vars) }
    if let cloud = error as? CloudError {
      switch cloud.code {
      case .offline: return t("No connection. Check your internet and try again.")
      case .auth: return t("Your session has ended. Sign in again to sync.")
      case .permission: return t("This file is not available.")
      default: return t("Could not open the file.")
      }
    }
    return t("Could not open the file.")
  }
}

/// An attached file in a list: its name and size; opens in the iPhone's viewer.
struct AttachmentRow: View {
  let file: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    Button {
      Haptics.play(.tap)
      model.openFile(file)
    } label: {
      HStack(spacing: 12) {
        IconView(icon, size: 16).foregroundStyle(palette.slate(400))
        VStack(alignment: .leading, spacing: 2) {
          Text(file.text("name") ?? t("File"))
            .font(.web(14, .medium))
            .foregroundStyle(palette.slate(900))
            .lineLimit(1)
          if !size.isEmpty {
            Text(size).font(.web(12, tabular: true)).foregroundStyle(palette.slate(500))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if model.openingFile == file.rid {
          ProgressView().controlSize(.small)
        } else {
          IconView(.externalLink, size: 14).foregroundStyle(palette.slate(400))
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
    .accessibilityLabel(Text(t("Open {name}", ["name": file.str("name")])))
  }

  private var icon: Icon {
    let type = file.str("type")
    if type.hasPrefix("image/") { return .imageIcon }
    if type == "application/pdf" { return .fileText }
    return .paperclip
  }

  private var size: String {
    let bytes = file.num("size")
    guard bytes > 0 else { return "" }
    return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
  }
}

/// A list or report as the web exports it (`downloadCsv(name, headers, rows)`):
/// shared from the iPhone (save to Files, Mail, …) instead of downloaded.
struct CsvExport {
  /// The file's name, without ".csv" if wanted (made safe like the web's).
  let name: String
  let headers: [String]
  let rows: [[CsvValue]]

  /// `${base}-${today()}`, as most of the web's exports are named.
  static func dated(_ base: String) -> String { "\(base)-\(ISODates.today())" }

  @MainActor
  static func share(_ export: CsvExport) {
    let name = FileNames.downloadName(export.name.hasSuffix(".csv") ? export.name : "\(export.name).csv")
    let data = Csv.fileData(headers: export.headers, rows: export.rows)
    do {
      let url = try AppFiles.write(data, name: name, type: "text/csv", key: "export-\(UUID().uuidString)")
      Presenter.share(url, text: "") { _ in }
    } catch {
      AppModel.shared.toast = Toast(kind: .error, message: t("Something went wrong."))
    }
  }
}
