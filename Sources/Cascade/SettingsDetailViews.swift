import SwiftUI
#if canImport(CascadeCore)
import CascadeCore
#endif

// MARK: - Window behaviour

struct WindowBehaviorSettingsView: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    var body: some View {
        Form {
            Section("Inactive windows") {
                Toggle("Position inactive windows in the organizer", isOn: $model.settings.positionInactiveWindows)
                Note("Inactive windows are only moved, never minimized and never replaced by pictures. They keep their size unless they would not fit on their display.")
            }
            Section("Small windows") {
                Picker("When a small window is selected", selection: $model.settings.smallWindowPolicy) {
                    ForEach(SmallWindowPolicy.allCases, id: \.self) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }
                SliderRow("Small means narrower than", value: $model.settings.smallWindowWidth, in: 200...1600, step: 20)
                SliderRow("or lower than", value: $model.settings.smallWindowHeight, in: 150...1200, step: 10)
                Note("Windows with a fixed size, such as Calculator, always keep it.")
            }
            Section("Which windows are organized") {
                Toggle("Newly opened windows", isOn: $model.settings.manageNewWindows)
                Toggle("Dialogs", isOn: $model.settings.manageDialogs)
                Toggle("Floating and utility windows", isOn: $model.settings.manageFloatingWindows)
                Toggle("Windows that do not describe themselves as standard windows", isOn: $model.settings.manageNonStandardWindows)
                Note("Minimized, hidden and full-screen windows are left alone and rejoin the organizer when they come back. Panels that float above other windows, popovers and system dialogs are never touched.")
            }
            ExclusionSection(model: model)
        }
        .formStyle(.grouped)
    }
}

struct ExclusionSection: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    var body: some View {
        Section("Excluded applications") {
            if model.settings.excludedBundleIDs.isEmpty {
                Note("No application is excluded.")
            }
            ForEach(model.settings.excludedBundleIDs, id: \.self) { bundleID in
                HStack {
                    Text(bundleID)
                    Spacer()
                    Button("Remove") {
                        model.removeExclusion(bundleID)
                    }
                }
            }
            Menu("Exclude a Running Application") {
                ForEach(model.runningApplications, id: \.bundleID) { app in
                    Button(app.name) {
                        model.addExclusion(app.bundleID)
                    }
                }
            }
            HStack {
                TextField("Bundle identifier, for example com.apple.calculator", text: $model.newExclusion)
                Button("Add") {
                    model.addExclusion(model.newExclusion)
                    model.newExclusion = ""
                }
                .disabled(model.newExclusion.isEmpty)
            }
        }
    }
}

// MARK: - Keyboard shortcuts

struct ShortcutSettingsView: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    var body: some View {
        Form {
            Section("Global shortcuts") {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    ShortcutRow(model: model, action: action)
                }
                Note("Click a shortcut, then type the new combination. Esc cancels, ⌫ removes the shortcut.")
            }
            Section("Activate a window by its position") {
                Toggle("⌃⌥1 … ⌃⌥9 activate the window at that position", isOn: $model.settings.numberShortcutsEnabled)
                Note("In Edge, 1 selects the first inactive window. In Strip, 1 selects the first column.")
            }
            Section("Scrolling Strip shortcuts") {
                Menu("Apply Strip Preset") {
                    ForEach(["Arrows","Vim","Option","Command–Option"],id:\.self) { name in
                        Button(name) { model.stripPreset(name) }
                    }
                }
                ForEach(StripAction.allCases,id:\.self) { action in
                    HStack {
                        Text(action.rawValue)
                        Spacer()
                        Button(model.recordingStrip == action ? "Type shortcut…" : model.settings.stripBinding(action)?.displayString ?? "None") { model.beginStripRecording(action) }
                        Button("Clear") { model.clearStrip(action) }
                    }
                }
                ForEach(model.shortcutProblems.keys.sorted(),id:\.self) { key in
                    Text(key + ": " + (model.shortcutProblems[key] ?? ""))
                }
            }
            Section("Presets") {
                HStack {
                    Button("Use Defaults") {
                        model.useDefaultShortcuts()
                    }
                    Button("Use the ⌥⌘ Shortcuts From the Specification") {
                        model.useSpecificationShortcuts()
                    }
                }
                Note("The defaults add ⌃ to the ⌥⌘F, ⌥⌘P, ⌥⌘R and ⌥⌘O combinations proposed in the specification. Without it they would take Find and Replace, Finder's path bar and similar commands away from every application, because a global shortcut is seen before the active application gets the key.")
            }
        }
        .formStyle(.grouped)
    }
}

