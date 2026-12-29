import AppKit
import SwiftUI
import Charts

#if !CHECKS
@main @MainActor struct Boot {
    static func main() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--probe") {
            Task {
                let mac = MacProvider()
                _ = await mac.sample()
                try? await Task.sleep(for:.seconds(1))
                let s = await mac.sample()
                print(s.m,s.facts.map { $0.children.count })
                exit(0)
            }
            dispatchMain()
        }
        if args.contains("--collector-benchmark") {
            benchmark(Model())
            dispatchMain()
        }
        let app = NSApplication.shared
        if args.contains("--tour") {
            Task {
                do { try await renderTour(); exit(0) }
                catch { print(error.localizedDescription); exit(1) }
            }
            RunLoop.main.run()
            return
        }
        if args.contains("--snapshots") {
            Task { await renderPanels(); exit(0) }
            RunLoop.main.run()
            return
        }
        let delegate = Delegate()
        app.delegate = delegate
        if NSScreen.screens.isEmpty && args.contains("--benchmark") {
            print("No screen · model, menu formatting and providers only")
            delegate.model.didUpdate = { [weak delegate] in delegate?.refresh() }
            benchmark(delegate.model)
            RunLoop.main.run()
        } else {
            app.setActivationPolicy(.accessory)
            app.run()
        }
        withExtendedLifetime(delegate) {}
    }
}
#endif

@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    let model = Model()
    var item: NSStatusItem!
    let pop = NSPopover()
    var dashboard: NSWindow?
    var last = [StatusMetric:Date]()
    var labels = [StatusMetric:String]()
    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(click)
        item.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        item.button?.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "NexusBar · Right-click for shortcuts"
        pop.behavior = .transient
        pop.delegate = self
        let editMenu = NSMenu(title:"Edit")
        for (name,selector,key) in [("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            editMenu.addItem(withTitle:name,action:NSSelectorFromString(selector),keyEquivalent:key)
        }
        let menu = NSMenu()
        menu.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = NSMenu(title:"NexusBar")
        menu.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = editMenu
        NSApp.mainMenu = menu
        model.didReset = { [weak self] in
            self?.labels = [:]
            self?.last = [:]
            self?.refresh()
            self?.last = [:]
        }
        model.didUpdate = { [weak self] in self?.refresh() }
        model.expand = { [weak self] in self?.openDashboard() }
        refresh()
        if ProcessInfo.processInfo.arguments.contains("--benchmark") { benchmark(model) }
        else if ProcessInfo.processInfo.arguments.contains("--demo") {
            model.toggleDemo()
            model.savedConfig = nil
        } else { model.load() }
        for name in [NSWorkspace.didWakeNotification,NSWorkspace.willSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(power(_:)),name:name,object:nil)
        }
        if ProcessInfo.processInfo.arguments.contains("--dashboard") { openDashboard() }
    }
    @objc func power(_ note: Notification) {
        if note.name == NSWorkspace.didWakeNotification { model.start() }
        else { model.tasks.forEach { $0.cancel() } }
    }
    func refresh() {
        let config = model.config
        let now = Date()
        for metric in config.menu {
            let wait = Double(config.refresh[metric.rawValue] ?? 0)
            if now.timeIntervalSince(last[metric] ?? .distantPast)<wait { continue }
            let key = String(describing:metric)
            let v = fmt(key,model.mac?.m[key])
            switch metric {
            case .nodes: labels[metric] = config.cluster.isEmpty ? nil : model.count
            case .up: labels[metric] = "↑"+v
            case .down: labels[metric] = "↓"+v
            default: labels[metric] = v+" "+metric.rawValue
            }
            last[metric] = now
        }
        let label = (model.demo ? " DEMO " : "")+config.menu.compactMap { labels[$0] }.joined(separator:"  │  ")
        guard let item else { return }
        let icon = config.showIcon || label.isEmpty
        if (item.button?.image != nil) != icon {
            item.button?.image = icon ? NSImage(systemSymbolName:"waveform.path.ecg",accessibilityDescription:"NexusBar") : nil
        }
        if item.button?.title != label {
            item.button?.title = label
            item.button?.setAccessibilityLabel("NexusBar "+label)
        }
    }
    @objc func click() {
        guard let button = item.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            for (name,action,key) in [("Open dashboard",#selector(openDashboard),"d"),("Refresh now",#selector(restart),"r"),("Settings…",#selector(settings),","),("Quit NexusBar",#selector(quit),"q")] {
                menu.addItem(withTitle:name,action:action,keyEquivalent:key).target = self
            }
            item.menu = menu
            button.performClick(nil)
            item.menu = nil
        } else if pop.isShown { pop.performClose(nil) }
        else {
            pop.contentViewController = NSHostingController(rootView:Panel(model:model,wide:false))
            pop.contentSize = NSSize(width:480,height:610)
            pop.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        }
    }
    func popoverDidClose(_ notification:Notification) { pop.contentViewController = nil }
    func windowWillClose(_ notification:Notification) { dashboard = nil }
    @objc func restart() { model.start() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func settings() { model.page = .settings; openDashboard() }
    @objc func openDashboard() {
        pop.performClose(nil)
        if dashboard == nil {
            let w = NSWindow(contentRect:NSRect(x:0,y:0,width:1040,height:720),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
            w.delegate = self
            w.title = "NexusBar"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width:820,height:570)
            w.contentViewController = NSHostingController(rootView:Panel(model:model,wide:true))
            w.center()
            w.setFrameAutosaveName("Dashboard")
            dashboard = w
        }
        NSApp.activate(ignoringOtherApps:true)
        dashboard?.makeKeyAndOrderFront(nil)
    }
}
