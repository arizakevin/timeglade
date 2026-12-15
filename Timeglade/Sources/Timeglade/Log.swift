import os

/// Logging. Anything you may want to confirm later uses `.notice` or higher: macOS does not keep `.info` lines.
/// Read with: /usr/bin/log show --last 1h --style compact --predicate 'subsystem == "com.chelonelabs.timeglade"'
enum Log {
    static let subsystem = "com.chelonelabs.timeglade"
    static let app = Logger(subsystem: subsystem, category: "app")
    static let engine = Logger(subsystem: subsystem, category: "engine")
    static let shortcuts = Logger(subsystem: subsystem, category: "shortcuts")
}
