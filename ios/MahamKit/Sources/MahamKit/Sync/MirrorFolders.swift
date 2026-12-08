import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

/// Where the copies of companies are kept on a device: a folder per account
/// and in it a folder per company (`<root>/<userId>/<companyId>`), under a
/// root the app chooses. A copy is only ever opened for the account whose
/// folder it is in (and whose id its sync state carries), so another person
/// signing in on the same device never reads it.
public enum MirrorFolders {
  /// The folder of one company's copy for one account under `root`.
  public static func folder(root: URL, userId: String, companyId: String) -> URL {
    root.appendingPathComponent(userId, isDirectory: true).appendingPathComponent(companyId, isDirectory: true)
  }

  /// The folder a copy is used from: under `root`, unless it is still under
  /// `legacy` (its move didn't happen) and not under `root`. A new copy goes
  /// under `root`.
  public static func folder(root: URL, legacy: URL?, userId: String, companyId: String) -> URL {
    let preferred = folder(root: root, userId: userId, companyId: companyId)
    if exists(preferred) { return preferred }
    if let legacy {
      let old = folder(root: legacy, userId: userId, companyId: companyId)
      if exists(old) { return old }
    }
    return preferred
  }

  // MARK: Moving

  /// Moves every copy kept under `legacy` to the same place under `root`,
  /// each with one rename: a copy is either wholly at its new place or
  /// wholly at its old one, never in between and never lost. A copy that
  /// can't be moved stays where it is (and is used from there, see
  /// `folder(root:legacy:…)`). One whose new place is taken (an earlier
  /// version was installed again and downloaded the company afresh, say)
  /// is never left in the other's shadow: what each still owes the cloud
  /// decides which is used (see below). Run it while no copy is open.
  /// Returns the copies left behind.
  @discardableResult
  public static func move(from legacy: URL, to root: URL) -> [URL] {
    let manager = FileManager.default
    guard exists(legacy) else { return [] }
    sweep(roots: [legacy])
    var left: [URL] = []
    for user in subfolders(legacy) {
      let companies = subfolders(user)
      if companies.isEmpty {
        _ = rmdir(user.path)
        continue
      }
      let target = root.appendingPathComponent(user.lastPathComponent, isDirectory: true)
      do {
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
      } catch {
        left += companies
        continue
      }
      guard isDirectory(target) else {
        left += companies
        continue
      }
      for company in companies {
        let destination = target.appendingPathComponent(company.lastPathComponent, isDirectory: true)
        guard exists(destination) else {
          if rename(company.path, destination.path) != 0 { left.append(company) }
          continue
        }
        // Never one over the other (a rename would replace an empty folder).
        let old = owed(by: company)
        if old?.isEmpty == true {
          // Nothing of the old copy is waiting: the one at the new place is used.
          remove(company)
        } else if old != nil, owed(by: destination)?.isEmpty == true {
          // Only the old copy holds changes not sent: it takes the new place
          // (the copy there comes again from the cloud).
          remove(destination)
          if rename(company.path, destination.path) != 0 { left.append(company) }
        } else if setAside(company, into: target) == nil {
          // Both hold some, or one can't be read: the old one is kept whole, aside.
          left.append(company)
        }
      }
      // The new names are in their folders for good, then the old folder goes when empty.
      FileIO.syncDirectory(target)
      FileIO.syncDirectory(user)
      _ = rmdir(user.path)
    }
    FileIO.syncDirectory(legacy)
    _ = rmdir(legacy.path)
    return left
  }

  /// Puts a copy that can't be used any more aside, next to where it was
  /// (or in `parent`), under a name no company has: nothing of it is
  /// deleted, and the company can come again from the cloud. Returns where
  /// it went; nil when it couldn't move.
  public static func setAside(_ folder: URL, into parent: URL? = nil, now: Date = Date()) -> URL? {
    let home = parent ?? folder.deletingLastPathComponent()
    let stamp = Int(now.timeIntervalSince1970)
    // A name already used (two in one second) is never taken over.
    for offset in 0..<5 {
      let aside = home.appendingPathComponent(
        "\(folder.lastPathComponent)\(asideMark)\(stamp + offset)", isDirectory: true)
      if exists(aside) { continue }
      guard rename(folder.path, aside.path) == 0 else { return nil }
      FileIO.syncDirectory(home)
      FileIO.syncDirectory(folder.deletingLastPathComponent())
      return aside
    }
    return nil
  }

