import SwiftUI

/// Hands-free rules. Each rule names a spoken phrase, one destination, the sources it trusts and
/// whether it asks, previews or runs.
struct RulesView: View {
  @Environment(Store.self) private var store
  @State private var pendingDelete: Rule?
  var body: some View {
    List {
      Section {
        Text("Recordings can only suggest or preview, never run automatically.")
          .font(Typeface.callout).foregroundStyle(Palette.secondary)
          .listRowBackground(Color.clear)
      }
      if !store.rules.isEmpty {
        Section {
          ForEach(store.rules.sorted { $0.created < $1.created }) { r in
            NavigationLink(value: Route.rule(r.id)) {
              Row(r.name, detail: summary(r)) {
                if !r.enabled { Text("Off").font(Typeface.meta).foregroundStyle(Palette.tertiary) }
              }
            }
            .listRowBackground(Color.clear)
            .swipeActions(allowsFullSwipe: false) {
              Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = r }
            }
          }
        }
      }
      Section {
        ForEach(Rule.Target.allCases, id: \.self) { t in
          Button {
            var r = Rule(name: "Add to \(t.label)")
            r.target = t
            r.phrase = store.alias
            store.put(r)
          } label: {
            Row("New: add to \(t.label)", detail: store.ready(t) ? nil : "\(t.label) isn’t connected yet") {
              Image(systemName: "plus.circle").foregroundStyle(Palette.secondary)
            }
          }
          .buttonStyle(.press)
          .listRowBackground(Color.clear)
        }
      } header: {
        Text("Create").font(Typeface.label).foregroundStyle(Palette.secondary).pinnedHeader()
      } footer: {
        Text("Or ask Memo in chat; you approve the rule before it’s saved.")
          .font(Typeface.meta).foregroundStyle(Palette.secondary).pinnedHeader()
      }
    }
    .plainRows()
    .navigationTitle("Automations")
    .navigationBarTitleDisplayMode(.inline)
    .confirmationDialog("Delete this automation?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
      Button("Delete automation", role: .destructive) {
        if let r = pendingDelete { store.remove(Rule.self, r.id) }
        pendingDelete = nil
      }
    } message: {
      Text(pendingDelete.map { "“\($0.name)” will stop running." } ?? "")
    }
  }

  private func summary(_ r: Rule) -> String {
    "“\(r.phrase), add … to \(r.target.word)” · \(r.mode.label)"
  }
}

