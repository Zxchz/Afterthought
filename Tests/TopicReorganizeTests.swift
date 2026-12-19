import Foundation

@main struct TopicReorganizeTests {
  static func check(_ v: Bool, _ m: String) { guard v else { fatalError("FAILED: \(m)") } }
  static func t(_ s: Double, _ e: Double, _ title: String, edited: Bool = false) -> Topic {
    Topic(recording: "r", start: s, end: e, title: title, edited: edited)
  }
  static func main() {
    let made = [t(0, 100, "A"), t(100, 200, "B"), t(200, 300, "C")]
    check(TopicReorganize.fit(made, around: []) == made, "no kept topics leaves the split alone")
    // Kept exactly over B: B dropped, A and C untouched.
    let r1 = TopicReorganize.fit(made, around: [t(100, 200, "Mine", edited: true)])
    check(r1.map(\.title) == ["A", "C"] && r1[0].end == 100 && r1[1].start == 200, "covered section dropped")
    // Kept overlapping the A/B boundary: both cut back, none overlap kept.
    let r2 = TopicReorganize.fit(made, around: [t(80, 130, "Mine", edited: true)])
    check(r2.count == 3 && r2[0].end == 80 && r2[1].start == 130 && r2[2].start == 200, "overlaps trimmed")
    check(r2.allSatisfy { x in !(x.start < 130 && x.end > 80) }, "no new section overlaps kept")
    // Kept inside B splits it; the larger free side survives.
    let r3 = TopicReorganize.fit([t(100, 200, "B")], around: [t(110, 130, "Mine", edited: true)])
    check(r3.count == 1 && r3[0].start == 130 && r3[0].end == 200, "largest free side kept")
    // Sliver left over is dropped.
    check(TopicReorganize.fit([t(100, 105, "x")], around: [t(0, 90, "k", edited: true)]).count == 1, "short untouched section stays")
    check(TopicReorganize.fit([t(0, 50, "x")], around: [t(0, 49.5, "k", edited: true)]).isEmpty, "tiny leftover dropped")
    let u = OrganizeUndo(recording: "r", before: made, preserved: ["k"])
    check(u == u && u.before == made, "undo snapshot is exact")
    print("TopicReorganize: all checks passed")
  }
}
