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
    let items = tasks.map { task in
      let attributes = CSSearchableItemAttributeSet(contentType: .content)
      attributes.title = task.title
      var details: [String] = [NSLocalizedString(task.status.title, comment: "A task's status")]
      if let project = task.projectId.flatMap({ names[$0] }) { details.append(project) }
      if let due = task.dueAt { details.append(due.formatted(date: .abbreviated, time: .shortened)) }
      attributes.contentDescription = details.joined(separator: " · ")
      attributes.dueDate = task.dueAt
      attributes.keywords = [String(localized: "Task"), "Maham Tasks"]
      return CSSearchableItem(
        uniqueIdentifier: DeepLink.task(task.id).url.absoluteString,
        domainIdentifier: tasksDomain, attributeSet: attributes)
    }
    await replace(domain: tasksDomain, with: items)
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
    let items = clients.map { client in
      let attributes = CSSearchableItemAttributeSet(contentType: .contact)
      attributes.title = client.name
      attributes.alternateNames = [client.nameAr].compactMap { $0 }
      attributes.contentDescription = [client.number, client.city].filter { !$0.isEmpty }.joined(separator: " · ")
      attributes.keywords = [String(localized: "Client"), "Maham One"]
      return CSSearchableItem(
        uniqueIdentifier: DeepLink.client(client.id).url.absoluteString,
        domainIdentifier: clientsDomain, attributeSet: attributes)
    }
    return await replace(domain: clientsDomain, with: items)
  }

  static func removeAll() async {
    try? await CSSearchableIndex.default().deleteAllSearchableItems()
  }

  /// Whether Spotlight took them (a failure is tried again with the next change, or relaunch).
  @discardableResult
  private static func replace(domain: String, with items: [CSSearchableItem]) async -> Bool {
    let index = CSSearchableIndex.default()
    do {
      try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
      if !items.isEmpty { try await index.indexSearchableItems(items) }
      return true
    } catch {
      return false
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
