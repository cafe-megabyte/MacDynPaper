import AppKit

// AppKit lifecycle (PLAN §5): no SwiftUI App or Scene. SwiftUI is only the window content.
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.run()
