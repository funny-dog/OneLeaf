import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AppKit

public enum SketchRenderer {
    public static let defaultAutoCropPadding: CGFloat = 28

    private static func geometricContentBounds(for document: SketchDocument) -> CGRect {
        var unionRect = CGRect.null
        for element in document.visibleElements {
            let eb = element.boundingBox
            if !eb.isEmpty {
                unionRect = unionRect.union(eb)
            }
        }
        return unionRect
    }

    /// Scans rendered alpha in a 1x transparent bitmap to find the tight bounds of actually visible pixels.
    private static func visiblePixelBounds(for document: SketchDocument, within contentBounds: CGRect) -> CGRect? {
        let scanRect = contentBounds.integral
        let width = Int(scanRect.width)
        let height = Int(scanRect.height)
        guard width > 0, height > 0 else { return nil }

        // Cap scan buffer size on extreme canvases while preserving accuracy via uniform downscale.
        let maxDim: CGFloat = 2048
        let scale = min(1.0, maxDim / CGFloat(max(width, height)))
        let pixelWidth = max(1, Int(ceil(scanRect.width * scale)))
        let pixelHeight = max(1, Int(ceil(scanRect.height * scale)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return scanRect
        }

        ctx.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -scanRect.origin.x, y: -scanRect.origin.y)
        drawElements(document.elements, in: ctx, layerRect: scanRect)
        ctx.restoreGState()

        guard let rawData = ctx.data else { return scanRect }
        let bytesPerRow = ctx.bytesPerRow
        let pixels = rawData.bindMemory(to: UInt8.self, capacity: bytesPerRow * pixelHeight)

        var minX = pixelWidth
        var maxX = -1
        var minY = pixelHeight
        var maxY = -1

        for y in 0..<pixelHeight {
            let rowOffset = y * bytesPerRow
            for x in 0..<pixelWidth {
                if pixels[rowOffset + x * 4 + 3] > 0 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        guard maxX >= minX, maxY >= minY else { return nil }

        // Bitmap row 0 is at the top of the image (matching flipped canvas origin.y).
        let invScale = 1.0 / scale
        return CGRect(
            x: scanRect.origin.x + CGFloat(minX) * invScale,
            y: scanRect.origin.y + CGFloat(minY) * invScale,
            width: CGFloat(maxX - minX + 1) * invScale,
            height: CGFloat(maxY - minY + 1) * invScale
        )
    }

    /// Returns true if the document still has any non-erased visible pixels.
    public static func hasVisibleContent(in document: SketchDocument) -> Bool {
        let geoBounds = geometricContentBounds(for: document)
        guard !geoBounds.isNull, !geoBounds.isEmpty else { return false }
        guard document.hasEraserStrokes else { return true }
        return visiblePixelBounds(for: document, within: geoBounds) != nil
    }

    /// Computes export bounds: auto-crops tightly around drawn (and non-erased) elements with clean padding.
    public static func exportBounds(
        for document: SketchDocument,
        padding: CGFloat = defaultAutoCropPadding
    ) -> CGRect {
        let unionRect = geometricContentBounds(for: document)
        guard !unionRect.isNull, !unionRect.isEmpty else {
            return CGRect(origin: .zero, size: document.canvasSize.cgSize)
        }

        let effectiveRect: CGRect
        if document.hasEraserStrokes {
            guard let visible = visiblePixelBounds(for: document, within: unionRect) else {
                return CGRect(origin: .zero, size: document.canvasSize.cgSize)
            }
            effectiveRect = visible
        } else {
            effectiveRect = unionRect
        }

        var padded = effectiveRect.insetBy(dx: -padding, dy: -padding)
        if padded.width < 64 {
            let diff = 64 - padded.width
            padded = padded.insetBy(dx: -diff * 0.5, dy: 0)
        }
        if padded.height < 64 {
            let diff = 64 - padded.height
            padded = padded.insetBy(dx: 0, dy: -diff * 0.5)
        }
        return padded.integral
    }

    public static func renderCGImage(
        document: SketchDocument,
        scale: CGFloat = 2.0,
        canvasBackgroundColor: CGColor? = CGColor(red: 1, green: 1, blue: 1, alpha: 1),
        cropPadding: CGFloat = defaultAutoCropPadding
    ) -> CGImage? {
        let bounds = exportBounds(for: document, padding: cropPadding)
        let pixelWidth = max(1, Int(ceil(bounds.width * scale)))
        let pixelHeight = max(1, Int(ceil(bounds.height * scale)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        if let bg = canvasBackgroundColor {
            ctx.setFillColor(bg)
            ctx.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        }

        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)

        drawElements(document.elements, in: ctx, layerRect: bounds)

        ctx.restoreGState()
        return ctx.makeImage()
    }

    public static func renderPNGData(
        document: SketchDocument,
        scale: CGFloat = 2.0,
        canvasBackgroundColor: CGColor? = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    ) -> Data? {
        guard let cgImage = renderCGImage(
            document: document,
            scale: scale,
            canvasBackgroundColor: canvasBackgroundColor
        ) else {
            return nil
        }
        guard let pngData = encodePNG(cgImage) else { return nil }
        return embedSketchMetadata(document, into: pngData)
    }

    public static func isDecodableImage(at url: URL) -> Bool {
        loadCGImage(from: url) != nil
    }

    public static func isDecodableImage(data: Data) -> Bool {
        loadCGImage(from: data) != nil
    }

    public static func loadCGImage(from url: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return loadCGImage(from: data)
    }

    public static func loadCGImage(from data: Data) -> CGImage? {
        guard !data.isEmpty else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary),
              cgImage.width > 0,
              cgImage.height > 0 else {
            return nil
        }
        return cgImage
    }

    public static func encodePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    public static func drawElements(
        _ elements: [SketchElement],
        in ctx: CGContext,
        layerRect: CGRect? = nil
    ) {
        let usesEraser = elements.contains(where: \.isEraser)
        if usesEraser {
            if let rect = layerRect, !rect.isNull, !rect.isEmpty {
                ctx.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
            } else {
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            }
        }
        for element in elements {
            drawElement(element, in: ctx)
        }
        if usesEraser {
            ctx.endTransparencyLayer()
        }
    }

    public static func drawElement(_ element: SketchElement, in ctx: CGContext) {
        let color = cgColor(fromHex: element.colorHex)
        let lineWidth = CGFloat(max(element.lineWidth, 1.0))

        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch element.kind {
        case .freehand:
            guard let pts = element.points, !pts.isEmpty else { break }
            drawFreehandPath(points: pts, lineWidth: lineWidth, in: ctx)

        case .eraser:
            guard let pts = element.points, !pts.isEmpty else { break }
            ctx.setBlendMode(.clear)
            drawFreehandPath(points: pts, lineWidth: lineWidth, in: ctx)

        case .arrow:
            guard let s = element.startPoint?.cgPoint, let e = element.endPoint?.cgPoint else { break }
            ctx.beginPath()
            ctx.move(to: s)
            ctx.addLine(to: e)
            ctx.strokePath()

            let angle = atan2(e.y - s.y, e.x - s.x)
            let headLength = max(12.0, lineWidth * 3.8)
            let headAngle: CGFloat = .pi / 6.2
            let p1 = CGPoint(
                x: e.x - headLength * cos(angle - headAngle),
                y: e.y - headLength * sin(angle - headAngle)
            )
            let p2 = CGPoint(
                x: e.x - headLength * cos(angle + headAngle),
                y: e.y - headLength * sin(angle + headAngle)
            )
            ctx.beginPath()
            ctx.move(to: p1)
            ctx.addLine(to: e)
            ctx.addLine(to: p2)
            ctx.strokePath()

        case .rectangle:
            guard let r = element.rect?.cgRect else { break }
            let corner = min(6, min(r.width, r.height) * 0.15)
            let path = CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil)
            ctx.addPath(path)
            ctx.strokePath()

        case .text:
            guard let text = element.text, !text.isEmpty, let r = element.rect?.cgRect else { break }
            let fontSize = CGFloat(element.fontSize ?? 18)
            let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
            let nsColor = NSColor(cgColor: color) ?? .labelColor
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: nsColor,
                .paragraphStyle: paragraph
            ]
            let attrString = NSAttributedString(string: text, attributes: attrs)
            NSGraphicsContext.saveGraphicsState()
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.current = nsCtx
            attrString.draw(in: r)
            NSGraphicsContext.restoreGraphicsState()
        }

        ctx.restoreGState()
    }