  static let asideMark = ".unreadable-"

  /// A copy put aside (`setAside`): kept, but never opened or sent again.
  public static func isSetAside(_ folder: URL) -> Bool {
    folder.lastPathComponent.contains(asideMark)
  }

  /// The company a copy's folder is for: a copy put aside keeps its
  /// company's id before the mark.
  public static func companyId(of folder: URL) -> String {
    let name = folder.lastPathComponent
    guard let mark = name.range(of: asideMark) else { return name }
    return String(name[..<mark.lowerBound])
  }

  /// When a copy was put aside; nil for one still in its place.
  public static func asideDate(of folder: URL) -> Date? {
    let name = folder.lastPathComponent
    guard let mark = name.range(of: asideMark, options: .backwards),
      let stamp = TimeInterval(name[mark.upperBound...])
    else { return nil }
    return Date(timeIntervalSince1970: stamp)
  }

  // MARK: Removing

  static let removingMark = ".removing-"

  /// Removes a copy's folder so that a stop part way never leaves half a
  /// copy under its name: one rename takes it out of its place, then its
  /// files go. (Deleted file by file in its place, a copy could be left
  /// with its `CURRENT` and only some of its tables, and open later as a
  /// healthy copy with records missing for good.) What a stop leaves under
  /// the other name is swept away later (`sweep`).
  public static func remove(_ folder: URL) {
    guard exists(folder) else { return }
    let parent = folder.deletingLastPathComponent()
    let gone = parent.appendingPathComponent(
      "\(folder.lastPathComponent)\(removingMark)\(UUID().uuidString)", isDirectory: true)
    if rename(folder.path, gone.path) == 0 {
      FileIO.syncDirectory(parent)
      FileIO.remove(gone)
      return
    }
    // It can't be renamed: the file that makes it a copy goes first, so
    // what is left of it reads as no copy at all.
    FileIO.remove(folder.appendingPathComponent(MirrorFiles.current))
    FileIO.syncDirectory(folder)
    FileIO.remove(folder)
  }

  /// What `remove` left behind when the app stopped part way: gone for good.
  public static func sweep(roots: [URL]) {
    for root in roots {
      for user in subfolders(root) {
        for folder in subfolders(user) where isRemoving(folder) { FileIO.remove(folder) }
      }
    }
  }

  static func isRemoving(_ folder: URL) -> Bool {
    folder.lastPathComponent.contains(removingMark)
  }

  // MARK: An account's copies

  /// The company folders kept for `userId` under these roots (those put
  /// aside too; never one that is being removed).
  public static func copies(userId: String, roots: [URL]) -> [URL] {
    roots.flatMap { subfolders($0.appendingPathComponent(userId, isDirectory: true)) }.filter { !isRemoving($0) }
  }

  /// What a copy still owes the cloud.
  public struct Owed: Sendable, Equatable {
    /// Changes not sent yet, refused ones included.
    public var changes: Int
    /// Files of deleted attachments still to leave Storage (those given up
    /// on, shown as a problem before, are not counted).
    public var files: Int

    public var isEmpty: Bool { changes == 0 && files == 0 }
  }

  /// What the copy in `folder` still owes the cloud: nothing when there is
  /// no copy there, nil when it can't be read (what it holds isn't known).
  public static func owed(by folder: URL) -> Owed? {
    do {
      let seen = try Mirror.peek(directory: folder)
      return Owed(changes: seen.outbox.count, files: seen.fileQueue.filter { !$0.failed }.count)
    } catch MirrorError.missing {
      return Owed(changes: 0, files: 0)
    } catch {
      return nil
    }
  }

  /// The changes a copy is waiting to send (parked ones included): 0 when
  /// there is no copy in the folder, nil when it can't be read.
  public static func waiting(in folder: URL) -> Int? {
    owed(by: folder)?.changes
  }

