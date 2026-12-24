import SwiftUI

/// A list: the search box and the filter over it, then its rows in a white
/// group, a thin line between them.
///
///     ListCard {
///       Segmented(selection: $filter, options: …)
///       TextInput(text: $query, placeholder: t("Search number, client, PO…"), leadingIcon: .search)
///     } rows: {
///       ForEach(rows) { ListRow(title: …, subtitle: …, amount: …) { Badge(status: …) } action: { … } }
///     }
struct ListCard<Header: View, Rows: View>: View {
  private let header: Header
  private let rows: Rows
  @Environment(\.palette) private var palette

  init(@ViewBuilder header: () -> Header, @ViewBuilder rows: () -> Rows) {
    self.header = header()
    self.rows = rows()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if Header.self != EmptyView.self {
        FilterStack { header }
          .environment(\.selectLook, .chipOnPage)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      Card {
        // Each row draws the line above it; the first one's is cut off. Rows are made as they
        // scroll into view, so a long list opens as quickly as a short one.
        LazyVStack(spacing: 0) { rows }
          .padding(.top, -1)
          .clipped()
      }
    }
  }
}

extension ListCard where Header == EmptyView {
  init(@ViewBuilder rows: () -> Rows) {
    self.init(header: { EmptyView() }, rows: rows)
  }
}

/// One row of a list, a single tap target at least 60pt tall: the title
/// (17pt) over "number · date" (15pt grey) at the start; the amount over
/// the status at the end, and a chevron when it opens something.
struct ListRow<Leading: View, Status: View>: View {
  let title: String
  var subtitle: String?
  var amount: String?
  private let leading: Leading
  private let status: Status
  var action: (() -> Void)?
  @Environment(\.palette) private var palette

  init(
    title: String, subtitle: String? = nil, amount: String? = nil,
    @ViewBuilder leading: () -> Leading, @ViewBuilder status: () -> Status, action: (() -> Void)? = nil
  ) {
    self.title = title
    self.subtitle = subtitle
    self.amount = amount
    self.leading = leading()
    self.status = status()
    self.action = action
  }

  var body: some View {
    Group {
      if let action {
        Button {
          Haptics.play(.tap)
          action()
        } label: {
          content
        }
        .buttonStyle(PressedFill(radius: 0, color: .slate(100)))
      } else {
        content
      }
    }
    .overlay(alignment: .top) { RowSeparator() }
  }

  private var content: some View {
    HStack(spacing: 12) {
      if Leading.self != EmptyView.self {
        leading
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.web(17, .medium))
          .foregroundStyle(palette.slate(900))
          .lineLimit(1)
        if let subtitle {
          Text(subtitle)
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if amount != nil || Status.self != EmptyView.self {
        VStack(alignment: .trailing, spacing: 4) {
          if let amount {
            Text(amount)
              .font(.web(16, .medium, tabular: true))
              .foregroundStyle(palette.slate(900))
              .lineLimit(1)
              .environment(\.layoutDirection, .leftToRight)
          }
          // Two of them stand over one another, so the name keeps its room.
          VStack(alignment: .trailing, spacing: 4) { status }
        }
        .fixedSize()
      }
      if action != nil { RowChevron() }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 11)
    .frame(minHeight: 60)
    .contentShape(Rectangle())
  }
}

extension ListRow where Leading == EmptyView {
  init(
    title: String, subtitle: String? = nil, amount: String? = nil,
    @ViewBuilder status: () -> Status, action: (() -> Void)? = nil
  ) {
    self.init(title: title, subtitle: subtitle, amount: amount, leading: { EmptyView() }, status: status, action: action)
  }
}

extension ListRow where Leading == EmptyView, Status == EmptyView {
  init(title: String, subtitle: String? = nil, amount: String? = nil, action: (() -> Void)? = nil) {
    self.init(
      title: title, subtitle: subtitle, amount: amount, leading: { EmptyView() }, status: { EmptyView() },
      action: action)
  }
}

/// Below a list: the count and totals, 14pt slate-500 over a line.
struct ListCardFooter<Content: View>: View {
  private let content: Content
  @Environment(\.palette) private var palette

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) { content }
      .font(.web(14))
      .foregroundStyle(palette.slate(500))
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .overlay(alignment: .top) { RowSeparator(inset: 0) }
  }
}

/// "Show more (N remaining)" after the rows shown.
struct ListShowMore: View {
  let remaining: Int
  let action: () -> Void
  @Environment(\.palette) private var palette

  var body: some View {
    WebButton(t("Show more ({count} remaining)", ["count": "\(remaining)"]), variant: .ghost, size: .sm, action: action)
      .frame(maxWidth: .infinity)
      .padding(12)
      .overlay(alignment: .top) { RowSeparator() }
  }
}
