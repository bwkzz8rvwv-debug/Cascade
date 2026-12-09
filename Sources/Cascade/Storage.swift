import AppKit
import ServiceManagement
#if canImport(CascadeCore)
import CascadeCore
#endif

/// Names and locations that depend on how the application was built.
enum AppIdentity {
    /// The name shown in menus and dialogs (taken from the bundle, so that renaming the
    /// product only needs a change in the build script).
    static var name: String {
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
            return name
        }
        return "Cascade"
    }

    static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(short) (\(build))"
    }

    static var bundleIdentifier: String {
        return Bundle.main.bundleIdentifier ?? "com.example.Cascade"
    }

    /// ~/Library/Application Support/<name>
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(name, isDirectory: true)
    }

    /// ~/Library/Logs/<name>
    static var logDirectory: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        return base.appendingPathComponent("Logs", isDirectory: true).appendingPathComponent(name, isDirectory: true)
    }
}

/// Keeps the original geometry of organized windows on disk, so that it can still be
/// restored after this application has been restarted or has crashed.
final class FileWindowStateStore: WindowStateStore {
    private let url: URL

    init() {
        url = AppIdentity.supportDirectory.appendingPathComponent("window-state.json")
    }

    func load() -> [PersistedWindowState] {
        guard let data = try? Data(contentsOf: url) else {
            return Array<PersistedWindowState>()
        }
        if let states = try? JSONDecoder().decode([PersistedWindowState].self, from: data) {
            return states
        }
        return Array<PersistedWindowState>()
    }

    func save(_ states: [PersistedWindowState]) {
        do {
            if states.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                return
            }
            try FileManager.default.createDirectory(at: AppIdentity.supportDirectory, withIntermediateDirectories: true, attributes: nil)
            let data = try JSONEncoder().encode(states)
            try data.write(to: url, options: .atomic)
        } catch {
            CascadeLog.warning("Could not save window state: \(error.localizedDescription)")
        }
    }
}

/// Loads and saves the preferences.
enum SettingsStorage {
    private static let key = "settings.v1"
    private static let welcomeKey = "welcomeShown"

    static func load() -> AppSettings {
        if let data = UserDefaults.standard.data(forKey: key), let settings = AppSettings.decode(from: data) {
            return settings.sanitized()
        }
        return AppSettings()
    }

    static func save(_ settings: AppSettings) {
        if let data = settings.encodedData() {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static var welcomeShown: Bool {
        get { return UserDefaults.standard.bool(forKey: welcomeKey) }
        set { UserDefaults.standard.set(newValue, forKey: welcomeKey) }
    }
}

/// Appends log lines to ~/Library/Logs/<name>/<name>.log.
final class FileLogger {
    private let url: URL
    private var handle: FileHandle?
    private let formatter: DateFormatter
    private static let maximumSize: UInt64 = 1_000_000

    init() {
        url = AppIdentity.logDirectory.appendingPathComponent("\(AppIdentity.name).log")
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        open()
    }

    var fileURL: URL {
        return url
    }

    func write(level: CascadeLogLevel, message: String) {
        guard let handle = handle else {
            return
        }
        let line = "\(formatter.string(from: Date())) [\(level.label)] \(message)\n"
        if let data = line.data(using: .utf8) {
            handle.write(data)
        }
    }

    private func open() {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: AppIdentity.logDirectory, withIntermediateDirectories: true, attributes: nil)
            // Start a fresh file once the old one has grown large; keep one predecessor.
            if let attributes = try? manager.attributesOfItem(atPath: url.path),
               let size = attributes[FileAttributeKey.size] as? NSNumber,
               size.uint64Value > FileLogger.maximumSize {
                let previous = url.deletingPathExtension().appendingPathExtension("previous.log")
                if manager.fileExists(atPath: previous.path) {
                    try manager.removeItem(at: previous)
                }
                try manager.moveItem(at: url, to: previous)
            }
            if !manager.fileExists(atPath: url.path) {
                _ = manager.createFile(atPath: url.path, contents: nil, attributes: nil)
            }
            let created = try FileHandle(forWritingTo: url)
            _ = created.seekToEndOfFile()
            handle = created
        } catch {
            handle = nil
        }
    }
}

/// "Launch at login", backed by the system's login-item service.
enum LoginItem {
    static var isEnabled: Bool {
        return SMAppService.mainApp.status == .enabled
    }

    /// Returns nil on success, otherwise the reason the system gave.
    static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
