// Google Chrome (GPU): forwards every launch, URL and file to Google Chrome with
// the env from Info.plist XEMTLEnv, then quits. Chrome itself is never modified.
import Cocoa

let info = Bundle.main.infoDictionary ?? [:]
let targetID = info["XEMTLTarget"] as? String ?? "com.google.Chrome"
let env = info["XEMTLEnv"] as? [String: String] ?? [:]

final class Forwarder: NSObject, NSApplicationDelegate {
    var pending: [URL] = []
    var sent = false

    func application(_ app: NSApplication, open urls: [URL]) {
        pending += urls
        if sent { forward() }   // a URL that arrives after the first forward still goes through
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        // open-URL/file events are delivered before this; next turn catches late ones.
        DispatchQueue.main.async { self.forward() }
    }

    func forward() {
        guard let target = NSWorkspace.shared.urlForApplication(withBundleIdentifier: targetID) else {
            NSLog("Google Chrome (GPU): %@ not found", targetID); exit(1)
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.environment = env      // merged into the launched app's env (only used if it is not already running)
        cfg.activates = true
        let urls = pending; pending = []; sent = true
        let done: (NSRunningApplication?, Error?) -> Void = { _, err in
            if let err = err { NSLog("Google Chrome (GPU): open failed: %@", err.localizedDescription) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self.pending.isEmpty { NSApp.terminate(nil) } }
        }
        if urls.isEmpty {
            NSWorkspace.shared.openApplication(at: target, configuration: cfg, completionHandler: done)
        } else {
            NSWorkspace.shared.open(urls, withApplicationAt: target, configuration: cfg, completionHandler: done)
        }
    }
}

let delegate = Forwarder()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
