import Foundation

/// A signature's ink (src/lib/image.ts): dark strokes turned ballpoint blue
/// and the paper made transparent, done once when a signature is added or
/// its ink changed. Pixels are RGBA bytes, not premultiplied, row by row, as
/// a canvas's `getImageData` gives them.
public enum SignatureInk {
  /// `BLUE_INK`.
  public static let blue: (r: UInt8, g: UInt8, b: UInt8) = (24, 58, 168)
  /// `PAPER`: paper is lighter than this when a picture has no paper to read.
  static let paper = 0.8
  /// `INK_RAMP`: how much darker than the paper a stroke is when it prints in full ink.
  static let inkRamp = 0.4

  private static func brightness(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Double {
    0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)
  }

  /// `Math.round` of JavaScript.
  private static func jsRound(_ value: Double) -> Double { (value + 0.5).rounded(.down) }

  /// `paperThreshold(data)`: a little darker than the picture's typical pixel.
  public static func paperThreshold(_ data: [UInt8]) -> Double {
    var counts = [Int](repeating: 0, count: 256)
    var opaque = 0
    var i = 0
    while i + 3 < data.count {
      if data[i + 3] >= 128 {
        counts[Int(jsRound(brightness(data[i], data[i + 1], data[i + 2])))] += 1
        opaque += 1
      }
      i += 4
    }
    if opaque * 2 < data.count / 4 { return paper }
    var seen = 0
    var median = 255
    for level in 0..<256 {
      seen += counts[level]
      if seen * 2 >= opaque {
        median = level
        break
      }
    }
    return min(0.9, max(inkRamp + 0.1, Double(median) / 255 - 0.1))
  }

  /// `inkPixels(data, 'blue', threshold)`: a new array.
  public static func bluePixels(_ data: [UInt8], threshold: Double? = nil) -> [UInt8] {
    var out = data
    let paperLevel = (threshold ?? paperThreshold(data)) * 255
    let ramp = inkRamp * 255
    var i = 0
    while i + 3 < out.count {
      let level = brightness(data[i], data[i + 1], data[i + 2])
      let strength = min(1, max(0, (paperLevel - level) / ramp))
      out[i] = blue.r
      out[i + 1] = blue.g
      out[i + 2] = blue.b
      out[i + 3] = UInt8(jsRound(Double(data[i + 3]) * strength))
      i += 4
    }
    return out
  }

  /// `isBlueInk(data)`: the visible pixels are all in blue ink.
  public static func isBlue(_ data: [UInt8]) -> Bool {
    var visible = 0
    var i = 0
    while i + 3 < data.count {
      defer { i += 4 }
      if data[i + 3] < 64 { continue }
      visible += 1
      if abs(Int(data[i]) - Int(blue.r)) > 12 || abs(Int(data[i + 1]) - Int(blue.g)) > 12
        || abs(Int(data[i + 2]) - Int(blue.b)) > 12
      {
        return false
      }
    }
    return visible > 0
  }

  /// `inkBounds(data, width, height, margin)`: the box around what is drawn on a transparent canvas.
  public static func bounds(_ data: [UInt8], width: Int, height: Int, margin: Int = 0) -> (
    x: Int, y: Int, width: Int, height: Int
  )? {
    var (left, top, right, bottom) = (width, height, -1, -1)
    for y in 0..<height {
      for x in 0..<width where data[(y * width + x) * 4 + 3] != 0 {
        left = min(left, x)
        right = max(right, x)
        top = min(top, y)
        bottom = max(bottom, y)
      }
    }
    if right < 0 { return nil }
    let x = max(0, left - margin)
    let y = max(0, top - margin)
    return (x, y, min(width, right + 1 + margin) - x, min(height, bottom + 1 + margin) - y)
  }
}