struct RuleView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  let id: String
  @State private var rule: Rule?
  @State private var sample = ""

  var body: some View {
    Group {
      if let binding = Binding($rule) {
        editor(binding)
      } else {
        Quiet(title: "This automation was deleted").padding(Space.page).frame(maxHeight: .infinity, alignment: .top)
      }
    }
    .canvas()
    .navigationTitle("Automation")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      if rule == nil, var saved = store.rules.first(where: { $0.id == id }) {
        saved.dailyCap = min(5, max(1, saved.dailyCap))
        rule = saved
      }
    }
    .onDisappear { if let rule, store.rules.contains(where: { $0.id == rule.id }), store.rules.first(where: { $0.id == rule.id }) != rule { store.put(rule) } }
  }

  private func editor(_ r: Binding<Rule>) -> some View {
    Form {
      Section {
        TextField("Name", text: r.name)
        Toggle("On", isOn: r.enabled)
      }
      Section {
        TextField("Request phrase", text: r.phrase).autocorrectionDisabled()
        Picker("Destination", selection: r.target) {
          ForEach(Rule.Target.allCases, id: \.self) { Text($0.label).tag($0) }
        }
      } header: {
        Text("Phrase")
      } footer: {
        Text("Say “\(r.wrappedValue.phrase), add buy milk to \(r.wrappedValue.target.word)”. Requests with dates or conditions always ask first.")
      }
      Section {
        Picker("When it matches", selection: r.mode) {
          ForEach(Rule.Mode.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
      } header: {
        Text("Then")
      } footer: {
        Text(r.wrappedValue.mode == .preview
          ? "Shows what would have happened without doing it."
          : r.wrappedValue.mode == .automatic ? "Runs without asking when every check passes." : "Prepares the request and waits for your approval.")
      }
      Section {
        ForEach(RuleSource.allCases.filter { $0 != .shortcut }, id: \.self) { s in
          Toggle(s.label, isOn: Binding(
            get: { r.wrappedValue.sources.contains(s) },
            set: { on in if on { r.wrappedValue.sources.insert(s) } else { r.wrappedValue.sources.remove(s) } }))
        }
      } header: {
        Text("Listen for it in")
      } footer: {
        Text("Only chat can run automatically; recordings preview or ask.")
      }
      Section {
        Stepper("Up to \(r.wrappedValue.dailyCap) a day", value: r.dailyCap, in: 1...5)
      } footer: {
        Text("Ran \(store.runsToday(r.wrappedValue)) times today.")
      }
      Section {
        TextField("Try a phrase", text: $sample, axis: .vertical).autocorrectionDisabled()
        if !sample.isEmpty { TestResult(rule: r.wrappedValue, sample: sample) }
      } header: {
        Text("Test")
      } footer: {
        Text("Nothing is sent while testing.")
      }
      Section {
        Button("Delete automation", role: .destructive) {
          store.remove(Rule.self, r.wrappedValue.id)
          rule = nil
          dismiss()
        }
      }
    }
    .formStyle()
  }
}

private struct TestResult: View {
  @Environment(Store.self) private var store
  let rule: Rule
  let sample: String
  var body: some View {
    if let intent = Parse.intent(sample, phrase: rule.phrase) {
      let decision = RulePolicy.evaluate(
        Candidate(intent: intent, source: .chat, spokenAt: Date(), ownerVoice: true, otherSpeakers: false, transcriptComplete: true),
        rule: rule, todayRuns: store.runsToday(rule), destinationReady: store.ready(rule.target))
      VStack(alignment: .leading, spacing: 4) {
        Text("“\(intent.title)” → \(intent.target.label)").font(Typeface.body)
        switch decision {
        case .automatic: Status(text: "Would run now", symbol: "bolt", tone: .positive)
        case .preview(let why): Status(text: "Preview only · \(why)", symbol: "eye", tone: .neutral)
        case .review(let why): Status(text: "Would ask first · \(why)", symbol: "hand.raised", tone: .caution)
        }
      }
    } else {
      Status(text: "Doesn’t match. Start with “\(rule.phrase)” and end with “to \(rule.target.word)”.", symbol: "xmark.circle", tone: .neutral)
    }
  }
}

// MARK: Activity

/// The outbox, readable: what needs you, what is waiting, suggestions, and what is done and checked.
struct ActivityView: View {
  @Environment(Store.self) private var store
  @State private var showVerified = false

  var body: some View {
    let actions = store.rows.filter { $0.kind == .task || $0.kind == .action }
    let open = store.attention
    let needs = open.filter { $0.state == .blocked || $0.state == .checking }
    let suggestions = open.filter { $0.state == .review && $0.connector == "memory" }
    let pending = open.filter { ($0.state == .review && $0.connector != "memory") || $0.state == .queued }
    let finished = actions.filter { ![.review, .queued, .checking, .blocked].contains($0.state) }.sorted { $0.created > $1.created }
    let verified = Array(finished.filter { $0.state == .verified }.prefix(40))
    let recent = Array(finished.filter { $0.state != .verified }.prefix(20))
    let paused = store.rows.filter {
      $0.kind == .recording && $0.evidence != nil && ($0.state == .failed || $0.state == .processing) && store.scanning != $0.id
    }
    let source = [store.importLine, store.plaudStatus, store.folderStatus].compactMap { $0 }.first
    ScrollView {
      LazyVStack(alignment: .leading, spacing: Space.s) {
        if open.isEmpty && finished.isEmpty && paused.isEmpty && source == nil {
          Quiet(title: "Nothing to do", message: "Requests Memo prepares appear here until they’re done and checked.")
        }
        if !paused.isEmpty || !needs.isEmpty {
          SectionLabel("Needs attention").padding(.top, Space.xs)
          ForEach(paused) { e in
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
              NavigationLink(value: Route.recording(e.id)) {
                VStack(alignment: .leading, spacing: 3) {
                  Text(e.text).font(Typeface.body).foregroundStyle(Palette.ink).lineLimit(2)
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
          SectionLabel("Pending").padding(.top, Space.l)
          // Only the card that changes fades; the rows around it stay still.
          ForEach(pending) { e in ActionCard(id: e.id).transition(.opacity) }
        }
        if !suggestions.isEmpty {
          SectionLabel("Suggestions").padding(.top, Space.l)
          ForEach(suggestions) { e in ActionCard(id: e.id).transition(.opacity) }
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
        if let source {
          SectionLabel("Source check").padding(.top, Space.l)
          Text(source).font(Typeface.callout).foregroundStyle(Palette.secondary)
        }
      }
      .padding(.horizontal, Space.page)
      .padding(.bottom, Space.xl)
    }
    .canvas()
    .refreshable { await store.drain() }
    .navigationTitle("Activity")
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
            }
          } header: {
            Text(e.destination(store))
          } footer: {
            Status(text: e.badge.text, symbol: e.badge.symbol, tone: e.badge.tone)
          }
          if let quote = e.evidence, !quote.isEmpty {
            Section("What was said") {
              Text("“\(quote)”").foregroundStyle(Palette.secondary)
              if let src = e.source, let rec = store.entry(src) {
                NavigationLink(value: Route.passage(rec.id, e.offset)) {
                  Text(rec.text + " · " + e.stamp).font(Typeface.callout)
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
                NavigationLink("Connect TickTick", value: Route.apps)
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
                Button(e.isAppleRead ? "Read now" : e.isServerAction ? "Send this request" : "Approve") {
                  store.approve(updated(e))
                  dismiss()
                }
                .buttonStyle(.primary)
                .disabled(text.filter(\.isLetter).count < 2 || (isEvent(e) && end <= start) || (e.kind == .task && Access.read() == nil))
                Button("Decline") {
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
    .navigationTitle("Request")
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
