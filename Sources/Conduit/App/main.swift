import AppKit

let app = NSApplication.shared

let delegate = MainActor.assumeIsolated {
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    return delegate
}

app.run()
