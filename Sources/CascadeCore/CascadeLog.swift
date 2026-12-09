import Foundation

public enum CascadeLogLevel: Int, Comparable {
    case debug = 0
    case info = 1
    case warning = 2
    case error = 3

    public static func < (lhs: CascadeLogLevel, rhs: CascadeLogLevel) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .debug: return "debug"
        case .info: return "info"
        case .warning: return "warn"
        case .error: return "error"
        }
    }
}

/// Minimal logging facility: keeps the most recent lines in memory (for the diagnostics
/// report) and forwards every line to an optional sink (the application writes a log file).
///
/// The organizer does all its work on the main thread, so no locking is done here.
public enum CascadeLog {
    public static var minimumLevel: CascadeLogLevel = .info
    public static var sink: ((CascadeLogLevel, String) -> Void)?
    public static let capacity = 400

    private static var lines = Array<String>()

    public static func debug(_ message: @autoclosure () -> String) {
        write(.debug, message)
    }

    public static func info(_ message: @autoclosure () -> String) {
        write(.info, message)
    }

    public static func warning(_ message: @autoclosure () -> String) {
        write(.warning, message)
    }

    public static func error(_ message: @autoclosure () -> String) {
        write(.error, message)
    }

    /// The most recent log lines, oldest first.
    public static var recentLines: [String] {
        return lines
    }

    public static func clear() {
        lines.removeAll()
    }

    private static func write(_ level: CascadeLogLevel, _ message: () -> String) {
        if level < minimumLevel {
            return
        }
        let text = message()
        let line = "[\(level.label)] \(text)"
        lines.append(line)
        if lines.count > capacity {
            lines.removeFirst(lines.count - capacity)
        }
        if let sink = sink {
            sink(level, text)
        }
    }
}
