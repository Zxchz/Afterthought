#if DEBUG
import Foundation

/// Numbers-only speaker check for calibrating `Proximity` on the owner's own recordings.
/// Runs once when a Debug build is launched with AFTERTHOUGHT_SPEAKER_REPORT set to a number of
/// recent recordings. It changes nothing in the library. It writes Documents/speaker-report.json
/// with durations, speech levels, voice similarities and label counts only: no audio, transcript
/// text, titles, dates or names, so the file can leave the phone for analysis.
extension Store {
  func speakerReportIfRequested() async {
    guard let raw = ProcessInfo.processInfo.environment["AFTERTHOUGHT_SPEAKER_REPORT"],
          let limit = Int(raw), limit > 0, canProcess else { return }
    let out = URL.documentsDirectory.appending(path: "speaker-report.json")
    let owner = voices.first { $0.isOwner && !$0.embedding.isEmpty }
    let others = voices.filter { !$0.isOwner && !$0.embedding.isEmpty }
    let chosen = recordings.filter { $0.state == .ready && file($0) != nil }
      .sorted { ($0.captured ?? $0.created) > ($1.captured ?? $1.created) }.prefix(limit)
    var items = [[String: Any]]()
    stage = "Speaker report"
    defer { stage = "" }
    for (index, rec) in chosen.enumerated() {
      guard canProcess, let url = file(rec) else { break }
      let seconds = min(rec.duration ?? 0, 1_200)
      guard seconds > 10 else { continue }
      let started = Date()
      // Anonymous diarization: every cluster gets a neutral label, and similarity is measured below.
      guard let turns = try? await VoiceEngine.shared.diarize(url, voices: [], duration: seconds) else {
        items.append(["recording": index + 1, "error": "diarization failed"])
        continue
      }
      var byLabel = [String: [VoiceEngine.Turn]]()
      for t in turns { byLabel[t.label, default: []].append(t) }
      var clusters = [[String: Any]]()
      var measured = [Proximity.Cluster]()
      var similarities = [String: (Float, Float?)]()
      for (label, list) in byLabel {
        let speech = list.reduce(0) { $0 + $1.end - $1.start }
        let level = Proximity.median(list.map { ($0.level, $0.end - $0.start) })
        measured.append(Proximity.Cluster(label: label, seconds: speech, level: level))
        if let owner, speech >= 1.5,
           let e = try? await VoiceEngine.shared.embedding(url, ranges: list.map { ($0.start, $0.end) }) {
          let own = Fuse.cosine(e, owner.embedding)
          let best = others.map { Fuse.cosine(e, $0.embedding) }.max()
          similarities[label] = (own, best.map { own - $0 })
        }
      }
      let closest = Proximity.wearer(measured)
      let loudest = measured.filter { $0.seconds >= Proximity.minimumSpeech }.map(\.level).max() ?? measured.map(\.level).max() ?? -120
      for (n, c) in measured.sorted(by: { $0.seconds > $1.seconds }).enumerated() {
        var row: [String: Any] = [
          "cluster": n + 1, "speechSeconds": round(c.seconds * 10) / 10, "levelDB": round(Double(c.level) * 10) / 10,
          "belowLoudestDB": round(Double(loudest - c.level) * 10) / 10, "closest": c.label == closest,
        ]
        if let (similarity, lead) = similarities[c.label] {
          row["ownerSimilarity"] = round(Double(similarity) * 1_000) / 1_000
          if let lead { row["leadOverOthers"] = round(Double(lead) * 1_000) / 1_000 }
          row["oldRuleOwner"] = similarity >= 0.72 && (lead ?? 1) >= 0.08
          row["newRuleOwner"] = Proximity.isOwner(similarity: similarity, lead: lead, level: c.level, loudest: loudest, wearer: c.label == closest)
        }
        clusters.append(row)
      }
      // How the saved transcript is labelled now, over the same span of time.
      let lines = spans(of: rec).filter { $0.offset < seconds }
      let labels: [String: Int] = [
        "owner": lines.filter { isOwner($0.speaker) }.count,
        "named": lines.filter { $0.speaker != nil && !isOwner($0.speaker) && !Segmenter.isAnonymous($0.speaker) }.count,
        "anonymous": lines.filter { $0.speaker != nil && Segmenter.isAnonymous($0.speaker) && !isOwner($0.speaker) }.count,
        "unlabelled": lines.filter { $0.speaker == nil }.count,
      ]
      items.append([
        "recording": index + 1, "analyzedSeconds": Int(seconds), "elapsedSeconds": round(Date().timeIntervalSince(started) * 10) / 10,
        "clusters": clusters, "savedLineLabels": labels,
        "source": rec.origin == "Recorded here" ? "iPhone" : "import",
      ])
      let report: [String: Any] = [
        "created": ISO8601DateFormatter().string(from: Date()), "ownerProfile": owner != nil,
        "ownerRecordingSamples": owner?.recordingSamples ?? 0, "otherProfiles": others.count,
        "wearerMarginDB": Proximity.wearerMargin, "vetoMarginDB": Proximity.vetoMargin, "recordings": items,
      ]
      if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
        try? data.write(to: out, options: .atomic)
      }
    }
    notice = "Speaker report saved: \(items.count) recordings."
  }
}
#endif
