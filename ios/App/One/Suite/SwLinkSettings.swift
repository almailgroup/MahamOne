import MahamKit
import SwiftUI

// Settings → Links (src/pages/settings/links.tsx): the company's other
// tools (a task manager, an HR portal…) and the portals of its
// integrations (Deema, Taly, Tahseel), shown in the sidebar for everyone
// in the company, in every app or in those chosen. Saved with the company.

enum SwLinkChange {
  /// `onSave`: a link with a problem isn't saved; the others are kept tidy (`cleanLink`).
  static func checked(_ draft: JSONValue) throws -> JSONValue {
    let links = draft["links"]?.array ?? []
    if let problem = links.compactMap(CompanyLinks.problem).first { throw WriteFailure(problem) }
    var next = draft
    next.set("links", .array(links.map(CompanyLinks.clean)))
    return next
  }
}

struct SwLinkFields: View {
  @Binding var draft: JSONValue
  @Environment(\.openURL) private var openURL
  @Environment(\.palette) private var palette
  /// The company's layout of apps (`useApps`): in the split layout Books' box
  /// stands for Maham Sales, Maham Books and Maham Inventory.
  @Environment(SuiteState.self) private var suite: SuiteState?


  private var links: [JSONValue] { draft["links"]?.array ?? [] }
  private var room: Bool { links.count < CompanyLinks.maxLinks }
  /// Each integration once.
  private var presets: [(id: String, label: String, labelAr: String)] {
    CompanyLinks.presets.filter { preset in !links.contains { $0["preset"]?.string == preset.id } }
  }

  var body: some View {
    SwSettingsCard(
      t("Links in the sidebar"),
      description: t(
        "Your other tools, such as a task manager. They show in the sidebar for everyone in this company and open in a new tab."
      )
    ) {
      if room {
        WebButton(t("Add a link"), icon: .plus, variant: .outline) {
          setLinks(
            links + [.object(["id": .string(newId()), "label": .string(""), "labelAr": .string(""), "url": .string("")])])
        }
      }
      if links.isEmpty {
        Text(t("No links yet.")).font(.web(14)).foregroundStyle(palette.slate(500))
      } else {
        ForEach(Array(links.enumerated()), id: \.element.rid) { index, link in
          linkCard(link, index: index)
        }
      }
      if room && !presets.isEmpty {
        Divider().overlay(palette.slate(100))
        Text(
          t(
            "Integrations: the name is filled in and you paste the address of your portal. They show under Integrations in Maham Books and Maham CRM."
          )
        )
        .font(.web(14))
        .foregroundStyle(palette.slate(600))
        FlowLayout(spacing: 8, lineSpacing: 8) {
          ForEach(presets, id: \.id) { preset in
            WebButton(
              t("Add {name}", ["name": localName(preset.label, preset.labelAr)]), icon: .plus, variant: .outline,
              size: .sm
            ) {
              setLinks(
                links + [
                  .object([
                    "id": .string(newId()), "label": .string(preset.label), "labelAr": .string(preset.labelAr),
                    "url": .string(""), "section": .string("integrations"), "preset": .string(preset.id),
                    "apps": .array(CompanyLinks.presetApps.map(JSONValue.string)),
                  ])
                ])
            }
          }
        }
      }
    }
  }

  private func linkCard(_ link: JSONValue, index: Int) -> some View {
    let id = link.rid
    let preset = CompanyLinks.presets.first { $0.id == link["preset"]?.string }
    let url = CompanyLinks.normalizeURL(link.str("url"))
    let chosen = link["apps"]?.array?.compactMap(\.string)
    return VStack(alignment: .leading, spacing: 14) {
      Field(t("Name")) {
        TextInput(text: text(id, "label", max: 40), placeholder: t("Tasks"))
      }
      Field(t("Name in Arabic"), optional: true) {
        TextInput(text: text(id, "labelAr", max: 40), placeholder: preset.map { $0.labelAr.isEmpty ? $0.label : "المهام" } ?? "المهام")
          .environment(\.layoutDirection, .rightToLeft)
      }
      Field(
        t("Web address"),
        hint: preset.map { t("Paste the address of your {name} portal.", ["name": localName($0.label, $0.labelAr)]) }
      ) {
        TextInput(text: text(id, "url"), placeholder: "https://", keyboard: .URL, contentType: .URL)
          .environment(\.layoutDirection, .leftToRight)
      }
      if CompanyLinks.hasSecretParameter(link.str("url")) {
        Text(
          t(
            "This address seems to hold a key or token. Everyone in the company and every backup gets the links, so never put keys in them."
          )
        )
        .font(.web(14))
        .foregroundStyle(palette[.amber(800)])
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette[.amber(50)], in: RoundedRectangle(cornerRadius: 8))
      }
      Field(t("Show under")) {
        Select(
          selection: Binding(
            get: { link["section"]?.string == "integrations" ? "integrations" : "links" },
            set: { change(id, "section", $0 == "integrations" ? .string("integrations") : nil) }),
          options: [SelectOption("links", t("Links")), SelectOption("integrations", t("Integrations"))])
      }
      VStack(alignment: .leading, spacing: 8) {
        Text(t("Show in")).font(.web(14, .medium)).foregroundStyle(palette.slate(700))
        ForEach(Roles.limitApps, id: \.self) { app in
          IwCheckRow(
            label: SwAppTitles.title(app, layout: suite?.layout ?? .classic),
            checked: CompanyLinks.showsIn(chosen, app.rawValue)
          ) {
            let on = !CompanyLinks.showsIn(chosen, app.rawValue)
            let next = CompanyLinks.toggle(chosen, app.rawValue, on: on)
            change(id, "apps", next.map { .array($0.map(JSONValue.string)) })
          }
        }
        if CompanyLinks.chosenElsewhereOnly(chosen) {
          Text(t("Chosen in a newer version of the app: it shows in every app here."))
            .font(.web(12))
            .foregroundStyle(palette.slate(500))
        }
      }
      HStack(spacing: 8) {
        if let problem = CompanyLinks.problem(link), !link.str("label").isEmpty || !link.str("url").isEmpty {
          Text(t(problem)).font(.web(14)).foregroundStyle(palette[.red(700)])
        } else if let url, let address = URL(string: url), !MahamLinks.isMaham(address) {
          // A Maham page is never the website from the app, and leaving this
          // unsaved form to open it in the app would lose the edits: once
          // saved, the link opens it in the app from the menu.
          WebButton(t("Try the link"), icon: .externalLink, variant: .ghost, size: .sm) { openURL(address) }
        }
        Spacer(minLength: 0)
        WebButton(t("Remove"), icon: .trash2, variant: .ghost, size: .sm) {
          setLinks(links.filter { $0.rid != id })
        }
        .accessibilityLabel(
          Text(t("Remove the link {name}", ["name": link.str("label").isEmpty ? String(index + 1) : link.str("label")])))
      }
    }
    .padding(16)
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.slate(200), lineWidth: 1))
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(t("Link {number}", ["number": String(index + 1)])))
  }

  // MARK: Changing

  private func setLinks(_ next: [JSONValue]) {
    draft.set("links", .array(next))
  }

  private func change(_ id: String, _ key: String, _ value: JSONValue?) {
    setLinks(
      links.map { link in
        guard link.rid == id else { return link }
        var next = link
        next.set(key, value)
        return next
      })
  }

  private func text(_ id: String, _ key: String, max: Int? = nil) -> Binding<String> {
    Binding(
      get: { links.first { $0.rid == id }?.str(key) ?? "" },
      set: { value in change(id, key, .string(max.map { String(value.prefix($0)) } ?? value)) })
  }
}
