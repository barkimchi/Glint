import AppKit

/// `--menu-selftest`: what's in the menu bar menu, and that every row does something. Opens nothing.
@MainActor
enum MenuSelfTest {
    static func run(_ app: AppController) {
        let log = { (s: String) in ScrollTest.log("menu-selftest " + s) }
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        // These only show when there's something to do about them, so they depend on this Mac.
        let rare = ["Grant Screen", "Fix Accessibility"]
        let rows = menu.items.filter { i in !rare.contains { i.title.hasPrefix($0) } }
        let titles = rows.map { $0.isSeparatorItem ? "-" : $0.title }
        let want = ["Capture Area", "Capture Window", "Grab Text", "Record Screen", "More Captures", "-",
                    "Capture History…", "Keep Window on Top…", "Keep Screen On", "-", "Settings…", "Quit Glint"]
        log("rows ok=\(titles == want) \(titles.joined(separator: "|"))")
        let more = menu.items.first { $0.title == "More Captures" }?.submenu?.items ?? []
        log("more captures ok=\(more.map { $0.isSeparatorItem ? "-" : $0.title } == ["Fullscreen", "Scrolling", "Full Page", "-", "Open Save Folder"])")
        func works(_ items: [NSMenuItem]) -> Bool {
            items.allSatisfy { i in
                if i.isSeparatorItem { return true }
                if let sub = i.submenu { return !sub.items.isEmpty && works(sub.items) }
                guard let a = i.action else { return false }
                return (i.target ?? NSApp).responds(to: a)
            }
        }
        log("every row does something ok=\(works(menu.items))")
        app.menuNeedsUpdate(menu)
        log("opening it again adds nothing ok=\(menu.items.filter { $0.title == "Capture Area" }.count == 1)")
        log("nothing locked, no unlock row ok=\(!Pins.hasLocked && !titles.contains("Unlock Pinned Screenshots"))")
        NSApp.terminate(nil)
    }
}
