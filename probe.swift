// Temporary measurement on public, labelled images: text reading, document reading, photo labels.
import AppKit
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

func load(_ url: URL) -> CGImage? {
    guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary)
}
func clean(_ s: String, _ n: Int = 1500) -> String { String(s.replacingOccurrences(of: "\n", with: " / ").prefix(n)) }

#if compiler(>=6.4)
@available(macOS 27.0, *)
@Generable enum Kind { case receiptOrInvoice, bankOrPayment, travelDocument, prescriptionOrMedicine, medicalReport, identityDocument, contractOrCertificate, chatOrSocialPost, appScreen, photoOfPeople, photoOfFood, photoOfAnimal, photoOfPlace, otherPhoto, otherDocument }
#endif

@main struct Probe {
    static func main() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        if #available(macOS 26.0, *) {
            var r = RecognizeDocumentsRequest()
            print("DOCLANGS", r.supportedRecognitionLanguages.map { $0.maximalIdentifier })
            r.textRecognitionOptions.recognitionLanguages = [Locale.Language(identifier: "ar-SA"), Locale.Language(identifier: "en-US")]
            #if canImport(FoundationModels)
            print("FM availability:", SystemLanguageModel.default.availability, "languages:", SystemLanguageModel.default.supportedLanguages.map { $0.minimalIdentifier }.sorted())
            #endif
        }
        #if compiler(>=6.4)
        print("COMPILER 6.4+")
        #endif
        let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments.last! : "set")
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
        for f in files {
            guard let image = load(f) else { continue }
            let name = f.deletingPathExtension().lastPathComponent
            let t = VNRecognizeTextRequest(); t.recognitionLevel = .accurate; t.usesLanguageCorrection = true; t.recognitionLanguages = ["ar-SA", "en-US"]
            let c = VNClassifyImageRequest()
            let h = VNImageRequestHandler(cgImage: image, options: [:])
            let t0 = Date(); do { try h.perform([t]) } catch { print("TEXTERR|\(name)|", error) }; let t1 = Date(); try? h.perform([c]); let t2 = Date()
            let lines = (t.results ?? []).sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }.compactMap { $0.topCandidates(1).first?.string }
            print("TEXT|\(name)|\(Int(t1.timeIntervalSince(t0) * 1000))ms|", clean(lines.joined(separator: "\n")))
            if #available(macOS 15.0, *) {
                var n = RecognizeTextRequest(); n.recognitionLevel = .accurate; n.usesLanguageCorrection = true
                n.recognitionLanguages = [Locale.Language(identifier: "ar-SA"), Locale.Language(identifier: "en-US")]
                let n0 = Date()
                do { let o = try await n.perform(on: image)
                    print("NEWTEXT|\(name)|\(Int(Date().timeIntervalSince(n0) * 1000))ms|", clean(o.sorted { $0.boundingBox.origin.y > $1.boundingBox.origin.y }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")))
                } catch { print("NEWTEXT|\(name)| ERROR \(error)") }
            }
            let labels = (c.results ?? []).filter { $0.hasMinimumRecall(0.01, forPrecision: 0.7) }
            print("LABEL|\(name)|\(Int(t2.timeIntervalSince(t1) * 1000))ms|", labels.map { "\($0.identifier)\($0.hasMinimumRecall(0.01, forPrecision: 0.9) ? "*" : "")=\(String(format: "%.2f", $0.confidence))" }.joined(separator: ","))
            if #available(macOS 26.0, *), !name.hasPrefix("GENERAL") {
                var r = RecognizeDocumentsRequest()
                r.textRecognitionOptions.recognitionLanguages = [Locale.Language(identifier: "ar-SA"), Locale.Language(identifier: "en-US")]
                let d0 = Date()
                do {
                    let obs = try await r.perform(on: image)
                    let doc = obs.first?.document
                    print("DOC|\(name)|\(Int(Date().timeIntervalSince(d0) * 1000))ms|tables=\(doc?.tables.count ?? 0)|", clean(doc?.text.transcript ?? "", 700))
                } catch { print("DOC|\(name)| ERROR \(error)") }
            }
            #if compiler(>=6.4)
            if #available(macOS 27.0, *), SystemLanguageModel.default.isAvailable {
                do {
                    let m0 = Date()
                    let out = try await LanguageModelSession().respond(generating: Kind.self, options: GenerationOptions(samplingMode: .greedy)) {
                        "Choose what this picture is:"
                        Attachment(image)
                    }
                    print("MODEL|\(name)|\(Int(Date().timeIntervalSince(m0) * 1000))ms|", out.content)
                } catch { print("MODEL|\(name)| ERROR \(error)") }
            }
            #endif
        }
    }
}
