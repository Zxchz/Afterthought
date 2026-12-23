import SwiftUI


// MARK: Activity

/// What was sent to other apps, and how it went. Nothing here has to be cleared.
struct ActivityView: View {
  @Environment(Store.self) private var store
  @State private var showVerified = false
  @State private var showOld = false

  var body: some View {
    let actions = store.rows.filter { $0.kind == .task || $0.kind == .action }
    let open = store.attention
    let needs = open.filter { $0.state == .blocked || $0.state == .checking }
    let pending = open.filter { $0.state == .review || $0.state == .queued }
    let old = store.rows.filter { ($0.kind == .task || $0.kind == .action) && $0.unasked }.sorted { $0.created > $1.created }
    let finished = actions.filter { ![.review, .queued, .checking, .blocked].contains($0.state) }.sorted { $0.created > $1.created }
    let verified = Array(finished.filter { $0.state == .verified }.prefix(40))
    let recent = Array(finished.filter { $0.state != .verified }.prefix(20))
    let paused = store.rows.filter {
      $0.kind == .recording && $0.evidence != nil && ($0.state == .failed || $0.state == .processing) && store.scanning != $0.id
    }
    ScrollView {
      LazyVStack(alignment: .leading, spacing: Space.s) {
        if open.isEmpty && finished.isEmpty && paused.isEmpty && old.isEmpty {
          Quiet(title: "Nothing sent yet", message: "Reminders and events you approve are listed here, with whether they arrived.")
        }
        if !paused.isEmpty || !needs.isEmpty {
          SectionLabel("Needs attention").padding(.top, Space.xs)
          ForEach(paused) { e in
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
              NavigationLink(value: Route.recording(e.id)) {
                VStack(alignment: .leading, spacing: 3) {
                  Text(store.title(of: e)).font(Typeface.body).foregroundStyle(Palette.ink).lineLimit(2)
                  Status(text: "Transcription paused at \(e.stamp)", symbol: "pause.circle", tone: .caution)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
              }
              .buttonStyle(.press)
              Button("Resume") { Task { await store.resumeRecording(e) } }
                .buttonStyle(.chip).disabled(store.busy)
            }
            .padding(.vertical, 8)
            Hairline()
          }
          ForEach(needs) { e in ActionCard(id: e.id).transition(.opacity) }
        }
        if !pending.isEmpty {
          SectionLabel("Not sent yet").padding(.top, Space.l)
          // Only the card that changes fades; the rows around it stay still.
          ForEach(pending) { e in ActionCard(id: e.id).transition(.opacity) }
        }
        if !verified.isEmpty {
          DisclosureGroup(isExpanded: $showVerified) {
            ForEach(verified) { row($0) }
          } label: {
            SectionLabel("Verified · \(verified.count)")
          }
          .padding(.top, Space.l)
        }
        if !recent.isEmpty {
          SectionLabel("Recent").padding(.top, Space.l)
          ForEach(recent) { row($0) }
        }
        if !old.isEmpty {
          DisclosureGroup(isExpanded: $showOld) {
            ForEach(old) { row($0) }
          } label: {
            SectionLabel("Requests an earlier version guessed · \(old.count)")
          }
          .padding(.top, Space.l)
        }
      }
      .padding(.horizontal, Space.page)
      .padding(.bottom, Space.xl)
    }
    .canvas()
    .refreshable { await store.drain() }
    .navigationTitle("History")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func row(_ e: Entry) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      NavigationLink(value: Route.action(e.id)) {
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 3) {
            Text(e.text).font(Typeface.body).foregroundStyle(Palette.ink).lineLimit(2)
            Text(e.destination(store) + " · " + e.created.relative).font(Typeface.meta).foregroundStyle(Palette.tertiary)
          }
          Spacer()
          Status(text: e.badge.text, symbol: e.badge.symbol, tone: e.badge.tone)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
      }
      .buttonStyle(.press)
      Hairline()
    }
  }
}

