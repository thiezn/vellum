import AVFoundation
import Analysis
import CoreGraphics
import CoreText
import CoreVideo
import Foundation
import Geometry

/// Makes a film of drawings of one kind, from the first to the latest.
public struct TimeLapse: Sendable {
    public struct Shot: Sendable {
        public var date: Date
        /// The stored page.
        public var page: Data
        public init(date: Date, page: Data) { (self.date, self.page) = (date, page) }
    }
    public enum Failure: LocalizedError {
        case tooFew, unreadable, writing(String)
        public var errorDescription: String? {
            switch self {
            case .tooFew: "A time-lapse needs at least two drawings."
            case .unreadable: "The pages could not be read."
            case .writing(let why): "The video could not be written. \(why)"
            }
        }
    }

    public var title: String
    public var shots: [Shot]
    /// How long each drawing stays, in seconds, with the change to the next.
    public var hold: Double
    public var fade: Double { min(0.35, hold * 0.4) }
    public static let rate = 30
    /// The last drawing stays a little, to look at.
    public static let ending = 1.5

    public init(title: String, shots: [Shot], hold: Double = 0.9) {
        self.title = title
        self.shots = shots.sorted { $0.date < $1.date }
        self.hold = hold.clamped(0.1, 5)
    }

    public var seconds: Double { Double(shots.count) * hold + Self.ending }

