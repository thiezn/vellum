import CoreGraphics
import CoreText
import Foundation
import Geometry
import SceneCore
import StageEngine

/// A construction guide on paper: the subject, one page for every step, and the whole construction to compare with.
public struct Guide: Sendable {
    public var title: String
    /// What to aim for, and how.
    public var goal: String, task: String
    /// What to look for in the drawing, and what often goes wrong.
    public var lookFor: [String], mistakes: [String]
    public var scene: SceneSpec
    public var stages: [Stage], kinds: [StageKind]
    /// The rendered subject.
    public var subject: CGImage?

    public init(title: String, goal: String = "", task: String = "", lookFor: [String] = [], mistakes: [String] = [], scene: SceneSpec, stages: [Stage], kinds: [StageKind], subject: CGImage? = nil) {
        (self.title, self.goal, self.task, self.lookFor, self.mistakes, self.scene, self.stages, self.kinds, self.subject) = (title, goal, task, lookFor, mistakes, scene, stages, kinds, subject)
    }

    /// Paper sizes in points.
    public enum Paper: Sendable {
        case a4, letter
        public static var usual: Paper { ["US", "CA", "MX", "PH", "CL", "CO"].contains(Locale.current.region?.identifier ?? "") ? .letter : .a4 }
        var size: CGSize { switch self { case .a4: CGSize(width: 595, height: 842); case .letter: CGSize(width: 612, height: 792) } }
    }

