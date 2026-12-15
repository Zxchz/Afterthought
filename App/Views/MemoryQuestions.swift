import SwiftUI

struct MemoryQuestions: View {
  @Environment(Store.self) private var store
  let question: PersonQuestion
  @State private var editing = false
  @State private var name = ""
  @State private var detail = ""
  @State private var failed = false

  var body: some View {
    VStack(alignment: .leading, spacing: Space.s) {
      Text(question.role.map { "Is \(question.name) your \($0)?" } ?? "Who is \(question.name)?")
        .font(Typeface.body).foregroundStyle(Palette.ink)
      ForEach(question.evidence.prefix(2)) { span in
        if let source = span.source {
          NavigationLink(value: Route.passage(source, span.offset)) {
            Text("“\(span.text)” · \(span.stamp)").font(Typeface.meta).foregroundStyle(Palette.secondary)
              .multilineTextAlignment(.leading).lineLimit(3)
          }.buttonStyle(.press).accessibilityHint("Opens this moment in the recording")
        }
      }
      if editing {
        TextField("Name", text: $name).textFieldStyle(.roundedBorder)
        TextField("How do you know them? Add any details.", text: $detail, axis: .vertical)
          .lineLimit(2...6).textFieldStyle(.roundedBorder)
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: Space.s) { controls }
        VStack(alignment: .leading, spacing: Space.s) { controls }
      }
      if failed { Text("Check the name and recording, then try again.").font(Typeface.meta) }
    }
    .padding(.vertical, 6)
  }

  @ViewBuilder private var controls: some View {
    if editing {
      Button("Save to People") { failed = !store.answer(question, name: name, detail: detail) }
        .buttonStyle(.chip).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      Button("Cancel") { editing = false; failed = false }.buttonStyle(.press)
    } else {
      if let role = question.role {
        Button("Yes") { failed = !store.answer(question, name: question.name, detail: "My " + role) }
          .buttonStyle(.chip)
      }
      Button(question.role == nil ? "Answer" : "Edit answer") {
        name = question.name
        detail = question.role.map { "My " + $0 } ?? ""
        editing = true
      }.buttonStyle(.chip)
      Button("Dismiss") { store.skippedQuestions.insert(question.id) }.buttonStyle(.press)
    }
  }
}
