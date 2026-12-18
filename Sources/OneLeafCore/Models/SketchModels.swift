import Foundation
import CoreGraphics

public enum SketchTool: String, Codable, CaseIterable, Sendable {
    case pen
    case eraser
    case arrow
    case rectangle
    case text
}

public struct SketchPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.x = Double(point.x)
        self.y = Double(point.y)
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

public struct SketchRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        let std = rect.standardized
        self.x = Double(std.origin.x)
        self.y = Double(std.origin.y)
        self.width = Double(std.size.width)
        self.height = Double(std.size.height)
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height).standardized
    }
}

public struct SketchSize: Codable, Equatable, Sendable {
    public static let defaultCanvasSize = SketchSize(width: 960, height: 640)
    public static let minimumViewportCanvasSide: Double = 60

    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public init(_ size: CGSize) {
        self.width = Double(size.width)
        self.height = Double(size.height)
    }

    public var cgSize: CGSize {
        CGSize(width: width, height: height)
    }

    /// Computes an initial canvas size matching the available viewport when valid, falling back otherwise.
    public static func adaptedToViewport(
        _ viewportSize: CGSize,
        fallback: SketchSize = defaultCanvasSize
    ) -> SketchSize {
        let w = Double(viewportSize.width)
        let h = Double(viewportSize.height)
        guard w.isFinite, h.isFinite,
              w >= minimumViewportCanvasSide,
              h >= minimumViewportCanvasSide else {
            return fallback
        }
        return SketchSize(width: w, height: h)
    }
}

public enum SketchElementKind: String, Codable, Sendable {
    case freehand
    case eraser
    case arrow
    case rectangle
    case text
}

public struct SketchElement: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: SketchElementKind
    public var colorHex: String
    public var lineWidth: Double

    // Freehand
    public var points: [SketchPoint]?
    // Arrow
    public var startPoint: SketchPoint?
    public var endPoint: SketchPoint?
    // Rectangle / Text frame
    public var rect: SketchRect?
    // Text
    public var text: String?
    public var fontSize: Double?

    public init(
        id: UUID = UUID(),
        kind: SketchElementKind,
        colorHex: String = "#1F2328",
        lineWidth: Double = 3.0,
        points: [SketchPoint]? = nil,
        startPoint: SketchPoint? = nil,
        endPoint: SketchPoint? = nil,
        rect: SketchRect? = nil,
        text: String? = nil,
        fontSize: Double? = nil
    ) {
        self.id = id
        self.kind = kind
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.points = points
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.rect = rect
        self.text = text
        self.fontSize = fontSize
    }

    public var isEraser: Bool {
        kind == .eraser
    }

    public var boundingBox: CGRect {
        let halfStroke = CGFloat(max(lineWidth, 1.0)) * 0.5
        switch kind {
        case .freehand, .eraser:
            guard let pts = points, !pts.isEmpty else { return .zero }
            var minX = pts[0].x
            var maxX = pts[0].x
            var minY = pts[0].y
            var maxY = pts[0].y
            for p in pts {
                minX = min(minX, p.x)
                maxX = max(maxX, p.x)
                minY = min(minY, p.y)
                maxY = max(maxY, p.y)
            }
            return CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
                .insetBy(dx: -halfStroke - 2, dy: -halfStroke - 2)
        case .arrow:
            guard let s = startPoint, let e = endPoint else { return .zero }
            let minX = min(s.x, e.x)
            let maxX = max(s.x, e.x)
            let minY = min(s.y, e.y)
            let maxY = max(s.y, e.y)
            let extra = CGFloat(max(lineWidth * 3.0, 12.0))
            return CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
                .insetBy(dx: -extra, dy: -extra)
        case .rectangle:
            guard let r = rect?.cgRect else { return .zero }
            return r.insetBy(dx: -halfStroke - 2, dy: -halfStroke - 2)
        case .text:
            guard let r = rect?.cgRect else { return .zero }
            return r.insetBy(dx: -4, dy: -4)
        }
    }
}

public struct SketchDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var canvasSize: SketchSize
    public var elements: [SketchElement]

    public init(
        schemaVersion: Int = 1,
        canvasSize: SketchSize = SketchSize(width: 960, height: 640),
        elements: [SketchElement] = []
    ) {
        self.schemaVersion = schemaVersion
        self.canvasSize = canvasSize
        self.elements = elements
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case canvasSize
        case elements
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        self.canvasSize = try container.decode(SketchSize.self, forKey: .canvasSize)
        var elementsContainer = try container.nestedUnkeyedContainer(forKey: .elements)
        var decoded: [SketchElement] = []
        while !elementsContainer.isAtEnd {
            if let el = try? elementsContainer.decode(SketchElement.self) {
                decoded.append(el)
            } else {
                _ = try? elementsContainer.decode(SkippedElement.self)
            }
        }
        self.elements = decoded
    }

    public var visibleElements: [SketchElement] {
        elements.filter { !$0.isEraser }
    }

    public var hasEraserStrokes: Bool {
        elements.contains(where: \.isEraser)
    }

    public var isEmpty: Bool {
        visibleElements.isEmpty
    }

    public var searchableText: String {
        elements.compactMap { $0.text }.joined(separator: " ")
    }
}

private struct SkippedElement: Decodable {}