    private static let ink = CGColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1), soft = CGColor(srgbRed: 0.42, green: 0.41, blue: 0.40, alpha: 1), red = CGColor(srgbRed: 0.66, green: 0.25, blue: 0.16, alpha: 1)

    public func pdf(paper: Paper = .usual) -> Data? {
        // A wide picture gets a wide page.
        let aspect = scene.camera.frame.aspect, s = paper.size, size = aspect > 1.15 ? CGSize(width: s.height, height: s.width) : s
        var box = CGRect(origin: .zero, size: size)
        let data = NSMutableData(), info = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Vellum"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let c = CGContext(consumer: consumer, mediaBox: &box, info) else { return nil }
        let count = stages.count + 2
        for page in 0..<count {
            c.beginPDFPage(nil)
            // Down is positive, as on the plate.
            c.translateBy(x: 0, y: size.height)
            c.scaleBy(x: 1, y: -1)
            draw(page, of: count, in: box, c)
            c.endPDFPage()
        }
        c.closePDF()
        return data as Data
    }

    private func draw(_ page: Int, of count: Int, in box: CGRect, _ c: CGContext) {
        let margin = 42.0, area = box.insetBy(dx: margin, dy: margin), isWide = box.width > box.height
        let first = page == 0, last = page == count - 1, stage = first || last ? nil : stages[page - 1]
        // The text stands beside a wide picture and above a tall one.
        let column = isWide ? 190.0 : area.width
        var y = area.minY
        func write(_ s: String, _ size: Double, bold: Bool = false, _ colour: CGColor = Self.ink, after: Double = 8) {
            guard !s.isEmpty else { return }
            y += Self.text(s, size, bold: bold, colour, at: CGPoint(x: area.minX, y: y), width: column, c) + after
        }
        func list(_ heading: String, _ items: [String]) {
            guard !items.isEmpty else { return }
            write(heading, 10, bold: true, Self.red, after: 3)
            for i in items { write(i, 10, after: 3) }
            y += 7
        }
        if first {
            write(title, 23, bold: true, after: 10)
            write(goal, 12.5, bold: true)
            write(task, 11.5, after: 14)
            if isWide { list("Look for", lookFor); list("Often goes wrong", mistakes) }
        } else if let stage {
            write("Step \(page) of \(stages.count)", 10, bold: true, Self.red, after: 3)
            write(stage.title, 19, bold: true)
            write(stage.note, 11.5, after: 14)
            let details = stage.callouts.filter { !$0.detail.isEmpty }.map { "\($0.text): \($0.detail)" }
            if isWide { for d in details.prefix(5) { write(d, 9.5, Self.soft, after: 5) } }
        } else {
            write("Compare", 19, bold: true)
            write("Lay your drawing next to this page. Check the outer shape first, then the angles, then the smaller parts. Note one thing that works and one thing to change next time.", 11.5, after: 14)
            if !isWide { y += 2 }
        }
        let foot = 18.0, notes = first && !isWide && !(lookFor.isEmpty && mistakes.isEmpty) ? 118.0 : 0
        let free = isWide ? CGRect(x: area.minX + column + 26, y: area.minY, width: area.width - column - 26, height: area.height - foot)
            : CGRect(x: area.minX, y: y, width: area.width, height: area.maxY - foot - y - notes)
        let aspect = scene.camera.frame.aspect, h = min(free.height, free.width / aspect)
        let plate = CGRect(x: free.midX - h * aspect / 2, y: isWide ? free.minY : free.minY + (free.height - h) * 0.3, width: h * aspect, height: h)

        c.saveGState()
        c.clip(to: plate)
        if first, let subject {
            c.saveGState()
            c.translateBy(x: plate.minX, y: plate.maxY)
            c.scaleBy(x: 1, y: -1)
            c.interpolationQuality = .high
            c.draw(subject, in: CGRect(origin: .zero, size: plate.size))
            c.restoreGState()
        } else if first {
            for s in stages { PlateRenderer.draw(s.strokes, in: c, rect: plate) }
        } else if let stage {
            // Earlier steps stay on the sheet, lighter.
            let i = page - 1
            if kinds[i] != .thumbnails && kinds[i] != .formats {
                for k in 0..<i where kinds[k].staysOnSheet { PlateRenderer.draw(stages[k].strokes, in: c, rect: plate, opacity: kinds[k] == .contour ? 0.8 : k == i - 1 ? 0.42 : 0.26) }
            }
            PlateRenderer.draw(stage.strokes, in: c, rect: plate)
        } else {
            for (k, s) in stages.enumerated() where kinds[k].staysOnSheet || k == stages.count - 1 { PlateRenderer.draw(s.strokes, in: c, rect: plate, opacity: kinds[k] == .contour ? 1 : 0.7) }
        }
        c.restoreGState()
        if let stage, !stage.callouts.isEmpty { PlateRenderer.draw(stage.callouts, in: c, rect: plate, fontSize: 8.5) }
        c.setStrokeColor(Self.soft.copy(alpha: 0.5) ?? Self.soft)
        c.setLineWidth(0.5)
        c.stroke(plate)
        if notes > 0 {
            // Two columns under the picture.
            let top = area.maxY - foot - notes + 14, half = (area.width - 24) / 2
            for (k, (heading, items)) in [("Look for", lookFor), ("Often goes wrong", mistakes)].enumerated() where !items.isEmpty {
                let x = area.minX + Double(k) * (half + 24)
                var at = top
                at += Self.text(heading, 10, bold: true, Self.red, at: CGPoint(x: x, y: at), width: half, c) + 3
                for i in items { at += Self.text(i, 10, bold: false, Self.ink, at: CGPoint(x: x, y: at), width: half, c) + 3 }
            }
        }
        _ = Self.text("Vellum", 8.5, bold: false, Self.soft, at: CGPoint(x: area.minX, y: area.maxY - 10), width: 200, c)
        _ = Self.text("\(page + 1) / \(count)", 8.5, bold: false, Self.soft, at: CGPoint(x: area.maxX - 40, y: area.maxY - 10), width: 40, right: true, c)
    }

    /// Draws text from a top left corner and returns its height.
    private static func text(_ s: String, _ size: Double, bold: Bool, _ colour: CGColor, at p: CGPoint, width: Double, right: Bool = false, _ c: CGContext) -> Double {
        let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        var alignment = right ? CTTextAlignment.right : .left, space = size * 0.18
        let style = withUnsafeBytes(of: &alignment) { a in withUnsafeBytes(of: &space) { b in
            [CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: a.baseAddress!), CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<Double>.size, value: b.baseAddress!)].withUnsafeBufferPointer { CTParagraphStyleCreate($0.baseAddress!, 2) }
        } }
        let words = NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour, NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style])
        let setter = CTFramesetterCreateWithAttributedString(words), need = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: width, height: 2000), nil), height = need.height.rounded(.up) + 1
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: width, height: height), transform: nil), nil)
        c.saveGState()
        c.translateBy(x: p.x, y: p.y + height)
        c.scaleBy(x: 1, y: -1)
        c.textMatrix = .identity
        CTFrameDraw(frame, c)
        c.restoreGState()
        return height
    }
}
