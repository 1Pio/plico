#if DAILY
  import SwiftUI

  struct SetupView: View {
    @ObservedObject var model: DailyController
    var body: some View {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Image(systemName: "square.stack.3d.up.fill").font(.title).foregroundStyle(.tint)
          Text("Plico").font(.title2.weight(.semibold))
          Spacer()
          Button("Practice", systemImage: "keyboard") { model.practice() }
        }
        Picker("Settings", selection: $model.page) {
          Text("Browsers").tag(0)
          Text("Recovery").tag(1)
          Text("Shortcuts").tag(2)
        }.pickerStyle(.segmented).labelsHidden()
        ScrollView {
          VStack(alignment: .leading, spacing: 15) {
            switch model.page {
            case 0: browsers
            case 1: recovery
            default: shortcuts
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
        }
        Divider()
        HStack {
          Text(
            model.message.isEmpty
              ? "Practice uses sample tabs and needs no permissions." : model.message
          )
          .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          Spacer()
          Button("Recheck") {
            model.message = ""
            model.refresh()
          }
        }.frame(minHeight: 35)
      }.padding(22).frame(width: 525, height: 568)
        .alert(
          "Forget saved layouts for " + model.forget + "?",
          isPresented: Binding(
            get: { !model.forget.isEmpty }, set: { if !$0 { model.forget = "" } }),
          presenting: model.forget
        ) { browser in
          Button("Forget", role: .destructive) { model.toggleHistory(browser, forget: true) }
          Button("Cancel", role: .cancel) {}
        } message: { _ in
          Text(
            "This removes the local recovery key and moves the encrypted snapshots to Trash. They cannot be restored without the key."
          )
        }
    }
    func row(
      _ title: String, _ detail: String, _ action: String, _ disabled: Bool = false,
      perform: @escaping () -> Void
    ) -> some View {
      HStack(alignment: .top, spacing: 14) {
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.headline)
          Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer()
        Button(action, action: perform).disabled(disabled)
      }
    }
    @ViewBuilder var browsers: some View {
      row(
        "Keyboard access",
        model.trusted
          ? "Accessibility allowed. Shortcuts are scoped to the connected browser."
          : "Allow Plico in Privacy & Security → Accessibility to control tabs while the browser has focus.",
        model.trusted ? "Manage…" : "Allow…"
      ) { model.permission() }
      Divider()
      row(
        "Ardia",
        !model.cli
          ? "Enable Command Line in Ardia Settings → Plugins. No extension is needed."
          : model.state
            + ". Uses the official CLI to read tab titles, addresses and groups, and apply your commands.",
        model.enabled ? "Disconnect" : "Connect", !model.enabled && (!model.trusted || !model.cli)
      ) { model.toggleArdia() }
      Divider()
      row(
        "Helium",
        model.legacy
          ? "The original Plico is running. Keep it, or disable its extension before connecting Plico."
          : model.heliumStatus
            + ". Requires the included extension and a local native messaging host.",
        model.bridge ? "Disconnect" : "Set up…", !model.bridge && (!model.trusted || model.legacy)
      ) { model.toggleBridge() }
      if model.bridge {
        HStack {
          Text(
            model.bridgeInstructions
          ).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
          Button("Show folder") { model.revealBridge() }
        }
      }
      Divider()
      Toggle(
        "Show current tab position while browsing",
        isOn: Binding(
          get: { model.location },
          set: {
            model.location = $0
            Preferences.defaults.set($0, forKey: "showLocation")
          }))
      Toggle(
        "Open at login", isOn: Binding(get: { model.login }, set: { _ in model.toggleLogin() }))
    }
    @ViewBuilder var recovery: some View {
      Text("Keep the last eight layouts before tab loss").font(.headline)
      Text(
        "By default layouts stay in memory for this session. To recover after a restart, save titles, full URLs and group order in an encrypted file on this Mac. The key is kept in Keychain. URLs may contain sensitive information."
      ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      ForEach(["Ardia", "Helium"], id: \.self) { browser in
        Divider()
        let active = Preferences.saving(browser)
        let failed = Preferences.defaults.bool(forKey: "storageError" + browser)
        row(
          browser,
          failed
            ? "Storage unavailable. Using memory only. Check Keychain and try again."
            : active ? "Encrypted on this Mac" : "Memory only",
          active ? "Stop saving" : "Save locally…"
        ) { model.toggleHistory(browser) }
        if active || failed
          || FileManager.default.fileExists(atPath: Preferences.recovery(browser).path)
        {
          Button("Forget saved layouts…", role: .destructive) { model.forget = browser }
        }
      }
      Divider()
      Text(
        "Press ⌘⌥R in the browser. Choose a layout with the arrow keys, then press Return to reopen missing pages or Escape to cancel. Only eligible web pages can be restored. Forms and logins are not backed up."
      ).font(.callout).fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder var shortcuts: some View {
      Text("Hold Command to preview. Release to switch.").font(.headline)
      Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 9) {
        shortcut("⌘ H / L", "Move along the strip")
        shortcut("⌘ J / K", "Move within a stack")
        shortcut("⌘ 1–9", "Go to the remembered tab in a stack")
        shortcut("Add ⇧", "Move a tab, or send it to a numbered stack")
        shortcut("⌘ B", "Keep the strip open. Return commits, Esc cancels.")
        shortcut("⌃ Tab", "Cycle recent tabs. Shift reverses direction.")
        shortcut("⌘ W / M", "Close the highlighted tab while open, or mute")
        shortcut("⌘ T", "Use Ardia's search or Plico's Helium search")
        shortcut("⌘ ⌥ R", "Preview recovery")
      }
      Text(
        "In Ardia, use ⌘⇧↑ to move up. Native ⌘⇧K can close every other tab if Plico is unavailable."
      ).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      Text(
        "In Practice, click the strip to focus it. H J K L, numbers and arrows work without Command."
      ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    func shortcut(_ key: String, _ label: String) -> some View {
      GridRow {
        Text(key).fontWeight(.medium)
        Text(label).foregroundStyle(.secondary)
      }
    }
  }
#endif
