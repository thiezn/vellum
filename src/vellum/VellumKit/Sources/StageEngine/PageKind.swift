/// What a page of practice is filled with. It tells the reader of a photograph what to look for.
public enum PageKind: String, Codable, Hashable, Sendable, CaseIterable {
    /// Blocks of hatching, each judged by itself.
    case hatching
    /// Blocks that go from light to dark along a row.
    case steps
    case lines
    /// Lines that all aim at one of a few points.
    case fans
    case ellipses
    /// Rows of ellipses that should all be alike.
    case equalEllipses
    case boxes
    /// Boxes that share their vanishing points.
    case sharedBoxes
}
