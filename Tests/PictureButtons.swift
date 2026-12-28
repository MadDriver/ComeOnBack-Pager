//
//  PictureButtons.swift
//  ComeOnBackPagerTests
//
//  Finds a button in a picture by the words on it: its frame is the evenly filled shape
//  around them, whatever lies on top of it.
//

import CoreGraphics
import Foundation
import Vision

struct PictureButtons {
    private let words: [(text: String, box: CGRect)]
    private let width: Int
    private let height: Int
    private let pixels: [UInt8]

    /// `size` is in points, as are all frames.
    init(_ image: CGImage, size: CGSize) throws {
        let (width, height) = (Int(size.width), Int(size.height))
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        words = (request.results ?? []).compactMap { line in
            guard let text = line.topCandidates(1).first?.string else { return nil }
            let box = line.boundingBox // in fractions, from the bottom left
            return (text, CGRect(
                x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                width: box.width * size.width, height: box.height * size.height
            ))
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        (self.width, self.height, self.pixels) = (width, height, pixels)
    }

    var text: String { words.map(\.text).joined(separator: " | ") }

    /// The frame of the button whose words match, or nil if no such words are in the picture.
    func frame(where matches: (String) -> Bool) -> CGRect? {
        guard let box = words.first(where: { matches($0.text) })?.box else { return nil }
        return filledShape(at: Int(box.midX), Int(box.minY) - 3)
    }

    /// The evenly filled shape there. Where nothing is drawn, that is the background.
    func shape(at point: CGPoint) -> CGRect? { filledShape(at: Int(point.x), Int(point.y)) }

    /// Red, green and blue.
    func color(at point: CGPoint) -> [UInt8] {
        let start = (Int(point.y) * width + Int(point.x)) * 4
        return Array(pixels[start..<start + 3])
    }

    /// Where the words are that match.
    func box(where matches: (String) -> Bool) -> CGRect? {
        words.first(where: { matches($0.text) })?.box
    }

    /// How high the words are that match, in points.
    func height(where matches: (String) -> Bool) -> CGFloat? {
        words.first(where: { matches($0.text) })?.box.height
    }

    /// How well the words on a button stand out from its fill, as a contrast ratio: the
    /// fill is what lies just above the words, the ink whatever among them differs most.
    func contrast(where matches: (String) -> Bool) -> Double? {
        guard let box = words.first(where: { matches($0.text) })?.box else { return nil }
        let above = (x: Int(box.midX), y: Int(box.minY) - 3)
        guard (0..<width).contains(above.x), (0..<height).contains(above.y) else { return nil }
        let fill = luminance(at: above.x, above.y)
        var best = 1.0
        for y in max(0, Int(box.minY))..<min(height, Int(box.maxY)) {
            for x in max(0, Int(box.minX))..<min(width, Int(box.maxX)) {
                let ink = luminance(at: x, y)
                best = max(best, (max(fill, ink) + 0.05) / (min(fill, ink) + 0.05))
            }
        }
        return best
    }

    private func luminance(at x: Int, _ y: Int) -> Double {
        let linear = (0..<3).map { channel -> Double in
            let value = Double(pixels[(y * width + x) * 4 + channel]) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    /// The box around all points connected to this one that have its color.
    private func filledShape(at x: Int, _ y: Int) -> CGRect? {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return nil }
        let color = (0..<3).map { Int(pixels[(y * width + x) * 4 + $0]) }
        var seen = [Bool](repeating: false, count: width * height)
        var next = [y * width + x]
        var (left, right, top, bottom) = (x, x, y, y)
        seen[next[0]] = true
        while let point = next.popLast() {
            let (x, y) = (point % width, point / width)
            (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y))
            for (x, y) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                guard (0..<width).contains(x), (0..<height).contains(y) else { continue }
                let point = y * width + x
                guard !seen[point], (0..<3).allSatisfy({ abs(Int(pixels[point * 4 + $0]) - color[$0]) <= 6 }) else { continue }
                seen[point] = true
                next.append(point)
            }
        }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }
}
