// 本地 OCR：用 macOS Vision 框架把图片读成文字（不联网、不上传）。
// 用法：swift scripts/ocr.swift <图片> [更多图片…]
// 输出：每行 `<文件>\t<页码>\t<置信度>\t<行序号>\t<正文>`，按视觉行序（从上到下）。
import AppKit
import Foundation
import Vision

let paths = Array(CommandLine.arguments.dropFirst())
guard !paths.isEmpty else {
    FileHandle.standardError.write("usage: swift scripts/ocr.swift <image>...\n".data(using: .utf8)!)
    exit(2)
}

struct Line { let page: Int; let y: Double; let x: Double; let conf: Float; let text: String }

for (page, path) in paths.enumerated() {
    guard let image = NSImage(contentsOfFile: path),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        FileHandle.standardError.write("cannot read image: \(path)\n".data(using: .utf8)!)
        continue
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = true
    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    do { try handler.perform([request]) } catch {
        FileHandle.standardError.write("ocr failed: \(path): \(error)\n".data(using: .utf8)!)
        continue
    }
    var lines: [Line] = []
    for observation in request.results ?? [] {
        guard let candidate = observation.topCandidates(1).first else { continue }
        let box = observation.boundingBox
        lines.append(Line(page: page, y: Double(box.origin.y), x: Double(box.origin.x), conf: candidate.confidence, text: candidate.string.replacingOccurrences(of: "\t", with: " ")))
    }
    // Vision 的原点在左下；按 y 降序（从上到下）、同一行按 x 升序。
    lines.sort { a, b in
        if abs(a.y - b.y) > 0.012 { return a.y > b.y }
        return a.x < b.x
    }
    for (index, line) in lines.enumerated() {
        print("\(path)\t\(page)\t\(String(format: "%.2f", line.conf))\t\(index)\t\(line.text)")
    }
}