struct ShortcutRow: View {
    @ObservedObject var model: SettingsModel
    private let action: ShortcutAction

    init(model: SettingsModel, action: ShortcutAction) {
        self.action = action
        self.model = model
    }

    var body: some View {
        HStack {
            Text(action.title)
            Spacer()
            if let problem = model.shortcutProblems[action.rawValue] {
                Text(problem)
                    .font(.caption)
                    .foregroundColor(.orange)
            }
            Button(model.shortcutText(for: action)) {
                if model.recordingAction == action {
                    model.cancelRecording()
                } else {
                    model.beginRecording(action)
                }
            }
            .frame(minWidth: 130)
            Button("Clear") {
                model.clearShortcut(action)
            }
            .disabled(model.settings.combo(for: action) == nil)
        }
    }
}

// MARK: - Displays

struct DisplaySettingsView: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    var body: some View {
        Form {
            if model.displays.isEmpty {
                Section {
                    Note("No display information yet.")
                }
            }
            ForEach(model.displays, id: \.key) { display in
                DisplaySection(model: model, display: display)
            }
            Section {
                Note("Every display has its own organizer and its own active window. A display's settings are remembered and used again when it is reconnected.")
            }
        }
        .formStyle(.grouped)
    }
}

struct DisplaySection: View {
    @ObservedObject var model: SettingsModel
    private let display: DisplayDescriptor

    init(model: SettingsModel, display: DisplayDescriptor) {
        self.display = display
        self.model = model
    }

    private var title: String {
        return display.isMain ? "\(display.name) (primary)" : display.name
    }

    private var overrideBinding: Binding<DisplayOverride> {
        let key = display.key
        return Binding<DisplayOverride>(get: { self.model.displayOverride(for: key) },
                                        set: { self.model.setDisplayOverride($0, for: key) })
    }

    private var usesCustomOrganizer: Bool {
        return model.displayOverride(for: display.key).usesCustomOrganizer
    }

    var body: some View {
        Section(title) {
            Picker("Layout mode",selection:overrideBinding.layoutMode) {
                Text("Use Global Layout").tag(nil as LayoutMode?)
                ForEach(LayoutMode.allCases,id:\.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            Toggle("Organize windows on this display", isOn: overrideBinding.isEnabled)
            Toggle("Use different organizer settings here", isOn: overrideBinding.usesCustomOrganizer)
            if usesCustomOrganizer {
                Picker("Organizer position", selection: overrideBinding.organizer.edge) {
                    ForEach(OrganizerEdge.allCases, id: \.self) { edge in
                        Text(edge.displayName).tag(edge)
                    }
                }
                .pickerStyle(.segmented)
                SliderRow("Exposed edge", value: overrideBinding.organizer.edgeSize, in: 8...120, step: 2)
                SliderRow("Maximum size", value: overrideBinding.organizer.thickness, in: 40...600, step: 10)
                Toggle("Always reserve the full size", isOn: overrideBinding.organizer.reserveFullThickness)
            }
        }
    }
}

// MARK: - Diagnostics

struct DiagnosticsView: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    private var unorganized: [OrganizerWindowSummary] {
        return model.windows.filter { $0.hasProblem }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Note("The report lists what macOS lets \(AppIdentity.name) see and do: every application and window, whether each can be moved, and what the organizer is doing with it. The move test shifts each window by one point and puts it back.")
            ForEach(unorganized, id: \.id) { window in
                HStack {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundColor(.orange)
                    Text("\(window.displayName): \(window.note ?? "could not be organized")")
                        .font(.caption)
                        .lineLimit(2)
                }
            }
            HStack {
                Button("Run Diagnostics") {
                    model.send(.runDiagnostics(moveTest: false))
                }
                Button("Run With Move Test") {
                    model.send(.runDiagnostics(moveTest: true))
                }
                Spacer()
                Button("Copy Report") {
                    model.send(.copyDiagnostics)
                }
                .disabled(model.diagnosticsReport.isEmpty)
                Button("Show Log File") {
                    model.send(.revealLog)
                }
            }
            ScrollView {
                Text(model.diagnosticsReport.isEmpty ? "No report yet." : model.diagnosticsReport)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .border(Color.secondary.opacity(0.3))
        }
        .padding(12)
    }
}
