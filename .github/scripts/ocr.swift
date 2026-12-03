// يقرأ النص من صورة شاشة (macOS Vision) — للتحقق من الواجهة بالـ workflow
import Foundation
import Vision
import AppKit

let path = CommandLine.arguments[1]
guard let img = NSImage(contentsOfFile: path), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("cannot read \(path)"); exit(1)
}
let req = VNRecognizeTextRequest()
req.recognitionLevel = .accurate
req.usesLanguageCorrection = false
if #available(macOS 14, *) { req.recognitionLanguages = ["ar-SA", "en-US"] }
try VNImageRequestHandler(cgImage: cg).perform([req])
for o in req.results ?? [] { if let t = o.topCandidates(1).first?.string { print(t) } }
