import MahamKit
import SwiftUI

// Updates (`src/pages/notifications.tsx`): every change the team made in the
// company, from the cloud's change feed, newest first, by day, for the owner
// (the Super Admin) and the members the owner allowed to approve. Their own
// changes are left out by the cloud. All, Unread and Important, the kind of
// change, "Mark all as read" and older pages; each change opens its record.

/// `/notifications`.
struct SuUpdatesPage: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    let one = model.one
    let company = one.company.map { localName($0) } ?? (model.business.company?.name ?? "")
    let access = model.changes.access(one)
    WebPage(
      spacing: 16,
      refresh: { [model] in
        await model.one.sync()
        await model.changes.refresh(model.one)
      }
    ) {
      PageHeader(t("Updates"), description: t("What your team changed in {company}.", ["company": company]))
        .padding(.bottom, -16)
      if !one.hasData && one.syncState == nil {
        SuLoadingCard()
      } else if let access {
        if let status = model.changes.status, model.changes.key == access.key, !status.enabled {
          SuUpdatesOffNotice()
        }
        SuUpdatesFeed(api: access.api, companyId: access.companyId).id(access.key)
      } else {
        Card {
          WebEmptyState(
            icon: .bell, title: t("No updates here"), description: t(ChangeFeed.noAccessReason(link: one.syncState)))
        }
      }
    }
  }
}

/// "Changes are recorded only while someone has Changes by your team on."
private struct SuUpdatesOffNotice: View {
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(
        t(
          "Changes are recorded only while someone has Changes by your team on. Turn it on in Settings → Email alerts."
        )
      )
      .font(.web(14))
      .foregroundStyle(palette[.amber(900)])
      .fixedSize(horizontal: false, vertical: true)
      WebButton(t("Email alerts"), variant: .outline, size: .sm) { router.push(.settings(section: "alerts")) }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette[.amber(50)], in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

/// `Feed`: the changes loaded, the filters, the days and the older pages.
private struct SuUpdatesFeed: View {
  let api: SupabaseCloudAPI
  let companyId: String
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var list = ChangeFeedList()
  @State private var error = ""
  @State private var loadingMore = false
  @State private var marking = false
  @State private var show: ChangeFeedList.Show = .all
  @State private var kind = ""

  var body: some View {
    let status = model.changes.status
    let latest = status?.latest ?? 0
    let format = model.one.format
    Group {
      if list.events == nil && error.isEmpty {
        SuLoadingCard()
      } else {
        VStack(alignment: .leading, spacing: 16) {
          filters(unread: status?.unread ?? 0)
          if !error.isEmpty {
            Text(error)
              .font(.web(14))
              .foregroundStyle(palette[.red(800)])
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(palette[.red(50)], in: RoundedRectangle(cornerRadius: 8))
          }
          let days = list.days(show, kind: kind)
          if days.isEmpty {
            let any = !(list.events ?? []).isEmpty
            Card {
              WebEmptyState(
                icon: .bell, title: any ? t("Nothing matches") : t("Nothing new from your team yet."),
                description: any
                  ? t("Try another filter.") : t("Changes the others make appear here as soon as their device syncs."))
            }
          } else {
            ForEach(days) { group in
              VStack(spacing: 0) {
                SuHeading(dayLabel(group.day, format: format), size: 12)
                ListCard(rows: {
                  ForEach(group.events) { event in
                    SuChangeRow(event: event, format: format)
                  }
                })
              }
            }
          }
          if list.more {
            HStack {
              Spacer(minLength: 0)
              WebButton(t("Show older changes"), variant: .outline, loading: loadingMore) {
                Task { await loadOlder() }
              }
              Spacer(minLength: 0)
            }
          }
        }
      }
    }
    // The newest page, again whenever something new arrives.
    .task(id: latest) { await loadNewest() }
    .task { await model.changes.refresh(model.one) }
  }

