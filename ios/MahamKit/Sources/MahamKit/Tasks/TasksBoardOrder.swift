import Foundation

/// Where a card goes on the board (kanban-board.tsx): half way between the
/// cards either side of where it was dropped, or a step past either end.
public enum TasksBoardOrder {
  /// `midpoint`.
  public static func midpoint(_ before: Double?, _ after: Double?) -> Double {
    switch (before, after) {
    case (nil, nil): TasksNoteLimits.step
    case (nil, let after?): after - TasksNoteLimits.step
    case (let before?, nil): before + TasksNoteLimits.step
    case (let before?, let after?): (before + after) / 2
    }
  }

  /// The position of `moving` dropped onto `target` in `column` (the tasks
  /// of the status it lands in): it takes that card's place, so it goes just
  /// under a card below it in the same list and just above any other. With no
  /// target, or one not in the list, it goes to the end.
  public static func position(of moving: String, onto target: String?, in column: [TaskItem]) -> Double {
    let sorted = column.sorted { $0.position < $1.position }
    if target == moving, let own = sorted.first(where: { $0.id == moving }) { return own.position }
    let rest = sorted.filter { $0.id != moving }
    guard let target, var index = rest.firstIndex(where: { $0.id == target }) else {
      return midpoint(rest.last?.position, nil)
    }
    if let from = sorted.firstIndex(where: { $0.id == moving }),
      let to = sorted.firstIndex(where: { $0.id == target }), from < to
    {
      index += 1
    }
    return midpoint(index > 0 ? rest[index - 1].position : nil, index < rest.count ? rest[index].position : nil)
  }
}
