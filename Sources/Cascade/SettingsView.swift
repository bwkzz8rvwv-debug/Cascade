import SwiftUI
#if canImport(CascadeCore)
import CascadeCore
#endif

// The settings interface. Every view reads and writes `SettingsModel`; none of them keeps
// state of its own, and none of them contains window-management logic.

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    var body: some View {
        TabView {
            GeneralSettingsView(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
            OrganizerSettingsView(model: model)
                .tabItem { Label("Organizer", systemImage: "rectangle.stack") }
            StripSettingsView(model:model)
                .tabItem { Label("Scrolling Strip",systemImage:"rectangle.split.3x1") }
            FocusSettingsView(model: model)
                .tabItem { Label("Focus Mode", systemImage: "viewfinder") }
            WindowBehaviorSettingsView(model: model)
                .tabItem { Label("Windows", systemImage: "macwindow") }
            ShortcutSettingsView(model: model)
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
            DisplaySettingsView(model: model)
                .tabItem { Label("Displays", systemImage: "display") }
            DiagnosticsView(model: model)
                .tabItem { Label("Diagnostics", systemImage: "stethoscope") }
        }
        .padding(12)
        .frame(minWidth: 600, minHeight: 460)
    }
}

/// A slider with its title in front and the current value behind it.
struct SliderRow: View {
    private let title: String
    private let value: Binding<Double>
    private let range: ClosedRange<Double>
    private let step: Double

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double) {
        self.title = title
        self.value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        HStack {
            Text(title)
            Slider(value: value, in: range, step: step)
            Text("\(Int(value.wrappedValue.rounded())) pt")
                .monospacedDigit()
                .frame(width: 60, alignment: .trailing)
        }
    }
}

