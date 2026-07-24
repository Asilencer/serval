import SwiftUI
import Foundation

private func handleUncaughtException(_ exception: NSException) {
    let name = exception.name.rawValue
    let reason = exception.reason ?? ""
    let stack = exception.callStackSymbols.joined(separator: "\n")
    diagLog("Uncaught NSException: \(name) reason: \(reason)\n\(stack)")
}

extension Notification.Name {
    static let servalRefreshCurrentData = Notification.Name(
        "Serval.refreshCurrentData"
    )
}

@main
struct ServalApp: App {
    init() {
        NSSetUncaughtExceptionHandler(handleUncaughtException)
    }

    var body: some Scene {
        WindowGroup {
            ServalRootView()
        }
        .defaultSize(width: 1380, height: 860)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandMenu("数据") {
                Button("刷新当前数据") {
                    NotificationCenter.default.post(
                        name: .servalRefreshCurrentData,
                        object: nil
                    )
                }
                .keyboardShortcut("r")
            }
        }
    }
}
