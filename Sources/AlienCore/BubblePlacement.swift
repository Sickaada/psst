import Foundation

public struct BubblePlacement {
    private var lastEdge: ScreenEdge?
    public init() {}

    public mutating func next(in bounds: CGRect, size: CGSize, avoiding occupied: [CGRect]) -> CGRect? {
        guard size.width <= bounds.width, size.height <= bounds.height else { return nil }
        let edges = ScreenEdge.allCases.shuffled()
        for edge in edges.filter({ $0 != lastEdge }) + edges.filter({ $0 == lastEdge }) {
            let horizontal = edge == .top || edge == .bottom
            let low = horizontal ? bounds.minX : bounds.minY
            let high = horizontal ? bounds.maxX - size.width : bounds.maxY - size.height
            // Include the endpoints of every possible gap so crowded edges never rely on luck.
            let padded = occupied.map { $0.insetBy(dx: -6, dy: -6) }
            let boundaries = padded.flatMap { horizontal ? [$0.minX - size.width, $0.maxX] : [$0.minY - size.height, $0.maxY] }
            for offset in [CGFloat.random(in: low...high)] + ([low, high] + boundaries).shuffled() where offset >= low && offset <= high {
                let x = horizontal ? offset : (edge == .left ? bounds.minX : bounds.maxX - size.width)
                let y = horizontal ? (edge == .bottom ? bounds.minY : bounds.maxY - size.height) : offset
                let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
                if padded.allSatisfy({ frame.intersection($0).isEmpty }) {
                    lastEdge = edge
                    return frame
                }
            }
        }
        return nil
    }
}