/// Small grey explanatory text.
struct Note: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    private var statusText: String {
        let status = model.status
        if !status.isEnabled {
            return "Organization is turned off."
        }
        if status.isPaused {
            return "Organization is paused."
        }
        if status.problemCount > 0 {
            return "Organizing \(status.organizedCount) window(s). \(status.problemCount) could not be organized — see Diagnostics."
        }
        return "Organizing \(status.organizedCount) window(s)."
    }

    private var launchAtLoginBinding: Binding<Bool> {
        return Binding<Bool>(get: { self.model.launchAtLogin }, set: { self.model.setLaunchAtLogin($0) })
    }

    var body: some View {
        Form {
            Section("Status") {
                if model.status.needsPermission {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text("Accessibility access is needed before windows can be organized.")
                        Spacer()
                        Button("Grant Access…") {
                            model.send(.requestPermission)
                        }
                    }
                } else {
                    Text(statusText)
                }
                HStack {
                    Button(model.status.isPaused ? "Resume" : "Pause Organization") {
                        model.send(.togglePause)
                    }
                    Button("Reorganize Now") {
                        model.send(.reorganize)
                    }
                    Button("Restore Previous Layout") {
                        model.send(.restoreLayout)
                    }
                }
                Note("“Restore Previous Layout” gives every window its own size and position back and pauses organization.")
            }
            Section("Organization") {
                Toggle("Organize windows automatically", isOn: $model.settings.organizationEnabled)
                Toggle("Start managing windows that are already open", isOn: $model.settings.manageExistingWindows)
                Toggle("Give windows their own size and position back when quitting", isOn: $model.settings.restoreLayoutOnQuit)
            }
            Section("Application") {
                Toggle("Launch at login", isOn: launchAtLoginBinding)
                if let problem = model.launchAtLoginError {
                    Note("Could not change the login item: \(problem)")
                }
                Toggle("Show menu bar icon", isOn: $model.settings.showMenuBarIcon)
                Note("While the icon is hidden, open \(AppIdentity.name) again from the Applications folder to get back to this window.")
                Button("Reset All Settings") {
                    model.resetAllSettings()
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Organizer

struct OrganizerSettingsView: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    private var sizeTitle: String {
        return model.settings.organizer.edge.stacksHorizontally ? "Maximum width" : "Maximum height"
    }

    var body: some View {
        Form {
            Section("Position") {
                Picker("Organizer position", selection: $model.settings.organizer.edge) {
                    ForEach(OrganizerEdge.allCases, id: \.self) { edge in
                        Text(edge.displayName).tag(edge)
                    }
                }
                .pickerStyle(.segmented)
                Note("Inactive windows sit behind the active window and show one edge on this side of the screen.")
            }
            Section("Size") {
                SliderRow("Exposed edge", value: $model.settings.organizer.edgeSize, in: 8...120, step: 2)
                SliderRow("Extra spacing between edges", value: $model.settings.organizer.edgeSpacing, in: 0...60, step: 2)
                SliderRow(sizeTitle, value: $model.settings.organizer.thickness, in: 40...600, step: 10)
                Toggle("Always reserve the full size", isOn: $model.settings.organizer.reserveFullThickness)
                Note("Normally the organizer is only as large as the edges it shows, and the active window uses the rest. When there are more windows than fit, the spacing is given up first, then the edges get narrower.")
                Stepper(value: $model.settings.organizer.maxVisibleWindows, in: 1...40) {
                    Text("Windows with a full edge: \(model.settings.organizer.maxVisibleWindows)")
                }
                Note("Older windows beyond this number are reduced to thin slivers at the screen edge. They stay clickable and are listed in the menu bar.")
                SliderRow("Stagger across the stack", value: $model.settings.organizer.windowOffset, in: 0...80, step: 2)
                Note("With a stagger, small windows are spread out step by step instead of staying at their own position.")
            }
            Section("Order") {
                Picker("Window order", selection: $model.settings.ordering) {
                    ForEach(OrderingMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                if model.settings.ordering.requiresStackingEnforcement {
                    Note("macOS has no way to put another application's window at a chosen depth. This order is produced by raising windows one after the other after a switch, which can flicker briefly. “Most recent first” never needs it.")
                }
                if model.settings.ordering == .manual {
                    Toggle("Drop a window on the organizer to move it there", isOn: $model.settings.dragReorderEnabled)
                    ManualOrderList(model: model)
                }
            }
            Section("Transitions") {
                Picker("Window transitions", selection: $model.settings.transition) {
                    ForEach(OrganizerTransition.allCases, id: \.self) { transition in
                        Text(transition.displayName).tag(transition)
                    }
                }
                Toggle("Tint window borders using app icons", isOn: $model.settings.iconBorders)
                Note("Reduce Motion in macOS turns off window transitions.")
            }
        }
        .formStyle(.grouped)
    }
}

/// The inactive windows in organizer order, with buttons to move them (manual order only).
struct ManualOrderList: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    private var stacked: [OrganizerWindowSummary] {
        return model.windows.filter { $0.role == .stacked }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if stacked.isEmpty {
                Note("No inactive windows at the moment.")
            }
            ForEach(stacked, id: \.id) { window in
                HStack {
                    Text("\(window.stackPosition ?? 0).")
                        .monospacedDigit()
                        .frame(width: 26, alignment: .trailing)
                    Text(window.displayName)
                        .lineLimit(1)
                    Spacer()
                    Button("Closer") {
                        model.send(.moveWindow(window.id, -1))
                    }
                    Button("Further") {
                        model.send(.moveWindow(window.id, 1))
                    }
                }
            }
        }
    }
}

// MARK: - Focus mode

struct FocusSettingsView: View {
    @ObservedObject var model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    var body: some View {
        Form {
            Section("Focus mode") {
                Toggle("Focus mode", isOn: $model.settings.focusModeEnabled)
                Note("With Focus mode on, the window you select moves into the space next to the organizer. With it off, the selected window returns to its own size and position, and only the inactive windows are organized.")
                Toggle("Expand the selected window to fill that space", isOn: $model.settings.expandSelectedWindows)
                    .disabled(!model.settings.focusModeEnabled)
                Toggle("Give windows their own size back when they leave that space", isOn: $model.settings.restoreSizeWhenLeavingWorkspace)
                    .disabled(!model.settings.focusModeEnabled)
                Note("Leaving this off makes switching fastest: a window that has been expanded once only has to be moved afterwards, not resized.")
            }
            Section("Margins") {
                SliderRow("Margin around the active window", value: $model.settings.workspaceMargin, in: 0...60, step: 1)
            }
            Section {
                Note("Focus mode never uses the macOS full-screen mode: no new Space is created and the menu bar stays where it is.")
            }
        }
        .formStyle(.grouped)
    }
}

struct StripSettingsView: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        Form {
            Section("Layout Mode") {
                Picker("Global layout",selection:$model.settings.layoutMode) {
                    ForEach(LayoutMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                Text("In Scrolling Strip, open three windows, hold Option and scroll sideways, then release and type.")
                Picker("Reveal focused column",selection:$model.settings.strip.centering) {
                    ForEach(StripCentering.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                SliderRow("Inner gap",value:$model.settings.strip.innerGap,in:0...64,step:1)
                SliderRow("Outer gap",value:$model.settings.strip.outerGap,in:0...64,step:1)
                SliderRow("Visible edge",value:$model.settings.strip.sliver,in:1...32,step:1)
                SliderRow("Scroll sensitivity",value:$model.settings.strip.sensitivity,in:0.25...3,step:0.25)
                Toggle("Reverse strip scrolling",isOn:$model.settings.strip.reverse)
            }
            Section("Preview") {
                GeometryReader { geo in
                    let gap = model.settings.strip.innerGap / 4
                    HStack(spacing:gap) {
                        ForEach([0.25,0.5,1.0/3],id:\.self) { width in
                            RoundedRectangle(cornerRadius:4).fill(Color.accentColor.opacity(width+0.2))
                                .frame(width:max(1,geo.size.width*width-gap))
                        }
                    }.padding(model.settings.strip.outerGap/4)
                }.frame(height:48).clipped().accessibilityLabel("Preview of strip column widths and gaps")
                Toggle("Show navigation mini-map",isOn:$model.settings.strip.miniMap)
                Toggle("Resume strip session",isOn:$model.settings.strip.resumeSession)
                Picker("Bare horizontal swipe (experimental)",selection:$model.settings.strip.bareFingers) {
                    Text("Off").tag(0)
                    Text("3 fingers").tag(3)
                    Text("4 fingers").tag(4)
                }
                Note("Option-scroll works with horizontal trackpad gestures and mouse wheels. Bare swipes require macOS to deliver touch events. Mission Control, switching full-screen apps, and Three Finger Drag can take priority. If no touch events arrive, use Option-scroll or keyboard navigation. Control–Option shortcuts may overlap with VoiceOver. Change bindings in Shortcuts.")
            }
            Section("Width cycle") {
                ForEach([0.25,1.0/3,0.5,2.0/3,0.75,1],id:\.self) { width in
                    Toggle(String(format:"%.0f%%",width*100),isOn:Binding(get:{ model.settings.strip.presets.contains(width) },set:{ on in
                        var values = model.settings.strip.presets.filter { $0 != width }
                        if on { values.append(width) }
                        if !values.isEmpty { model.settings.strip.presets = values.sorted() }
                    }))
                }
            }
        }.formStyle(.grouped)
    }
}
