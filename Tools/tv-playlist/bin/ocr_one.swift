import Foundation
import AVFoundation
import Vision

// swift ocr_one.swift <videoPath> [seconds]
let a = CommandLine.arguments
let path = a[1]
let sec = a.count > 2 ? Double(a[2]) ?? 1.0 : 1.0
let asset = AVAsset(url: URL(fileURLWithPath: path))
let gen = AVAssetImageGenerator(asset: asset)
gen.appliesPreferredTrackTransform = true
gen.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
gen.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
guard let img = try? gen.copyCGImage(at: CMTime(seconds: sec, preferredTimescale: 600), actualTime: nil) else {
    print("noframe"); exit(0)
}
let req = VNRecognizeTextRequest()
req.recognitionLevel = .accurate
req.recognitionLanguages = ["zh-Hans", "en-US"]
req.usesLanguageCorrection = false
let handler = VNImageRequestHandler(cgImage: img, options: [:])
try? handler.perform([req])
let words = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
print(words.joined(separator: " | "))