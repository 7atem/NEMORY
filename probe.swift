// Temporary measurement: how Apple Vision reads English/Arabic text and which labels it offers.
import AppKit
import Vision

func render(_ lines: [String], size: CGFloat = 30, dark: Bool = false) -> CGImage {
    let w = 900, h = 90 + lines.count * Int(size * 1.9)
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    (dark ? NSColor.black : NSColor.white).setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    for (i, l) in lines.enumerated() {
        let rtl = l.unicodeScalars.contains { (0x600...0x6FF).contains($0.value) }
        let p = NSMutableParagraphStyle(); p.alignment = rtl ? .right : .left
        p.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        (l as NSString).draw(in: NSRect(x: 40, y: CGFloat(h) - 50 - CGFloat(i + 1) * size * 1.9, width: 820, height: size * 1.8),
            withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: dark ? NSColor.white : NSColor.black, .paragraphStyle: p])
    }
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

let samples: [(String, [String])] = [
    ("english", ["CARREFOUR CITY CENTRE", "TAX INVOICE", "Milk 1L 32.50", "Bread 18.00", "Total EGP 50.50", "Paid by card"]),
    ("arabic", ["فاتورة ضريبية", "شركة الكهرباء", "المبلغ المستحق ٢٥٠ جنيه", "تاريخ الاستحقاق ٢٠٢٦/١٢/٣٠", "رقم الحساب ١٢٣٤٥٦"]),
    ("mixed", ["InstaPay", "عملية ناجحة", "تم تحويل 1,500 جنيه", "Transfer to Ahmed Ali", "Reference 88213377"]),
]
let configs: [(String, [String], Bool, Bool)] = [
    ("en,ar", ["en-US", "ar-SA"], false, true), ("en,ar no-correction", ["en-US", "ar-SA"], false, false),
    ("ar,en", ["ar-SA", "en-US"], false, true), ("auto en,ar", ["en-US", "ar-SA"], true, true),
    ("auto ar,en", ["ar-SA", "en-US"], true, true), ("en only", ["en-US"], false, true),
]
let probe = VNRecognizeTextRequest()
print("OCR revision", probe.revision, "languages", (try? probe.supportedRecognitionLanguages()) ?? [])
for (name, lines) in samples {
    for size in [CGFloat(30), 13] {
        let image = render(lines, size: size)
        for (label, langs, auto, corr) in configs {
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate; r.recognitionLanguages = langs
            r.automaticallyDetectsLanguage = auto; r.usesLanguageCorrection = corr
            do {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([r])
                print("OCR|\(name)|\(Int(size))px|\(label)|", (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " / "))
            } catch { print("OCR|\(name)|\(label)| ERROR \(error)") }
        }
    }
}
func classify(_ image: CGImage, _ name: String) {
    let r = VNClassifyImageRequest()
    do {
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([r])
        let top = (r.results ?? []).filter { $0.confidence > 0.1 }.prefix(12).map { "\($0.identifier)=\(String(format: "%.2f", $0.confidence)) p70=\($0.hasMinimumRecall(0.01, forPrecision: 0.7)) p90=\($0.hasMinimumRecall(0.01, forPrecision: 0.9))" }
        print("LABEL|\(name)|", top.joined(separator: "; "))
    } catch { print("LABEL|\(name)| ERROR \(error)") }
}
for (name, lines) in samples { classify(render(lines), name) }
classify(render(["Hi, are you coming tonight?", "Yes, see you at 8", "Great!"], dark: true), "chat")
let dirs = ["/System/Library/Desktop Pictures", "/Library/User Pictures", "/System/Library/Desktop Pictures/.thumbnails", "/System/Library/CoreServices/DefaultDesktop.heic"]
var shown = 0
for d in dirs {
    let e = FileManager.default.enumerator(atPath: d)
    while let f = e?.nextObject() as? String, shown < 60 {
        guard ["heic", "jpg", "png", "tif", "jpeg"].contains((f as NSString).pathExtension.lowercased()),
              let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: d + "/" + f) as CFURL, nil),
              let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 900] as CFDictionary) else { continue }
        shown += 1; classify(i, f)
    }
}
print("IDENTIFIERS", ((try? VNClassifyImageRequest().supportedIdentifiers()) ?? []).joined(separator: ","))
