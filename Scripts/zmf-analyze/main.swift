import Foundation
import ZMFCore

// Developer tool: runs the app's reference analyser on decoded video.
// Scripts/analyze.sh wraps it with ffmpeg.
// usage: zmf-analyze <width> <height> <fps> <analysisW> <analysisH> <frames.rgba> [audio.f32 rate]
//        zmf-analyze catalog        prints the effect registry as JSON
let a = CommandLine.arguments
if a.count == 2, a[1] == "catalog" {
    let rows = EffectCatalog.all.map { d -> [String: Any] in
        ["id": d.id, "title": d.title, "suite": d.suite, "category": d.category, "summary": d.summary, "needs": d.needs.rawValue,
         "parameters": d.parameters.map { ["id": $0.id, "title": $0.title, "min": $0.range.lowerBound, "max": $0.range.upperBound, "default": $0.defaultValue, "length": $0.isLength] }]
    }
    print(String(decoding: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
    exit(0)
}
guard a.count >= 7, let w = Int(a[1]), let h = Int(a[2]), let fps = Double(a[3]), let aw = Int(a[4]), let ah = Int(a[5]),
      let video = FileHandle(forReadingAtPath: a[6]) else {
    FileHandle.standardError.write(Data("usage: zmf-analyze W H FPS AW AH frames.rgba [audio.f32 rate]\n".utf8))
    exit(2)
}
var session = ReferenceAnalysisSession(width: w, height: h, frameRate: fps)
let size = aw * ah * 4
while let d = try video.read(upToCount: size), d.count == size {
    session.add(AnalysisFrame(width: aw, height: ah, rgba: [UInt8](d)))
}
var audio: AudioBlueprint?
if a.count >= 9, let rate = Double(a[8]), let d = FileManager.default.contents(atPath: a[7]) {
    let x = d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    audio = AudioAnalyzer.analyze(x, sampleRate: rate)
}
var bp = session.finish(audio: audio)
for i in bp.shots.indices { bp.shots[i].color.histogram = [] }
bp.color.histogram = []
let e = JSONEncoder()
e.outputFormatting = [.prettyPrinted, .sortedKeys]
print(String(decoding: try e.encode(bp), as: UTF8.self))