  /// Signing out: the copies of `userId` that owe the cloud nothing leave
  /// the device; those with changes not sent yet (or files of deleted
  /// attachments still to remove from Storage) stay, for that account only,
  /// to be sent the next time it signs in here. A copy that can't be read
  /// stays too: what it holds isn't known. Run it once nothing has a copy
  /// open. Returns the copies kept.
  @discardableResult
  public static func removeSent(userId: String, roots: [URL]) -> [URL] {
    sweep(roots: roots)
    var kept: [URL] = []
    for folder in copies(userId: userId, roots: roots) {
      if owed(by: folder)?.isEmpty == true {
        remove(folder)
      } else {
        kept.append(folder)
      }
    }
    for root in roots {
      let account = root.appendingPathComponent(userId, isDirectory: true)
      FileIO.syncDirectory(account)
      // Gone when nothing was kept in it.
      _ = rmdir(account.path)
    }
    return kept
  }

  /// A company the account left or deleted on purpose: every copy of it
  /// kept for the account leaves the device, under every root, those put
  /// aside too.
  public static func forget(userId: String, companyId: String, roots: [URL]) {
    for folder in copies(userId: userId, roots: roots) where self.companyId(of: folder) == companyId {
      remove(folder)
    }
  }

  /// A copy kept on the device for an account, as Settings lists it.
  public struct Kept: Sendable, Equatable, Identifiable {
    public var folder: URL
    public var companyId: String
    /// The company's name as the copy last knew it; nil when it can't be read.
    public var name: String?
    /// The changes it holds that never reached the cloud; nil when that can't be read.
    public var changes: Int?
    /// When it was put aside; nil for a copy still in its place.
    public var asideAt: Date?
    /// Files of deleted attachments it still has to remove from the cloud
    /// (this account's, not given up); nil when that can't be read.
    public var files: Int? = nil
    /// Of `changes`, those the cloud refused; nil when that can't be read.
    public var refused: Int? = nil

    public var id: String { folder.path }
  }

  /// Every copy kept for `userId` under these roots, with what is known of
  /// each without opening it.
  public static func kept(userId: String, roots: [URL]) -> [Kept] {
    copies(userId: userId, roots: roots).map { folder in
      let seen = try? Mirror.peek(directory: folder)
      return Kept(
        folder: folder, companyId: companyId(of: folder), name: seen?.state.name, changes: seen?.outbox.count,
        asideAt: asideDate(of: folder),
        files: seen?.fileQueue.filter { !$0.failed && ($0.userId.map { $0.isEmpty || $0 == userId } ?? true) }.count,
        refused: seen?.outbox.filter(\.parked).count)
    }
  }

  /// The company records of `companies` that have a copy kept for `userId`
  /// under these roots, as the web reads every company on a device
  /// (`db.companies`) for what companies share there (the company types
  /// they use). Read without opening a copy or changing anything on disk,
  /// and only from copies in their place (never one put aside or being
  /// removed) that are kept for that account (its id in the copy) and not
  /// marked as removed. Of each copy its company record alone is kept; one
  /// that can't be read, or has no company record yet (still downloading),
  /// is left out. Once each, by company id (`toArray()`'s order).
  public static func companyRecords(userId: String, companies: Set<String>, roots: [URL]) -> [JSONValue] {
    var found: [String: JSONValue] = [:]
    for folder in copies(userId: userId, roots: roots) where !isSetAside(folder) {
      let id = companyId(of: folder)
      guard companies.contains(id), found[id] == nil,
        let copy = try? Mirror.peek(directory: folder, table: "companies"),
        copy.state.userId == userId, copy.state.companyId == id, copy.state.status != .removed,
        let record = copy.records[id]
      else { continue }
      found[id] = record
    }
    return found.keys.sorted().compactMap { found[$0] }
  }

  // MARK: Files

  static func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
  }

  static func isDirectory(_ url: URL) -> Bool {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
  }

  /// The folders in a folder, by name (none when it isn't one).
  static func subfolders(_ url: URL) -> [URL] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    return names.sorted().map { url.appendingPathComponent($0, isDirectory: true) }.filter(isDirectory)
  }
}
