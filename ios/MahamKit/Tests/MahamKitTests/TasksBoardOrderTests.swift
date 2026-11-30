import Foundation
import Testing

@testable import MahamKit

@Suite struct TasksBoardOrderTests {
  private func task(_ id: String, _ position: Double) -> TaskItem {
    var task = TaskItem(id: id, title: "Task \(id)")
    task.position = position
    return task
  }

  @Test func midpointLikeTheWebsite() {
    #expect(TasksBoardOrder.midpoint(nil, nil) == 1024)
    #expect(TasksBoardOrder.midpoint(nil, 3000) == 1976)
    #expect(TasksBoardOrder.midpoint(2048, nil) == 3072)
    #expect(TasksBoardOrder.midpoint(1024, 2048) == 1536)
  }

  @Test func aCardFromAnotherListGoesAboveTheOneItLandsOn() {
    let column = [task("c", 3072), task("a", 1024), task("b", 2048)]
    #expect(TasksBoardOrder.position(of: "x", onto: "b", in: column) == 1536)
    #expect(TasksBoardOrder.position(of: "x", onto: "a", in: column) == 0)
    #expect(TasksBoardOrder.position(of: "x", onto: nil, in: column) == 4096)
  }

  @Test func withinAListACardTakesThePlaceOfTheOneItLandsOn() {
    let column = [task("a", 1024), task("b", 2048), task("c", 3072), task("d", 4096)]
    // Up: c onto b goes above b.
    #expect(TasksBoardOrder.position(of: "c", onto: "b", in: column) == 1536)
    // Down: b onto c goes under c, between c and d.
    #expect(TasksBoardOrder.position(of: "b", onto: "c", in: column) == 3584)
    // Down to the last card: past it.
    #expect(TasksBoardOrder.position(of: "a", onto: "d", in: column) == 5120)
    // Up to the first card: before it.
    #expect(TasksBoardOrder.position(of: "d", onto: "a", in: column) == 0)
    // To the end of its own list: a step past the last, not counting itself.
    #expect(TasksBoardOrder.position(of: "a", onto: nil, in: column) == 5120)
    // Onto itself: where it is.
    #expect(TasksBoardOrder.position(of: "b", onto: "b", in: column) == 2048)
  }

  @Test func anUnknownTargetMeansTheEnd() {
    let column = [task("a", 1024)]
    #expect(TasksBoardOrder.position(of: "x", onto: "gone", in: column) == 2048)
    #expect(TasksBoardOrder.position(of: "x", onto: nil, in: []) == 1024)
  }
}