    /// Writes an H.264 file. `progress` runs from 0 to 1.
    @concurrent public func write(to url: URL, height: Int = 1440, progress: @Sendable (Double) async -> Void = { _ in }) async throws {
        guard shots.count > 1, let first = shots.first, let last = shots.last else { throw Failure.tooFew }
        try? FileManager.default.removeItem(at: url)
        // Upright or on its side, as most of the pages are.
        let wide = shots.compactMap { PagePhoto.decode($0.page, maxSide: 64) }.count { $0.width > $0.height } * 2 > shots.count
        let size = wide ? (width: height, height: height * 3 / 4) : (width: height * 3 / 4, height: height)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
                                                                           AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
        let format = CVPixelBufferCreationAttributes(pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA), size: CVImageSize(width: size.width, height: size.height))
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: format)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        let stage = Slide(title: title, width: size.width, height: size.height, first: first.date, last: last.date)
        func picture(_ i: Int) throws -> CGImage {
            guard let p = PagePhoto.decode(shots[i].page, maxSide: height) else { throw Failure.unreadable }
            return p
        }
        do {
            var now = try picture(0), next: CGImage? = try picture(1)
            for i in shots.indices {
                try Task.checkCancellation()
                let start = Int((Double(i) * hold * Double(Self.rate)).rounded()), end = i == shots.count - 1 ? Int((seconds * Double(Self.rate)).rounded()) : Int((Double(i + 1) * hold * Double(Self.rate)).rounded())
                let change = Int(fade * Double(Self.rate))
                for frame in start..<end {
                    let t = next == nil ? 0 : Double(frame - (end - change) + 1) / Double(change + 1), blend = t.clamped(0, 1)
                    // A still picture needs one frame; the next one ends it.
                    if frame > start, blend == 0, frame < end - change || next == nil, (frame - start) % 15 != 0, frame < end - 1 { continue }
                    var buffer = try CVMutablePixelBuffer(format)
                    stage.draw(now, next, blend, date: shots[i].date, nextDate: next == nil ? nil : shots[i + 1].date, number: i + 1, of: shots.count, into: &buffer)
                    try await receiver.append(CVReadOnlyPixelBuffer(buffer), with: CMTime(value: Int64(frame), timescale: Int32(Self.rate)))
                }
                if let n = next { now = n }
                next = i + 2 < shots.count ? try picture(i + 2) : nil
                await progress(Double(i + 1) / Double(shots.count))
            }
            receiver.finish()
            writer.endSession(atSourceTime: CMTime(value: Int64((seconds * Double(Self.rate)).rounded()), timescale: Int32(Self.rate)))
            await writer.finishWriting()
            if writer.status != .completed { throw Failure.writing(writer.error?.localizedDescription ?? "") }
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

/// The look of one frame: the page on a warm ground, the date below it, and a line that shows where in time it is.
private struct Slide {
    let title: String, width: Int, height: Int, first: Date, last: Date
    private let ground = CGColor(srgbRed: 0.93, green: 0.915, blue: 0.885, alpha: 1), ink = CGColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1), accent = CGColor(srgbRed: 0.71, green: 0.27, blue: 0.19, alpha: 1)

    init(title: String, width: Int, height: Int, first: Date, last: Date) {
        (self.title, self.width, self.height, self.first, self.last) = (title, width, height, first, last)
    }

    func draw(_ now: CGImage, _ next: CGImage?, _ blend: Double, date: Date, nextDate: Date?, number: Int, of count: Int, into buffer: inout CVMutablePixelBuffer) {
        let w = Double(width), h = Double(height), u = min(w, h) / 100
        buffer.accessUnsafeMutableRawPlaneBytes { planes in
            guard let plane = planes.first, let space = CGColorSpace(name: CGColorSpace.itur_709),
                  let c = CGContext(data: plane.bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: plane.bytes.count / height, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
            c.setFillColor(ground)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let room = CGRect(x: 5 * u, y: 15 * u, width: w - 10 * u, height: h - 20 * u)
            page(c, now, room, 1)
            if let next, blend > 0 {
                // The old sheet has to go as well when the new one is smaller.
                c.setAlpha(blend)
                c.setFillColor(ground)
                c.fill(CGRect(x: 0, y: room.minY - 2 * u, width: w, height: h))
                page(c, next, room, blend)
                c.setAlpha(1)
            }
            let shown = blend > 0.5 ? nextDate ?? date : date, n = blend > 0.5 && nextDate != nil ? number + 1 : number
            text(c, title, 3.2 * u, V2(5 * u, 8.6 * u), .left)
            text(c, "\(shown.formatted(.dateTime.day().month(.wide).year()))", 3.2 * u, V2(w - 5 * u, 8.6 * u), .right)
            text(c, "\(n) of \(count)", 2.2 * u, V2(5 * u, 2.2 * u), .left, 0.6)
            let span = max(last.timeIntervalSince(first), 1), a = date.timeIntervalSince(first) / span, b = (nextDate ?? date).timeIntervalSince(first) / span, x = a + (b - a) * blend
            c.setFillColor(ink.copy(alpha: 0.15) ?? ink)
            c.fill(CGRect(x: 5 * u, y: 6 * u, width: w - 10 * u, height: 0.5 * u))
            c.setFillColor(accent)
            c.fill(CGRect(x: 5 * u, y: 6 * u, width: (w - 10 * u) * x, height: 0.5 * u))
            c.fillEllipse(in: CGRect(x: 5 * u + (w - 10 * u) * x - 0.9 * u, y: 5.35 * u, width: 1.8 * u, height: 1.8 * u))
        }
    }

    private func page(_ c: CGContext, _ image: CGImage, _ room: CGRect, _ opacity: Double) {
        let k = min(room.width / Double(image.width), room.height / Double(image.height)), size = CGSize(width: Double(image.width) * k, height: Double(image.height) * k)
        let r = CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -4), blur: 18, color: CGColor(gray: 0, alpha: 0.25 * opacity))
        c.interpolationQuality = .high
        c.draw(image, in: r)
        c.restoreGState()
    }

    private enum Side { case left, right }
    private func text(_ c: CGContext, _ s: String, _ size: Double, _ at: V2, _ side: Side, _ opacity: Double = 1) {
        let font = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink.copy(alpha: opacity) ?? ink]))
        c.textPosition = CGPoint(x: side == .left ? at.x : at.x - CTLineGetTypographicBounds(line, nil, nil, nil), y: at.y)
        CTLineDraw(line, c)
    }
}