    private static func drawFreehandPath(points pts: [SketchPoint], lineWidth: CGFloat, in ctx: CGContext) {
        if pts.count == 1 {
            let p = pts[0].cgPoint
            let r = lineWidth * 0.5
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        } else if pts.count == 2 {
            ctx.beginPath()
            ctx.move(to: pts[0].cgPoint)
            ctx.addLine(to: pts[1].cgPoint)
            ctx.strokePath()
        } else {
            ctx.beginPath()
            ctx.move(to: pts[0].cgPoint)
            for i in 1..<(pts.count - 1) {
                let current = pts[i].cgPoint
                let next = pts[i + 1].cgPoint
                let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
                ctx.addQuadCurve(to: mid, control: current)
            }
            ctx.addLine(to: pts.last!.cgPoint)
            ctx.strokePath()
        }
    }

    // MARK: - PNG Embedded Sketch Metadata (RFC 2083 iTXt chunk)

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let metadataKeyword = "OneLeafSketch"

    /// Embeds the editable `SketchDocument` JSON inside a standard PNG `iTXt` ancillary chunk before `IEND`.
    public static func embedSketchMetadata(_ document: SketchDocument, into pngData: Data) -> Data {
        guard pngData.count >= 20, pngData.starts(with: pngSignature) else { return pngData }
        guard let jsonData = try? JSONEncoder().encode(document), !jsonData.isEmpty else { return pngData }
        guard let iendOffset = findPNGChunkOffset(named: "IEND", in: pngData) else { return pngData }

        // iTXt layout: keyword\0 + compressionFlag(0) + compressionMethod(0) + languageTag\0 + translatedKeyword\0 + UTF-8 text
        var payload = Data(metadataKeyword.utf8)
        payload.append(contentsOf: [0x00, 0x00, 0x00, 0x00, 0x00])
        payload.append(jsonData)

        let typeBytes = Data("iTXt".utf8)
        var crcInput = Data(capacity: 4 + payload.count)
        crcInput.append(typeBytes)
        crcInput.append(payload)
        let crc = crc32(crcInput)

        var chunk = Data(capacity: 12 + payload.count)
        appendBigEndian(UInt32(payload.count), to: &chunk)
        chunk.append(typeBytes)
        chunk.append(payload)
        appendBigEndian(crc, to: &chunk)

        var result = Data(capacity: pngData.count + chunk.count)
        result.append(pngData[pngData.startIndex..<iendOffset])
        result.append(chunk)
        result.append(pngData[iendOffset..<pngData.endIndex])
        return result
    }

