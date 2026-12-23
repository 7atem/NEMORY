import CoreGraphics
import Foundation
import ImageIO
import os
import Vision

/// Reads text in images, for every way of importing.
///
/// On iOS 27 the older `VNRecognizeTextRequest` can stall or return nothing without an error, so
/// iOS 18 and later use `RecognizeTextRequest`. Each attempt has a time limit, because a stalled
/// request never returns and cannot be cancelled.
enum TextReader {
    struct Line: Sendable {
        let text: String
        /// Normalized, with the origin at the top left.
        let rect: CGRect
        let confidence: Float
    }

    /// Order matters: with English first Vision reads no Arabic; Arabic first reads both languages.
    static let languages = ["ar-SA", "en-US"]

    /// The first request after installing can take half a minute while iOS prepares its model.
    private static let accurateLimit: Double = 40
    private static let fastLimit: Double = 10
    private static let maxStalls = 2
    private static let stalls = OSAllocatedUnfairLock(initialState: 0)

    static func read(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) async -> [Line] {
        guard #available(iOS 18.0, *) else {
            return await readWithOlderRequest(image, orientation: orientation)
        }
        if stalls.withLock({ $0 < maxStalls }) {
            let attempt = await withTimeLimit(accurateLimit) {
                await read(image, orientation: orientation, level: .accurate)
            }
            switch attempt {
            case .finished(let lines?): if !lines.isEmpty { return lines }
            case .finished(nil): break
            case .timedOut: stalls.withLock { $0 += 1 }
            }
        }
        // The fast level turns Arabic into text like "L>J40 l oJ9>L9", so such lines are dropped.
        let fallback = await withTimeLimit(fastLimit) {
            await read(image, orientation: orientation, level: .fast)
        }
        guard case .finished(let lines?) = fallback else { return [] }
        return lines.filter { line in
            line.confidence >= 0.5 && line.text.filter(\.isLetter).count >= 3
                && !line.text.contains { "<>".contains($0) }
        }
    }

    /// Nil when the request fails; empty when the image has no text.
    @available(iOS 18.0, *)
    private static func read(
        _ image: CGImage,
        orientation: CGImagePropertyOrientation,
        level: RecognizeTextRequest.RecognitionLevel
    ) async -> [Line]? {
        var request = RecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = true
        request.recognitionLanguages = (level == .fast ? ["en-US"] : languages).map { Locale.Language(identifier: $0) }
        guard let observations = try? await request.perform(on: image, orientation: orientation) else { return nil }
        return observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return line(candidate.string, box: observation.boundingBox.cgRect, confidence: candidate.confidence)
        }
    }

    private static func readWithOlderRequest(_ image: CGImage, orientation: CGImagePropertyOrientation) async -> [Line] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let lines: [Line] = autoreleasepool {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.usesLanguageCorrection = true
                    request.recognitionLanguages = languages
                    try? VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:]).perform([request])
                    return (request.results ?? []).compactMap { observation in
                        guard let candidate = observation.topCandidates(1).first else { return nil }
                        return line(candidate.string, box: observation.boundingBox, confidence: candidate.confidence)
                    }
                }
                continuation.resume(returning: lines)
            }
        }
    }

    private static func line(_ text: String, box: CGRect, confidence: Float) -> Line? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let rect = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        return Line(text: text, rect: rect, confidence: confidence)
    }

    enum Attempt<Value: Sendable>: Sendable {
        case finished(Value)
        case timedOut
    }

    /// Stops waiting after `seconds`. The work itself may still be stuck, so it is left behind.
    static func withTimeLimit<Value: Sendable>(
        _ seconds: Double,
        _ work: @escaping @Sendable () async -> Value
    ) async -> Attempt<Value> {
        let answered = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { continuation in
            let answer: @Sendable (Attempt<Value>) -> Void = { attempt in
                let isFirst = answered.withLock { done in
                    defer { done = true }
                    return !done
                }
                if isFirst { continuation.resume(returning: attempt) }
            }
            Task.detached(priority: .userInitiated) { answer(.finished(await work())) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { answer(.timedOut) }
        }
    }
}
