import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller: NSApplicationDelegate = CommandLine.arguments.contains("--probe") ? ProbeController() : AppController()
app.delegate = controller
app.run()
