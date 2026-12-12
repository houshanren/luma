import AVFoundation

// swift video_size.swift <file> → 输出「宽x高 码率kbps」
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let asset = AVAsset(url: url)
guard let track = asset.tracks(withMediaType: .video).first else {
    print("no-video")
    exit(0)
}
let size = track.naturalSize
let rate = track.estimatedDataRate / 1000
print("\(Int(size.width))x\(Int(size.height)) \(Int(rate))kbps")