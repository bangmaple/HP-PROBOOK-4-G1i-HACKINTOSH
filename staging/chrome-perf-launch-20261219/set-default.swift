// usage: swift set-default.swift <path-to-app>  -- makes it the default for http/https/html (macOS asks to confirm)
import Cocoa
import UniformTypeIdentifiers
let app = URL(fileURLWithPath: CommandLine.arguments[1])
let g = DispatchGroup()
func done(_ what: String) -> (Error?) -> Void { g.enter(); return { e in print(what, e.map { "failed: \($0.localizedDescription)" } ?? "ok"); g.leave() } }
NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "http", completion: done("http/https"))
NSWorkspace.shared.setDefaultApplication(at: app, toOpen: .html, completion: done("html"))
g.notify(queue: .main) { exit(0) }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 120)); exit(1)
