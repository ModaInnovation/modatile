import AppKit
import ModaDesign

ModaTheme.registerBrandFont()

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let controller = MainActor.assumeIsolated {
    TileIntentBridge.shared.isLaunching = true
    return TileController()
}
application.delegate = controller
application.run()
