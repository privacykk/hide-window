import Foundation
import os

/// 统一日志入口。subsystem 取 bundle id，按模块分 category（见 CONVENTIONS.md）。
enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.kevin.hidewindow"

    static let dock = Logger(subsystem: subsystem, category: "dock")
    static let ax = Logger(subsystem: subsystem, category: "ax")
    static let screen = Logger(subsystem: subsystem, category: "screen")
    static let permission = Logger(subsystem: subsystem, category: "permission")
    static let settings = Logger(subsystem: subsystem, category: "settings")
}