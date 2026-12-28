// record <pid> <out.mov> <seconds>: films the place on the screen where the largest window of a program is, without the pointer.
// That window has to be in front. Prints the time of the first picture, so that the film can be cut to the moment a scene begins.
import AppKit
import AVFoundation
import Foundation
import ScreenCaptureKit

final class Film: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let writer: AVAssetWriter, input: AVAssetWriterInput
    private(set) var began: CMTime?
    var last = CMTime.zero, count = 0

    init(_ url: URL, _ size: CGSize) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // Ten times the rate of the final film, which is made from this. ProRes would take gigabytes.
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 120_000_000, AVVideoExpectedSourceFrameRateKey: 60]])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        super.init()
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, b.isValid, let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let t = b.presentationTimeStamp
        if began == nil {
            began = t
            writer.startWriting()
            writer.startSession(atSourceTime: t)
            let age = CMClockGetTime(CMClockGetHostTimeClock()).seconds - t.seconds
            print("film begins \(Date.now.timeIntervalSince1970 - age)")
        }
        if input.isReadyForMoreMediaData { input.append(b); last = t; count += 1 } else { print("dropped a picture") }
    }
    func stream(_ stream: SCStream, didStopWithError error: any Error) { print("stopped: \(error)") }
}

@main struct Record {
    static func main() async throws {
        // Connects to the window server, which the capture needs.
        _ = await NSApplication.shared
        let a = CommandLine.arguments
        guard a.count == 4, let pid = Int32(a[1]), let seconds = Double(a[3]) else { print("record <pid> <out.mov> <seconds>"); exit(2) }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let w = content.windows.filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 }).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { print("no window"); exit(1) }
        let c = SCStreamConfiguration(), size = CGSize(width: w.frame.width * 2, height: w.frame.height * 2)
        (c.width, c.height) = (Int(size.width), Int(size.height))
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        (c.showsCursor, c.ignoreShadowsDisplay, c.captureResolution, c.queueDepth) = (false, true, .best, 8)
        c.colorSpaceName = CGColorSpace.sRGB
        c.pixelFormat = kCVPixelFormatType_32BGRA
        // A film of the window by itself would show the system's sign for sharing in place of the window's buttons, so this is a film of
        // the display, cut to the window.
        guard let display = content.displays.first(where: { $0.frame.intersects(w.frame) }) else { print("no display"); exit(1) }
        c.sourceRect = w.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let film = try Film(URL(filePath: a[2]), size), stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: c, delegate: film)
        try stream.addStreamOutput(film, type: .screen, sampleHandlerQueue: DispatchQueue(label: "film"))
        try await stream.startCapture()
        try await Task.sleep(for: .seconds(seconds))
        try await stream.stopCapture()
        guard film.began != nil else { print("no pictures"); exit(1) }
        film.input.markAsFinished()
        await film.writer.finishWriting()
        print("\(film.count) pictures, \(Int(size.width)) x \(Int(size.height))")
    }
}
