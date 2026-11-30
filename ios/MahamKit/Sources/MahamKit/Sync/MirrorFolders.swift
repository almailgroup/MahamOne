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
  /// can't be moved, or whose new place is taken, stays where it is (and is
  /// used from there, see `folder(root:legacy:…)`). Run it while no copy is
  /// open. Returns the copies left behind.
  @discardableResult
  public static func move(from legacy: URL, to root: URL) -> [URL] {
    let manager = FileManager.default
    guard exists(legacy) else { return [] }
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
        // Never over another copy (a rename would replace an empty folder).
        if exists(destination) || rename(company.path, destination.path) != 0 {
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

  /// Puts a copy that can't be used any more aside, next to where it was,
  /// under a name no company has: nothing of it is deleted, and the company
  /// can come again from the cloud. Returns where it went; nil when it
  /// couldn't move.
  public static func setAside(_ folder: URL, now: Date = Date()) -> URL? {
    let stamp = Int(now.timeIntervalSince1970)
    let aside = folder.deletingLastPathComponent().appendingPathComponent(
      "\(folder.lastPathComponent)\(asideMark)\(stamp)", isDirectory: true)
    guard !exists(aside), rename(folder.path, aside.path) == 0 else { return nil }
    FileIO.syncDirectory(folder.deletingLastPathComponent())
    return aside
  }

  static let asideMark = ".unreadable-"

  /// A copy put aside (`setAside`): kept, but never opened or sent again.
  public static func isSetAside(_ folder: URL) -> Bool {
    folder.lastPathComponent.contains(asideMark)
  }

  // MARK: An account's copies

  /// The company folders kept for `userId` under these roots.
  public static func copies(userId: String, roots: [URL]) -> [URL] {
    roots.flatMap { subfolders($0.appendingPathComponent(userId, isDirectory: true)) }
  }

  /// The changes a copy is waiting to send (parked ones included): 0 when
  /// there is no copy in the folder, nil when it can't be read.
  public static func waiting(in folder: URL) -> Int? {
    do {
      return try Mirror.peek(directory: folder).outbox.count
    } catch MirrorError.missing {
      return 0
    } catch {
      return nil
    }
  }

  /// Signing out: the copies of `userId` with nothing waiting for the cloud
  /// leave the device; those with changes not sent yet stay, for that
  /// account only, to be sent the next time it signs in here. A copy that
  /// can't be read stays too: what it holds isn't known. Returns the copies
  /// kept.
  @discardableResult
  public static func removeSent(userId: String, roots: [URL]) -> [URL] {
    var kept: [URL] = []
    for folder in copies(userId: userId, roots: roots) {
      if waiting(in: folder) == 0 {
        FileIO.remove(folder)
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
