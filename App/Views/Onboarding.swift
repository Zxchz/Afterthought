import SwiftUI

/// An isolated example. It never creates a library row, calls a model or touches a connector.
struct ExampleView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var title = "Send Morgan the revised budget"
  @State private var reviewed = false

  var body: some View {
    NavigationStack {
      Form {
        Section("Example recording · 0:14") {
          Text("“Memo, remind me to send Morgan the revised budget.”")
        }
        Section {
          TextField("Task title", text: $title, axis: .vertical)
            .disabled(reviewed)
          LabeledContent("Destination", value: "Reminders")
        } header: { Text("Proposed task") } footer: {
          Text("You can edit a proposal before approval. A real task is marked verified only after Memo reads it back.")
        }
        Section {
          if reviewed {
            Label("Example complete. Nothing was sent.", systemImage: "checkmark.circle")
          } else {
            Button("Try approval") { reviewed = true }.foregroundStyle(Palette.ember)
              .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
      }
      .formStyle().navigationTitle("Try an example").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
  }
}
