import Foundation

/// A soft, random color flow for gradient popup styles: a 3 x 3 mesh whose control points drift a
/// little and whose colors blend between the style's two tints. Deterministic for a given seed.
public struct PopupTexture: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public let x: Double
        public let y: Double
    }

    public static let gridSize = 3
    /// Row-major control points in the unit square. Corners stay put, edge points slide along their edge.
    public let points: [Point]
    /// Per-point blend, 0 = first tint, 1 = second tint.
    public let mixes: [Double]

    public init(seed: UInt64) {
        var generator = SplitMix64(state: seed)
        // -1...1
        func jitter() -> Double { Double(generator.next() >> 11) / Double(1 << 53) * 2 - 1 }
        // The overall direction rotates per seed so the flow never looks the same twice.
        let angle = (jitter() + 1) * Double.pi
        let direction = (x: cos(angle), y: sin(angle))
        var points: [Point] = []
        var mixes: [Double] = []
        for row in 0..<Self.gridSize {
            for column in 0..<Self.gridSize {
                var x = Double(column) / 2, y = Double(row) / 2
                let dx = jitter() * 0.16, dy = jitter() * 0.16
                if column == 1 { x += dx }
                if row == 1 { y += dy }
                points.append(Point(x: x, y: y))
                // Position along the flow direction, 0...1, plus a small local variation.
                let along = ((x - 0.5) * direction.x + (y - 0.5) * direction.y) / 1.2 + 0.5
                mixes.append(min(max(along + jitter() * 0.14, 0), 1))
            }
        }
        self.points = points
        self.mixes = mixes
    }

    struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
