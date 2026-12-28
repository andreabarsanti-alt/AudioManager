import Foundation
let truth = try String(contentsOfFile: "truth.txt", encoding: .utf8).split(separator: "\n").map { $0.split(separator: "|").map(String.init) }
for f in try FileManager.default.contentsOfDirectory(atPath: "heard").sorted() {
    guard let t = truth.first(where: { f.hasPrefix($0[0]) })?[1] else { continue }
    let lines = try String(contentsOfFile: "heard/" + f, encoding: .utf8).split(separator: "\n").map { Titles.words(String($0)) }
    let all = Titles.phrases(lines, limit: 200), tw = Titles.words(t)
    // a phrase finds the title when all its words are in it
    let r = all.firstIndex { Set($0.split(separator: " ").map(String.init)).isSubset(of: tw) }.map { "\($0 + 1)" } ?? "-"
    let said = lines.flatMap { $0 }.joined(separator: " ").components(separatedBy: t).count - 1
    print(f.prefix(16).padding(toLength: 17, withPad: " ", startingAt: 0), "'\(t)' sung \(said)x, rank \(r) | ", all.prefix(7).joined(separator: " / "))
}