    /// Extracts an embedded `SketchDocument` from a PNG exported by OneLeaf, if present.
    public static func extractSketchMetadata(from pngData: Data) -> SketchDocument? {
        guard pngData.count >= 20, pngData.starts(with: pngSignature) else { return nil }
        let base = pngData.startIndex
        var offset = base + 8
        let end = pngData.endIndex
        let keywordBytes = Array(metadataKeyword.utf8)

        while offset + 12 <= end {
            guard let length = readBigEndianUInt32(from: pngData, at: offset) else { return nil }
            let typeStart = offset + 4
            let dataStart = offset + 8
            let chunkLen = Int(length)
            guard chunkLen >= 0, dataStart + chunkLen + 4 <= end else { return nil }

            let type = String(bytes: pngData[typeStart..<(typeStart + 4)], encoding: .ascii)
            if type == "iTXt" {
                let payload = pngData[dataStart..<(dataStart + chunkLen)]
                if let sepIndex = payload.firstIndex(of: 0x00) {
                    let keySlice = payload[payload.startIndex..<sepIndex]
                    if keySlice.elementsEqual(keywordBytes) {
                        // Expect: \0 + compressionFlag(0) + compressionMethod(0) + lang\0 + translated\0 + text
                        let flagIdx = sepIndex + 1
                        let methodIdx = sepIndex + 2
                        if methodIdx < payload.endIndex,
                           payload[flagIdx] == 0x00,
                           payload[methodIdx] == 0x00 {
                            var cursor = methodIdx + 1
                            if let langEnd = payload[cursor..<payload.endIndex].firstIndex(of: 0x00) {
                                cursor = langEnd + 1
                                if cursor < payload.endIndex,
                                   let transEnd = payload[cursor..<payload.endIndex].firstIndex(of: 0x00) {
                                    let textStart = transEnd + 1
                                    if textStart < payload.endIndex {
                                        let jsonData = Data(payload[textStart..<payload.endIndex])
                                        if let doc = try? JSONDecoder().decode(SketchDocument.self, from: jsonData) {
                                            return doc
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else if type == "IEND" {
                break
            }

            offset = dataStart + chunkLen + 4
        }
        return nil
    }

    private static func findPNGChunkOffset(named target: String, in data: Data) -> Data.Index? {
        let base = data.startIndex
        var offset = base + 8
        let end = data.endIndex
        while offset + 12 <= end {
            guard let length = readBigEndianUInt32(from: data, at: offset) else { return nil }
            let typeStart = offset + 4
            let dataStart = offset + 8
            let chunkLen = Int(length)
            guard chunkLen >= 0, dataStart + chunkLen + 4 <= end else { return nil }
            if String(bytes: data[typeStart..<(typeStart + 4)], encoding: .ascii) == target {
                return offset
            }
            offset = dataStart + chunkLen + 4
        }
        return nil
    }

    private static func readBigEndianUInt32(from data: Data, at offset: Data.Index) -> UInt32? {
        guard offset + 4 <= data.endIndex else { return nil }
        return (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    private static func appendBigEndian(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    private static let crcTable: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    public static func cgColor(fromHex hex: String) -> CGColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return CGColor(red: 0.12, green: 0.14, blue: 0.16, alpha: 1.0)
        }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return CGColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}