/// One request: edit before approving, or see exactly what happened.
struct ActionView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  let id: String
  @State private var text = ""
  @State private var due: Date?
  @State private var start = Date()
  @State private var end = Date()
  @State private var loaded = false

  private func isEvent(_ e: Entry) -> Bool { e.connector == "apple" && e.tool == "create_event" }

  var body: some View {
    Group {
      if let e = store.entry(id) {
        Form {
          Section {
            if e.state == .review && !e.isServerAction && !e.isAppleRead && e.connector != "rules" && e.tool != "forget" {
              TextField("Request", text: $text, axis: .vertical).lineLimit(1...5)
              if isEvent(e) {
                DatePicker("Starts", selection: $start)
                DatePicker("Ends", selection: $end, in: start...)
              } else if e.connector == "apple" || e.kind == .task {
                Toggle("Due date", isOn: Binding(get: { due != nil }, set: { due = $0 ? (due ?? Date().addingTimeInterval(3600)) : nil }))
                if let d = due {
                  DatePicker("Due", selection: Binding(get: { d }, set: { due = $0 }), in: Date()...)
                }
              }
            } else {
              Text(e.text)
              if let d = e.due { LabeledContent("Due", value: d.formatted(date: .abbreviated, time: .shortened)) }
            }
          } header: {
            Text(e.origin == Entry.asked && e.state == .review ? "Remind me to" : e.destination(store))
          } footer: {
            if e.origin == Entry.asked && e.state == .review { Text((due == nil || isEvent(e) ? "" : "The time is a guess. ") + "Nothing is added until you tap Add.") } else { Status(text: e.badge.text, symbol: e.badge.symbol, tone: e.badge.tone) }
          }
          if let quote = e.evidence, !quote.isEmpty {
            Section("What was said") {
              Text("“\(quote)”").foregroundStyle(Palette.secondary)
              if let src = e.source, let rec = store.entry(src) {
                NavigationLink(value: Route.passage(rec.id, e.offset)) {
                  Text(store.title(of: rec) + " · " + e.stamp).font(Typeface.callout)
                }
              }
            }
          }
          if let reason = e.reason {
            Section(e.archivedState == nil ? "Details" : "Restored history") { Text(reason) }
          }
          if e.kind == .task && e.archivedState == nil {
            Section("TickTick list") {
              if let access = Access.read() {
                Text(access.project.name)
              } else {
                Text("TickTick isn’t connected.").foregroundStyle(Palette.secondary)
              }
            }
          }
          if e.connector == "rules", let data = e.arguments?.data(using: .utf8),
            let rule = try? JSONDecoder().decode(Rule.self, from: data) {
            Section("When you ask") {
              Text("“\(rule.phrase), add … to \(rule.target.word)”")
              LabeledContent("Destination", value: rule.target.label)
              LabeledContent("Approval", value: rule.mode.label)
              ForEach(RuleSource.allCases.filter { rule.sources.contains($0) }, id: \.self) { source in
                Text(source.label)
              }
            }
          }
          if e.isAppleRead {
            Section("Read on this iPhone") {
              Text(e.tool == "open_reminders" ? "Up to 40 incomplete reminders" : "Up to 40 calendar events")
              if e.tool == "calendar_events" { Text(e.arguments ?? "").font(Typeface.meta) }
            }
          }
          if e.isServerAction, let args = e.arguments {
            Section {
              if let conn = store.connections.first(where: { $0.id == e.connector }),
                 let endpoint = conn.endpoint, let host = URL(string: endpoint)?.host {
                LabeledContent("Server", value: host)
              }
              Text(e.tool ?? "").font(.footnote.monospaced())
              Text(args).font(.footnote.monospaced()).textSelection(.enabled)
            } header: { Text("Exact request") } footer: {
              Text("Approve only if you trust the server and every field.")
            }
          }
          if let result = e.result {
            Section("Reply") { Text(result).font(Typeface.callout).textSelection(.enabled) }
          }
          if let checked = e.checked, e.state == .verified {
            Section {
              LabeledContent("Checked", value: checked.formatted(date: .abbreviated, time: .shortened))
              if let r = e.remote { LabeledContent("Reference", value: String(r.prefix(18))) }
            }
          }
          if e.state == .review {
            Section {
              VStack(spacing: Space.xs) {
                Button(e.isAppleRead ? "Read now" : e.isServerAction ? "Send this request" : e.tool == "create_reminder" ? "Add to Reminders" : isEvent(e) ? "Add to Calendar" : "Approve") {
                  store.approve(updated(e))
                  dismiss()
                }
                .buttonStyle(.primary)
                .disabled(text.filter(\.isLetter).count < 2 || (isEvent(e) && end <= start) || (e.kind == .task && Access.read() == nil))
                Button(e.origin == Entry.asked ? "Don’t add" : "Decline") {
                  store.decline(e)
                  dismiss()
                }
                .buttonStyle(.secondary)
              }
              .listRowInsets(EdgeInsets())
              .listRowBackground(Color.clear)
            }
          }
        }
        .formStyle()
        .onAppear {
          if !loaded {
            text = e.text
            due = e.due
            let o = ToolCall(id: e.id, name: e.tool ?? "", arguments: e.arguments ?? "{}").object
            due = e.due ?? AppleConnector.date(o["due"] as? String)
            start = AppleConnector.date(o["start"] as? String) ?? Date().addingTimeInterval(3600)
            end = AppleConnector.date(o["end"] as? String) ?? start.addingTimeInterval(1800)
            if end <= start { end = start.addingTimeInterval(1800) }
            loaded = true
          }
        }
      } else {
        Quiet(title: "This request was removed").padding(Space.page).frame(maxHeight: .infinity, alignment: .top)
      }
    }
    .canvas()
    .navigationTitle(store.entry(id)?.origin == Entry.asked ? "Reminder" : "Request")
    .navigationBarTitleDisplayMode(.inline)
  }

  /// Applies edits to the title and due date, keeping the arguments in step with what is shown.
  private func updated(_ e: Entry) -> Entry {
    if e.isServerAction || e.isAppleRead || e.connector == "rules" || e.tool == "forget" { return e }
    var c = e
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if t != e.text { c.original = c.original ?? e.text }
    c.text = t
    c.due = due
    if c.connector == "memory" {
      var fields = Guards.object(c.arguments ?? "{}")
      fields["text"] = t
      c.arguments = Store.json(fields)
    }
    if c.connector == "apple" || c.connector == "note" {
      var o = ToolCall(id: c.id, name: c.tool ?? "", arguments: c.arguments ?? "{}").object
      if o["title"] != nil || c.tool == "create_reminder" { o["title"] = t }
      if c.tool == "save_note" { o["text"] = t }
      let iso = ISO8601DateFormatter()
      iso.timeZone = .current
      if isEvent(c) {
        o["start"] = iso.string(from: start)
        o["end"] = iso.string(from: end)
      } else if let due { o["due"] = iso.string(from: due) } else { o.removeValue(forKey: "due") }
      c.arguments = Store.json(o)
    }
    return c
  }
}
