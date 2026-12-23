// Why does text recognition return nothing on this machine? Prints the real errors.
import AppKit
import Vision
import CoreML
func rendered() -> CGImage {
    let size = NSSize(width: 900, height: 500), img = NSImage(size: size)
    img.lockFocus(); NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
    ("Electricity bill\nTotal 1,500 EGP\nفاتورة الكهرباء\nالإجمالي ١٥٠٠ جنيه" as NSString).draw(in: NSRect(x: 30, y: 30, width: 840, height: 440), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
    img.unlockFocus(); return img.cgImage(forProposedRect: nil, context: nil, hints: nil)!
}
@main struct P { static func main() async {
    setvbuf(stdout, nil, _IOLBF, 0)
    let image = rendered()
    let e = VNRecognizeTextRequest()
    print("OS", ProcessInfo.processInfo.operatingSystemVersionString, "revisions", VNRecognizeTextRequest.supportedRevisions.map { $0 }, "default", e.revision)
    print("languages", (try? e.supportedRecognitionLanguages()) ?? [])
    print("compute", (try? e.supportedComputeStageDevices) ?? [:])
    if #available(macOS 15.0, *) {
        print("NEW languages", RecognizeTextRequest().supportedRecognitionLanguages.map { $0.maximalIdentifier })
        for round in 1...2 { for level in [RecognizeTextRequest.RecognitionLevel.accurate, .fast] { for langs in [["ar-SA","en-US"],["en-US","ar-SA"],["en-US"],[]] {
            var r = RecognizeTextRequest(); r.recognitionLevel = level; r.usesLanguageCorrection = true
            if !langs.isEmpty { r.recognitionLanguages = langs.map { Locale.Language(identifier: $0) } }
            let t = Date()
            do { let o = try await r.perform(on: image); print("NEW", round, level, langs, "\(Int(Date().timeIntervalSince(t)*1000))ms", o.compactMap { $0.topCandidates(1).first?.string }) }
            catch { print("NEW", round, level, langs, "ERROR", error) }
        } } }
    }
    do { let r = VNRecognizeTextRequest(); r.revision = VNRecognizeTextRequestRevision2; r.recognitionLevel = .accurate
        print("REV2 languages", (try? r.supportedRecognitionLanguages()) ?? [])
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([r]); print("REV2", (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }) } catch { print("REV2 ERROR", error) } }
    for level in [VNRequestTextRecognitionLevel.accurate, .fast] { for langs in [["ar-SA","en-US"],["en-US","ar-SA"],["en-US"],["ar-SA"],[]] { for cpu in [false, true] {
        let r = VNRecognizeTextRequest(); r.recognitionLevel = level; r.usesLanguageCorrection = true
        if !langs.isEmpty { r.recognitionLanguages = langs }
        if cpu, let ds = try? r.supportedComputeStageDevices { for (stage, devices) in ds { if let d = devices.first(where: { if case .cpu = $0 { return true }; return false }) { r.setComputeDevice(d, for: stage) } } }
        let t = Date()
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([r])
            print("OCR", level == .accurate ? "accurate" : "fast", langs, cpu ? "cpu" : "auto", "\(Int(Date().timeIntervalSince(t)*1000))ms", (r.results ?? []).compactMap { $0.topCandidates(1).first?.string })
        } catch { print("OCR", level == .accurate ? "accurate" : "fast", langs, cpu ? "cpu" : "auto", "ERROR", error) }
    } } }
} }
