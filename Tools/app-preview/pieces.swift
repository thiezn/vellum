// pieces <folder> <beats of every scene, with commas> <captions...>: what the App Store preview needs beside the films of the app:
// ground.png (paper with the shadow of the window), mask.png (round corners), caption0.png ... and music.wav, written for this film.
import AppKit
import AVFoundation

let a = CommandLine.arguments
guard a.count > 3 else { print("pieces <folder> <beats> <captions...>"); exit(2) }
let folder = URL(filePath: a[1]), beats = a[2].split(separator: ",").map { Int($0)! }, captions = Array(a[3...])
/// The window in the picture, from the bottom left. edit.sh lays the film in the same place.
let frame = CGRect(x: 192, y: 44, width: 1536, height: 864), radius = 32.0

func picture(_ name: String, _ size: CGSize, _ draw: (CGContext) -> Void) throws {
    let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    draw(c)
    try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
}

func colour(_ hex: Int, _ alpha: Double = 1) -> NSColor { NSColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha) }
let ink = colour(0x26262A), sanguine = colour(0xB4472E)

try picture("ground.png", CGSize(width: 1920, height: 1080)) { c in
    NSGradient(starting: colour(0xE2D8C5), ending: colour(0xEFE8DA))!.draw(in: CGRect(x: 0, y: 0, width: 1920, height: 1080), angle: 90)
    let shape = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
    for (blur, dy, dark) in [(50.0, -16.0, 0.28), (8, -2, 0.2)] {
        c.setShadow(offset: CGSize(width: 0, height: dy), blur: blur, color: colour(0x2A1E10, dark).cgColor)
        c.addPath(shape)
        c.setFillColor(.white)
        c.fillPath()
    }
}
try picture("mask.png", frame.size) { c in
    c.setFillColor(.black)
    c.fill(CGRect(origin: .zero, size: frame.size))
    c.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerWidth: radius, cornerHeight: radius, transform: nil))
    c.setFillColor(.white)
    c.fillPath()
}
for (i, caption) in captions.enumerated() {
    // Words between stars get the colour of red chalk.
    let text = NSMutableAttributedString(), serif = NSFont.systemFont(ofSize: 60, weight: .semibold).fontDescriptor.withDesign(.serif)!
    for (k, part) in caption.split(separator: "*", omittingEmptySubsequences: false).enumerated() {
        text.append(NSAttributedString(string: String(part), attributes: [.font: NSFont(descriptor: serif, size: 60)!, .foregroundColor: k % 2 == 1 ? sanguine : ink]))
    }
    let size = text.size()
    if size.width > 1800 { print("too wide: \(caption)"); exit(1) }
    try picture("caption\(i).png", CGSize(width: 1920, height: 172)) { _ in text.draw(at: CGPoint(x: (1920 - size.width) / 2, y: (172 - size.height) / 2 - 2)) }
}

// Music: broken chords, a bass and a soft beat, at 100 beats a minute. A scene begins on a chord.
let rate = 48000.0, beat = 0.6, count = Int(Double(beats.reduce(0, +)) * beat * rate)
var left = [Double](repeating: 0, count: count), right = left
func add(_ time: Double, _ seconds: Double, pan: Double = 0, _ wave: (Double) -> Double) {
    let from = Int(time * rate)
    for i in max(from, 0)..<max(min(from + Int(seconds * rate), count), max(from, 0)) {
        let y = wave(Double(i - from) / rate)
        left[i] += y * (1 - pan) / 2
        right[i] += y * (1 + pan) / 2
    }
}
func pitch(_ note: Int) -> Double { 440 * pow(2, Double(note - 69) / 12) }
func pluck(_ note: Int, _ time: Double, _ loud: Double, pan: Double) {
    let f = pitch(note)
    add(time, 2.6, pan: pan) { t in
        var y = 0.0
        for h in 1...6 { y += sin(2 * .pi * f * Double(h) * (1 + 0.0004 * Double(h * h)) * t) * exp(-t * (1.6 + 1.5 * Double(h))) / pow(Double(h), 1.5) }
        return y * loud * min(t / 0.004, 1) * min((2.6 - t) / 0.2, 1)
    }
}
// D major: a bass note and four above it.
let chords = [[38, 62, 66, 69, 76], [35, 62, 66, 69, 74], [43, 59, 62, 66, 74], [45, 61, 64, 69, 76], [42, 62, 66, 69, 78], [35, 61, 66, 69, 74], [43, 62, 66, 71, 78], [45, 62, 64, 69, 76],
              [40, 62, 67, 71, 78], [43, 62, 66, 71, 74], [35, 62, 66, 69, 78], [45, 61, 64, 69, 76], [38, 62, 66, 69, 74]]
