import SwiftUI
import Hardware
@MainActor func renderPanels() async {
    let model = Model()
    model.demo = true
    model.config = Demo.configuration()
    model.history = try? History(path:":memory:")
    await model.seedDemo()
    for page in Page.allCases {
        model.page = page
        for wide in [false,true] {
            let w:Double = wide ? 1040 : 480, h:Double = wide ? 720 : 610
            let view = Panel(model:model,wide:wide).environment(\.colorScheme,wide ? .light : .dark).frame(width:w,height:h)
            do {
                let host = NSHostingView(rootView:view)
                let rect = NSRect(x:0,y:0,width:w,height:h)
                host.frame = rect
                let window = NSWindow(contentRect:rect,styleMask:.borderless,backing:.buffered,defer:false)
                window.contentView = host
                window.isReleasedWhenClosed = false
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for:.milliseconds(220))
                host.layoutSubtreeIfNeeded()
                if let bitmap = host.bitmapImageRepForCachingDisplay(in:rect) {
                    host.cacheDisplay(in:rect,to:bitmap)
                    let data = bitmap.representation(using:.png,properties:[:])
                    try? data?.write(to:URL(fileURLWithPath:".build/Host-\(page.rawValue)-\(wide).png"))
                }
                window.close()
            }
        }
    }
    guard let event=model.incidents.first else { return }
    let replay = VStack(alignment:.leading,spacing:12) {
        Text("DEMO · SIMULATED     /     Incident replay").foregroundColor(.orange).bold()
        Replay(model:model,incident:event)
    }.padding(22).frame(width:940,height:1200,alignment:.top).background(Color(nsColor:.windowBackgroundColor)).environment(\.colorScheme,.dark)
    let rect=NSRect(x:0,y:0,width:940,height:1200)
    let window=NSWindow(contentRect:rect,styleMask:.borderless,backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    let host=NSHostingView(rootView:replay)
    host.frame=rect
    window.contentView=host
    host.layoutSubtreeIfNeeded()
    try? await Task.sleep(for:.milliseconds(600))
    host.layoutSubtreeIfNeeded()
    if let bitmap=host.bitmapImageRepForCachingDisplay(in:rect) {
        host.cacheDisplay(in:rect,to:bitmap)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:".build/Replay.png"))
    }
    window.close()
}

@MainActor func benchmark(_ model:Model) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("NexusBar-"+UUID().uuidString)
    model.store=Store(root)
    model.start()
    Task {
        try? await Task.sleep(for:.seconds(5))
        let start=ProcessInfo.processInfo.systemUptime, cpu=nb_cost(0), child=nb_cost(1)
        try? await Task.sleep(for:.seconds(45))
        let elapsed = ProcessInfo.processInfo.systemUptime-start
        print("Measured seconds",elapsed,"CPU percent",(nb_cost(0)-cpu)*100/elapsed,"child CPU percent",(nb_cost(1)-child)*100/elapsed,"peak RSS MiB",nb_peak())
        print("Local samples",model.trail["MacBook"]?.count ?? 0,"nodes",model.count,"sources",model.samples.count)
        model.tasks.forEach { $0.cancel() }
        model.history=nil
        try? FileManager.default.removeItem(at:root)
        exit(model.mac?.m["cpu"] == nil ? 1 : 0)
    }
}

// Drive the real popover from an isolated model. No screen capture, saved
// configuration or live providers participate in documentation renders.
@MainActor func renderTour() async throws {
    let model = Model()
    model.demo = true
    model.config = Demo.configuration()
    model.history = try History(path:":memory:")
    await model.seedDemo()
    let bounds = NSRect(x:0,y:0,width:480,height:610)
    let panel = Panel(model:model,wide:false)
        .environment(\.colorScheme,.dark)
        .frame(width:bounds.width,height:bounds.height)
    let host = NSHostingView(rootView:panel)
    let window = NSWindow(contentRect:bounds,styleMask:.borderless,backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    host.frame = bounds
    defer { window.close() }

    let start = Date()
    var index = 0
    for (page,frames) in [(Page.overview,12),(.cluster,10),(.network,10),(.ai,10),(.overview,6)] {
        model.page = page
        for step in 0..<frames {
            // Compress multiple sampling intervals into each frame.
            let t = Double(index*9)
            for var sample in Demo.samples(model.config,start,t) {
                sample.time = Date()
                await model.accept(sample)
            }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(step==0 ? 350 : 85))
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:bounds) else {
                throw Failure("Could not render demo frame")
            }
            host.cacheDisplay(in:bounds,to:bitmap)
            guard let data = bitmap.representation(using:.png,properties:[:]) else {
                throw Failure("Could not encode demo frame")
            }
            let path = String(format:".build/tour/frame-%03d.png",index)
            try data.write(to:URL(fileURLWithPath:path))
            index += 1
        }
    }
}
