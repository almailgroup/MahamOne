import Foundation
import Testing

@testable import MahamKit

/// Blue ink is made as the web makes it (src/lib/image.ts); the expected pixels are the web's own.
@Suite struct SignatureInkTests {
  private let photo: [UInt8] = [
    230, 230, 228, 255, 228, 229, 230, 255, 40, 40, 45, 255, 120, 118, 119, 255,
    231, 229, 230, 255, 20, 22, 30, 255, 25, 25, 25, 200, 226, 227, 229, 255,
    229, 231, 230, 255, 232, 230, 231, 255, 0, 0, 0, 0, 180, 182, 181, 255,
  ]

  @Test func paperAndInk() {
    #expect(abs(SignatureInk.paperThreshold(photo) - 0.7901960784313725) < 1e-12)
    #expect(SignatureInk.paperThreshold([0, 0, 0, 0, 0, 0, 0, 0, 10, 10, 10, 255, 0, 0, 0, 0]) == 0.8)
    let out = SignatureInk.bluePixels(photo)
    let alphas = stride(from: 3, to: out.count, by: 4).map { out[$0] }
    #expect(alphas == [0, 0, 255, 207, 0, 255, 200, 0, 0, 0, 0, 51])
    #expect(SignatureInk.isBlue(out))
    #expect(!SignatureInk.isBlue(photo))
  }

  @Test func bounds() {
    let sparse: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 10, 10, 10, 255, 0, 0, 0, 0]
    let box = SignatureInk.bounds(sparse, width: 2, height: 2, margin: 1)
    #expect(box?.x == 0 && box?.y == 0 && box?.width == 2 && box?.height == 2)
    #expect(SignatureInk.bounds([UInt8](repeating: 0, count: 16), width: 2, height: 2) == nil)
  }
}