var first = 0, next = 0
for (scene, n) in beats.enumerated() {
    let isLast = scene == beats.count - 1, parts = isLast ? [n] : [(n + 1) / 2, n / 2]
    var b = first
    for m in parts {
        let c = chords[next % chords.count], t0 = Double(b) * beat, length = Double(m) * beat
        next += 1
        add(t0, length + 0.3) { t in (sin(2 * .pi * pitch(c[0]) * t) + 0.35 * sin(4 * .pi * pitch(c[0]) * t)) * 0.3 * min(t / 0.015, 1) * exp(-t * 0.8) * min((length + 0.3 - t) / 0.3, 1) }
        for (k, note) in c.dropFirst().enumerated() {
            for (d, pan) in [(0.9985, -0.7), (1.0015, 0.7)] {
                add(t0, length + 0.6, pan: pan) { t in sin(2 * .pi * pitch(note - 12) * d * t + Double(k)) * 0.035 * min(t / 0.5, 1) * min((length + 0.6 - t) / 0.6, 1) }
            }
        }
        if isLast { for (k, note) in c.dropFirst().enumerated() { pluck(note, t0 + Double(k) * 0.07, 0.3, pan: Double(k) * 0.3 - 0.45) } } else {
            for e in 0..<(2 * m) {
                let k = [1, 2, 3, 4, 3, 2, 4, 3][e % 8]
                pluck(c[k], t0 + Double(e) * beat / 2, e == 0 ? 0.36 : e % 2 == 0 ? 0.26 : 0.2, pan: Double(k) * 0.3 - 0.75)
            }
            if scene > 0 { for q in 0..<m {
                let t1 = t0 + Double(q) * beat
                add(t1, 0.25) { t in sin(2 * .pi * (48 * t + 5 * (1 - exp(-t * 30)))) * exp(-t * 16) * 0.42 }
                var held = 0.0
                add(t1 + beat / 2, 0.07, pan: 0.3) { t in let x = Double.random(in: -1...1); defer { held = x }; return (x - held) * exp(-t * 70) * 0.05 }
            } }
        }
        b += m
    }
    first += n
}
// A room: echoes that die out, other ones left than right.
func room(_ dry: [Double], _ delays: [Int]) -> [Double] {
    var wet = [Double](repeating: 0, count: count)
    for d in delays {
        var line = [Double](repeating: 0, count: d), low = 0.0
        for i in 0..<count {
            let out = line[i % d]
            low += (out - low) * 0.35
            line[i % d] = dry[i] + low * 0.8
            wet[i] += out / Double(delays.count)
        }
    }
    return wet
}
let l = room(left, [1931, 2473, 3011, 3583]), r = room(right, [2027, 2539, 3163, 3467])
for i in 0..<count { left[i] += l[i] * 0.35; right[i] += r[i] * 0.35 }
let peak = max(left.map(abs).max()!, right.map(abs).max()!)
let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!, buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
buffer.frameLength = AVAudioFrameCount(count)
for i in 0..<count {
    let fade = min(Double(count - i) / rate / 0.9, 1) * 0.7 / peak
    buffer.floatChannelData![0][i] = Float(left[i] * fade)
    buffer.floatChannelData![1][i] = Float(right[i] * fade)
}
try AVAudioFile(forWriting: folder.appending(path: "music.wav"), settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24]).write(from: buffer)
