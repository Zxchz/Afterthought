import AuthenticationServices
import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
  @Environment(Store.self) private var store
  @Environment(\.webAuthenticationSession) private var webAuth
  @State private var signingIn = false
  @State private var chooseFolder = false
  @State private var chooseFile = false
  @State private var legacy = false
  @State private var restoreFile: URL?
  @State private var key = ""
  @State private var setup = false
  @State private var result: String?
  @State private var confirm = false

  var body: some View {
    Form {
      Section {
        if let failure = store.backup.failure {
          Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.caution)
        }
        if store.backupWorking { ProgressView("Preparing and checking backup…") }
        if let local = store.backup.local {
          LabeledContent("On this iPhone", value: local.created.formatted())
        }
        if let sent = store.backup.delivered.last {
          LabeledContent(
            store.backup.drive == nil ? "Checked in Files" : "Verified in Drive", value: sent.created.formatted())
        }
        if !store.backup.enabled {
          Button("Set up encrypted backups") { setup = true }
            .disabled(
              store.hasDeviceCopy && store.rows.isEmpty && store.memories.isEmpty && store.conversations.isEmpty)
        } else {
          Button("Back up now") { store.startBackup(force: true) }
          if store.hasDeviceCopy {
            ShareLink(item: store.deviceCopy) {
              Label("Save latest encrypted copy", systemImage: "square.and.arrow.up")
            }
          }
          if Secrets.get(Store.backupKey) == nil { Button("Recover backup key") { setup = true } }
        }
      } header: {
        Text("Library backup")
      } footer: {
        Text("Transcripts, notes, memories and chats. Audio, voiceprints and credentials are not included.")
      }
      if store.backup.enabled {
        Section {
          if store.backup.drive != nil {
            Button("Disconnect Google Drive", role: .destructive) { store.chooseBackupFolder(nil) }
          } else {
            if let id = DriveAccess.client, store.backup.bookmark == nil {
              Button("Back up to Google Drive") { Task { await authorize(id) } }
              Text("Uploads only encrypted copies to an Afterthought Backups folder.")
            }
            if let folder = store.backup.folderName {
              LabeledContent("Folder", value: folder)
              Button("Stop saving to folder", role: .destructive) { store.chooseBackupFolder(nil) }
            }
            Button(store.backup.bookmark == nil ? "Choose backup folder" : "Change folder") { chooseFolder = true }
          }
        } header: {
          Text("Automatic copies")
        } footer: {
          VStack(alignment: .leading, spacing: 8) {
            if store.backup.drive == nil {
              Text("Files can’t confirm a cloud upload, so check Drive on another device.")
            }
            Text("Backs up about hourly while open. Older copies may still contain deleted items.")
          }
        }
      }
      if !store.backup.enabled {
        Section {
          if store.hasDeviceCopy {
            Button("Open device backup") {
              legacy = false
              restoreFile = store.deviceCopy
            }
          }
          Button("Choose encrypted backup") {
            legacy = false
            chooseFile = true
          }
          if let url = restoreFile {
            Text(url.lastPathComponent).font(.callout)
            if !legacy {
              SecureField("Recovery key", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button("Restore library") { confirm = true }
              .disabled(!legacy && (try? RecoveryKey.parse(key)) == nil)
          }
          if store.restoring { ProgressView("Checking and restoring…") }
          if let result { Text(result).textSelection(.enabled) }
        } header: {
          Text("Restore")
        } footer: {
          Text("Restore into a fresh install. Automations return paused and apps need reconnecting.")
        }
        DisclosureGroup("Earlier versions") {
          Button("Choose readable JSON export") {
            legacy = true
            chooseFile = true
          }
          Text("Use only your own Afterthought v2 export.")
        }
      } else {
        Section("Restore") {
          Text("To restore, use a fresh install and enter your saved recovery key.")
        }
      }
      if store.hasDeviceCopy && !store.backup.enabled {
        ShareLink(item: store.deviceCopy) { Text("Save device copy to Files") }
      }
    }
    .formStyle()
    .navigationTitle("Backups")
    .navigationBarTitleDisplayMode(.inline)
    .disabled(signingIn || store.backupWorking || store.restoring)
    .sheet(isPresented: $setup) { KeySetup() }
    .fileImporter(isPresented: $chooseFolder, allowedContentTypes: [.folder]) { selection in
      if case .success(let folder) = selection {
        store.chooseBackupFolder(folder)
      } else {
        store.backup.failure = BackupError.destination.rawValue
      }
    }
    .fileImporter(isPresented: $chooseFile, allowedContentTypes: legacy ? [.json] : [.data]) { selection in
      restoreFile = try? selection.get()
      result = restoreFile == nil ? "Choose a readable file in Files." : nil
    }
    .confirmationDialog("Restore into this empty library?", isPresented: $confirm, titleVisibility: .visible) {
      Button("Restore") {
        guard let url = restoreFile else { return }
        let secret = key
        key = ""
        result = nil
        Task { result = await store.restoreBackup(url, key: secret, legacy: legacy) }
      }
    } message: {
      Text("Past requests stay as history. Reconnect apps afterward.")
    }
    .onDisappear { key = "" }
    .onChange(of: legacy) {
      restoreFile = nil
      key = ""
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification))
    { _ in
      key = ""
      setup = false
    }
  }

  private func authorize(_ id: String) async {
    signingIn = true
    defer { signingIn = false }
    do {
      let session = try DriveAccess.begin(id)
      let callback = try await webAuth.authenticate(
        using: session.url, callback: .customScheme(DriveAccess.scheme(id)),
        preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
      let grant = try await DriveAccess.finish(session, callback: callback)
      try store.connectDrive(grant)
    } catch { store.error = "Drive sign-in didn’t finish. Try again or use Files." }
  }
}

private struct KeySetup: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @State private var generated = RecoveryKey.generate()
  @State private var entered = ""
  @State private var checking = false
  @State private var validating = false
  @State private var problem: String?

  var body: some View {
    NavigationStack {
      Form {
        if checking || store.backup.enabled {
          Section {
            SecureField("Recovery key", text: $entered)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Confirm key and back up") {
              guard let key = try? RecoveryKey.parse(entered) else {
                problem = "Enter the complete key."
                return
              }
              if store.backup.enabled {
                validating = true
                let file = store.deviceCopy
                Task {
                  defer { validating = false }
                  do { try await Task.detached { try Archive.read(file, key: key) { _ in } }.value } catch {
                    problem = BackupError.invalid.rawValue
                    return
                  }
                  guard store.canProcess else { return }
                  finishSetup()
                }
                return
              } else if key != (try? RecoveryKey.parse(generated)) {
                problem = "Keys don’t match. Check your saved copy."
                return
              }
              finishSetup()
            }
            if let problem { Text(problem).foregroundStyle(Palette.caution) }
          } footer: {
            Text("Enter the key from your saved copy.")
          }
        } else {
          Section {
            Text(generated).font(.body.monospaced()).textSelection(.enabled).privacySensitive()
            Button("I saved my key") { checking = true }
          } header: {
            Text("Save this recovery key")
          } footer: {
            Text("Store it away from your backups. If you lose it and your phone, backups can’t be recovered.")
          }
        }
      }
      .formStyle()
      .disabled(validating)
      .navigationTitle("Recovery key")
      .overlay { if phase != .active { Palette.canvas.ignoresSafeArea() } }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Cancel") { dismiss() } }
    }
  }

  private func finishSetup() {
    if store.enableBackup(key: entered) { dismiss() }
    else { problem = BackupError.key.rawValue }
  }
}
