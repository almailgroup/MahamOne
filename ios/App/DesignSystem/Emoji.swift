import SwiftUI
import UIKit

// Apple's emojis as the app's pictures: on rows, empty pages, search, the
// large buttons of a record and the "+" menu. They are written as text, which
// the App Store allows (4.5.6), never kept in the app as image files. What is
// tinted to say something keeps its line icon: the tab bar, the title bar,
// small buttons and "⋯" menus.

extension Icon {
  /// The emoji that stands for it; nil where only a line icon says it (arrows, plus, chevrons).
  var emoji: String? {
    switch self {
    // Documents
    case .fileText, .file: "📑"
    case .files: "📚"
    case .scrollText: "📝"
    case .fileClock: "🔖"
    case .fileMinus: "↩️"
    case .filePlus2: "🧾"
    case .fileUp, .upload: "📤"
    case .fileDown, .download, .folderDown: "📥"
    case .fileSignature: "✍️"
    case .fileSpreadsheet, .table2: "📊"
    case .fileSearch, .search: "🔍"
    case .fileQuestion: "🤷"
    case .fileWarning: "⚠️"
    case .fileBadge: "📜"
    case .fileCog: "🛠️"
    case .clipboardList: "📋"
    case .clipboardCheck, .checkSquare, .listChecks: "✅"
    case .receipt: "🧾"
    case .receiptText: "🎟️"
    case .paperclip: "📎"
    case .stickyNote: "🗒️"
    case .notebookPen: "📓"
    case .bookOpen, .bookOpenText: "📚"
    case .folderOpen, .folderPlus: "📁"
    case .folderCheck: "🗂️"
    case .folderTree, .layers: "🗃️"
    case .archive: "🗄️"
    case .printer: "🖨️"
    case .imageIcon, .imagePlus: "🖼️"
    case .camera: "📷"
    // Money
    case .arrowDownLeft, .circleDollarSign: "💰"
    case .arrowUpRight: "💸"
    case .banknote, .creditCard: "💵"
    case .wallet: "💳"
    case .walletCards: "✒️"
    case .handCoins, .handshake: "🤝"
    case .coins: "🪙"
    case .piggyBank: "🐷"
    case .landmark: "🏦"
    case .percent: "🏛️"
    case .scale: "⚖️"
    case .calculator: "🧮"
    case .chartColumn, .chartBarBig, .chartNoAxesColumn: "📊"
    case .lineChart, .layoutDashboard: "📈"
    // Buying and stock
    case .shoppingCart: "🛒"
    case .shoppingBag: "🛍️"
    case .truck: "🚚"
    case .package, .boxes, .packagePlus: "📦"
    case .packageCheck: "📬"
    case .packageX: "📉"
    case .warehouse: "🏬"
    case .shirt: "👕"
    case .armchair: "🪑"
    case .tag, .tags: "🏷️"
    case .ruler: "📏"
    case .wrench: "🔧"
    case .car: "🚗"
    // People
    case .users: "🧑‍💼"
    case .usersRound: "🧑‍🤝‍🧑"
    case .user, .userRound: "🙂"
    case .userPlus, .userRoundCheck: "🙋"
    case .userSearch, .userRoundSearch: "🔎"
    case .contact: "📇"
    case .idCard: "🪪"
    case .hand: "✋"
    case .crown: "👑"
    case .building2: "🏢"
    case .house: "🏠"
    case .plane: "✈️"
    case .calendarOff: "🏝️"
    // Time
    case .calendarDays, .calendarPlus: "📅"
    case .calendarClock: "🗓️"
    case .calendarCheck: "📆"
    case .clock, .clock3, .history: "🕒"
    case .timer: "⏱️"
    case .hourglass: "⏳"
    case .repeat: "🔁"
    case .bell: "🔔"
    case .bellRing: "⏰"
    case .bellOff: "🔕"
    // Messages
    case .send: "📨"
    case .mail, .mailOpen, .mailPlus: "✉️"
    case .mails: "📮"
    case .inbox: "📥"
    case .messageCircle, .messageSquare, .messagesSquare: "💬"
    case .megaphone: "📣"
    case .phone, .phoneCall: "📞"
    case .atSign: "📧"
    // The app
    case .sparkles, .wand2: "✨"
    case .settings, .settings2: "⚙️"
    case .slidersHorizontal: "🎛️"
    case .palette: "🎨"
    case .languages, .globe2: "🌐"
    case .sun: "🌗"
    case .moon: "🌙"
    case .sunrise: "🌅"
    case .smartphone, .monitorSmartphone: "📱"
    case .cloud, .cloudUpload, .cloudDownload: "☁️"
    case .cloudOff, .wifiOff: "📡"
    case .database, .databaseBackup, .hardDrive, .save: "💾"
    case .refreshCw: "🔄"
    case .logOut: "👋"
    case .lock: "🔒"
    case .keyRound: "🔑"
    case .shieldCheck: "🛡️"
    case .link2, .externalLink: "🔗"
    case .plug: "🔌"
    case .hash: "🔢"
    case .mic: "🎙️"
    case .zap: "⚡️"
    case .compass, .shipWheel: "🧭"
    case .kanbanSquare: "🎯"
    // Marks
    case .circleCheck: "🎉"
    case .triangleAlert, .circleAlert: "⚠️"
    case .ban, .xCircle: "🚫"
    case .flag: "🚩"
    case .star: "⭐️"
    case .pin: "📌"
    case .mapPin: "📍"
    case .info: "💡"
    case .eye: "👀"
    case .pencil, .pencilLine, .penLine, .squarePen: "✏️"
    case .trash2: "🗑️"
    default: nil
    }
  }
}

/// An icon as its emoji, or as the line icon where it has none. For the eyes only: what it
/// stands beside is read out.
struct EmojiIcon: View {
  let icon: Icon
  var size: CGFloat

  init(_ icon: Icon, size: CGFloat) {
    self.icon = icon
    self.size = size
  }

  var body: some View {
    if let emoji = icon.emoji {
      Text(verbatim: emoji)
        .font(.system(size: size))
        .fixedSize()
        .accessibilityHidden(true)
    } else {
      IconView(icon, size: size)
    }
  }
}

/// A row's picture: the emoji on a light square of the row's colour, or a white line icon on the
/// full colour where there is no emoji.
struct RowPicture: View {
  let icon: Icon
  var tint: RowTint = .primary
  @Environment(\.palette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let color = tint.color(palette)
    EmojiIcon(icon, size: icon.emoji == nil ? 18 : 19)
      .foregroundStyle(.white)
      .frame(width: NativeMetrics.icon, height: NativeMetrics.icon)
      .background(icon.emoji == nil ? color : color.opacity(palette.isDark ? 0.28 : 0.15), in: shape)
      .accessibilityHidden(true)
  }
}

@MainActor
enum EmojiMenuImage {
  private static var drawn: [String: UIImage] = [:]

  /// A menu's row takes only an image: the emoji drawn into one while the app runs.
  static func of(_ icon: Icon) -> Image {
    guard let emoji = icon.emoji else { return Image(icon.rawValue).renderingMode(.template) }
    if let had = drawn[emoji] { return Image(uiImage: had).renderingMode(.original) }
    let text = NSAttributedString(string: emoji, attributes: [.font: UIFont.systemFont(ofSize: 20)])
    let size = text.size()
    let image = UIGraphicsImageRenderer(size: size).image { _ in text.draw(at: .zero) }
      .withRenderingMode(.alwaysOriginal)
    drawn[emoji] = image
    return Image(uiImage: image).renderingMode(.original)
  }
}
