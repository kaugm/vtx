import AppKit

// A terminal is no place for AutoFill (contacts, passwords): keep AppKit
// from adding it to the right-click menu. Registered defaults, so a user
// setting for these keys still wins.
UserDefaults.standard.register(defaults: [
    "NSAutoFillHeuristicControllerEnabled": false,
    "NSAutoFillHeuristicsEnabled": false,
    "NSAutoFillSystemInsertMenuEnabled": false,
    "NSAutoFillOrSystemInsertMenuEnabled": false,
])

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
