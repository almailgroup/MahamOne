import CoreSpotlight
import MahamKit
import UniformTypeIdentifiers

/// Your open tasks and the company's clients in the iPhone's search. Each
/// item's identifier is the app's own link, so a tap opens it in place
/// (MahamOneApp's `onContinueUserActivity`). Invoices and employees are
/// left out: Spotlight shows results without the app's Face ID lock.
enum Spotlight {
  static let tasksDomain = "tasks"
  static let clientsDomain = "clients"

  static func index(tasks: [TaskItem], projects: [TasksProject]) async {
    let names = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    let entries = tasks.map { task in
      var details: [String] = [NSLocalizedString(task.status.title, comment: "A task's status")]
      if let project = task.projectId.flatMap({ names[$0] }) { details.append(project) }
      if let due = task.dueAt { details.append(due.formatted(date: .abbreviated, time: .shortened)) }
      let description = details.joined(separator: " · ")
      let id = DeepLink.task(task.id).url.absoluteString
      return Entry(id: id, shows: [task.title, description]) {
        let attributes = CSSearchableItemAttributeSet(contentType: .content)
        attributes.title = task.title
        attributes.contentDescription = description
        attributes.dueDate = task.dueAt
        attributes.keywords = [String(localized: "Task"), "Maham Tasks"]
        return CSSearchableItem(uniqueIdentifier: id, domainIdentifier: tasksDomain, attributeSet: attributes)
      }
    }
    await update(domain: tasksDomain, with: entries)
  }

  /// What Spotlight shows of the company's clients (customers and vendors),
  /// from their records in the company's copy; archived ones are left out.
  static func clients(_ records: [JSONValue]) -> [SpotlightClient] {
    records.filter { !$0.flag("archived") }.map { record in
      SpotlightClient(
        id: record.rid, name: record.str("name"), nameAr: record["nameAr"]?.string, number: record.str("number"),
        city: record["address"]?["city"]?.string ?? "")
    }
  }

  @discardableResult
  static func index(clients: [SpotlightClient]) async -> Bool {
    let entries = clients.map { client in
      let description = [client.number, client.city].filter { !$0.isEmpty }.joined(separator: " · ")
      let id = DeepLink.client(client.id).url.absoluteString
      return Entry(id: id, shows: [client.name, client.nameAr ?? "", description]) {
        let attributes = CSSearchableItemAttributeSet(contentType: .contact)
        attributes.title = client.name
        attributes.alternateNames = [client.nameAr].compactMap { $0 }
        attributes.contentDescription = description
        attributes.keywords = [String(localized: "Client"), "Maham One"]
        return CSSearchableItem(uniqueIdentifier: id, domainIdentifier: clientsDomain, attributeSet: attributes)
      }
    }
    return await update(domain: clientsDomain, with: entries)
  }

  static func removeAll() async {
    Given.forget(tasksDomain)
    Given.forget(clientsDomain)
    try? await CSSearchableIndex.default().deleteAllSearchableItems()
  }

  /// An item as it would be given to Spotlight: its link, what it shows, and how to make it.
  private struct Entry {
    let id: String
    let shows: [String]
    let make: () -> CSSearchableItem

    /// What it shows, as a short fingerprint kept on the iPhone.
    var mark: String { Given.fingerprint(shows) }
  }

  /// Only what changed since Spotlight was last given the domain: items gone are taken out,
  /// new or changed ones given; the whole domain again when nothing is known of it, or once a
  /// week (Spotlight may have dropped items meanwhile). Whether Spotlight took them (a failure
  /// gives the whole domain again with the next change).
  @discardableResult
  private static func update(domain: String, with entries: [Entry]) async -> Bool {
    let index = CSSearchableIndex.default()
    var fresh: [String: String] = [:]
    for entry in entries { fresh[entry.id] = entry.mark }
    do {
      if let last = Given.load(domain), Date().timeIntervalSince(last.at) < 7 * 86_400 {
        let gone = last.items.keys.filter { fresh[$0] == nil }
        let changed = entries.filter { last.items[$0.id] != fresh[$0.id] }.map { $0.make() }
        if !gone.isEmpty { try await index.deleteSearchableItems(withIdentifiers: Array(gone)) }
        if !changed.isEmpty { try await index.indexSearchableItems(changed) }
        Given.save(domain, fresh, at: last.at)
      } else {
        try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
        if !entries.isEmpty { try await index.indexSearchableItems(entries.map { $0.make() }) }
        Given.save(domain, fresh, at: Date())
      }
      return true
    } catch {
      Given.forget(domain)
      return false
    }
  }

  /// What Spotlight was last given, per domain (each item's link and fingerprint), and when the
  /// whole domain was last given.
  private enum Given {
    static func key(_ domain: String) -> String { "spotlight-given-\(domain)" }

    static func load(_ domain: String) -> (items: [String: String], at: Date)? {
      guard let saved = UserDefaults.standard.dictionary(forKey: key(domain)),
        let items = saved["items"] as? [String: String], let at = saved["at"] as? Double
      else { return nil }
      return (items, Date(timeIntervalSince1970: at))
    }

    static func save(_ domain: String, _ items: [String: String], at: Date) {
      UserDefaults.standard.set(["items": items, "at": at.timeIntervalSince1970], forKey: key(domain))
    }

    static func forget(_ domain: String) {
      UserDefaults.standard.removeObject(forKey: key(domain))
    }

    /// FNV-1a over the shown texts (the same on every launch, unlike `Hasher`).
    static func fingerprint(_ texts: [String]) -> String {
      var hash: UInt64 = 0xcbf2_9ce4_8422_2325
      for byte in texts.joined(separator: "\u{1F}").utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x0000_0100_0000_01B3
      }
      return String(hash, radix: 36)
    }
  }
}

/// A client as Spotlight shows it: its names, number and city.
struct SpotlightClient: Equatable, Sendable {
  let id: String
  let name: String
  let nameAr: String?
  let number: String
  let city: String
}