  private func filters(unread: Int) -> some View {
    FlowLayout(spacing: 8, lineSpacing: 8) {
      Segmented(
        selection: $show,
        options: [
          SegmentOption(.all, t("All")), SegmentOption(.unread, t("Unread"), count: unread > 0 ? unread : nil),
          SegmentOption(.important, t("Important")),
        ], small: true)
      Select(
        selection: $kind,
        options: [SelectOption("", t("Every kind of change"))]
          + list.kinds.map { SelectOption($0, t(changeKindLabel($0))) }
      )
      .accessibilityLabel(Text(t("Kind of change")))
      .fixedSize()
      if unread > 0 {
        WebButton(t("Mark all as read"), icon: .checkCheck, variant: .outline, size: .sm, loading: marking) {
          Task { await markAll() }
        }
      }
    }
  }

  private func dayLabel(_ day: String, format: CompanyFormat) -> String {
    ChangeFeedList.dayLabel(day, date: { format.date($0) }).text(Localization.translator)
  }

  private func loadNewest() async {
    do {
      let rows = try await api.changeFeed(company: companyId, limit: ChangeFeed.pageSize)
      list.receiveNewest(rows)
      error = ""
    } catch {
      self.error = message(error)
    }
  }

  private func loadOlder() async {
    guard let oldest = list.oldest else { return }
    loadingMore = true
    defer { loadingMore = false }
    do {
      let rows = try await api.changeFeed(company: companyId, before: oldest, limit: ChangeFeed.pageSize)
      list.receiveOlder(rows, before: oldest)
    } catch {
      self.error = message(error)
    }
  }

  private func markAll() async {
    marking = true
    defer { marking = false }
    do {
      try await model.changes.markAllRead(model.one)
      list.markAllRead()
    } catch {
      self.error = message(error)
    }
  }

  /// `cloudErrorMessage(err)`.
  private func message(_ error: Error) -> String { SwTeamWords.message(error) }
}

/// `ChangeRow`: who, what was done, what about, when; opens the record.
private struct SuChangeRow: View {
  let event: ChangeFeedEvent
  let format: CompanyFormat
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette

  var body: some View {
    let language: InterfaceLanguage = LanguageStore.shared.isArabic ? .ar : .en
    let line = describeChange(
      event, money: { format.money($0, $1) }, date: { format.date($0) }, language: language
    ).written(Localization.translator)
    let when = ChangeTime(event.at, now: Date()).words(
      clock: { ChangeTime.clock($0, locale: format.locale) },
      dateTime: { Format.dateTime($0, locale: format.locale, dateFormat: format.dateFormat) }
    ).text(Localization.translator)
    SuRow(action: action) {
      HStack(alignment: .top, spacing: 12) {
        Circle()
          .fill(event.unread ? palette.primary(500) : Color.clear)
          .frame(width: 8, height: 8)
          .padding(.top, 6)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(sentence(line))
            .font(.web(14))
            .foregroundStyle(palette.slate(700))
            .frame(maxWidth: .infinity, alignment: .leading)
          if !line.detail.isEmpty {
            Text(line.detail).font(.web(12)).foregroundStyle(palette.slate(600)).lineLimit(1)
          }
          HStack(spacing: 6) {
            Text(when).font(.web(12)).foregroundStyle(palette.slate(500))
            if event.important { Badge(t("Important"), tone: .amber) }
          }
          .padding(.top, 2)
        }
      }
    }
    .accessibilityValue(Text(event.unread ? t("Unread") : ""))
  }

  /// "Sara joined the team" already says who: no name before it.
  private func sentence(_ line: WrittenChangeLine) -> AttributedString {
    let text = AttributedString(line.text)
    guard !line.named, !line.actor.isEmpty else { return text }
    var name = AttributedString(line.actor + " ")
    name.font = Font.web(14, .semibold)
    name.foregroundColor = palette.slate(900)
    name.append(text)
    return name
  }

  private var action: (() -> Void)? {
    guard let path = changeLink(event) else { return nil }
    return { router.push(path: path) }
  }
}
