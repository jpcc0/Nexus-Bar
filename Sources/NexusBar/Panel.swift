import SwiftUI
import Charts
let aqua = Color(red:0.11,green:0.71,blue:0.83)
let mint = Color(red:0.10,green:0.74,blue:0.52)
let violet = Color(red:0.61,green:0.48,blue:0.94)
func metricColor(_ key: String) -> Color {
    switch key {
    case "cpu","temp","up","write","loss","failed": return .orange
    case "ram","memory","gpu","tokens","P": return violet
    case "disk","availability","online","battery","health": return mint
    default: return aqua
    }
}
struct Spark: View {
    var values: [Double]
    var color: Color
    var body: some View {
        Canvas { ctx,size in
            guard values.count>1 else { return }
            let scale = max(values.max() ?? 0,1)*1.08
            var p = Path()
            for (i,v) in values.enumerated() {
                let point = CGPoint(x:Double(i)*size.width/Double(values.count-1),y:size.height*(1-v/scale))
                if i==0 { p.move(to:point) } else { p.addLine(to:point) }
            }
            ctx.stroke(p,with:.color(color),lineWidth:1.4)
            p.addLine(to:CGPoint(x:size.width,y:size.height))
            p.addLine(to:CGPoint(x:0,y:size.height))
            ctx.fill(p,with:.color(color.opacity(0.09)))
        }.accessibilityHidden(true)
    }
}
@MainActor struct Panel: View {
    @ObservedObject var model: Model
    let wide: Bool
    var body: some View {
        HStack(spacing:0) {
            if wide {
                VStack(alignment:.leading,spacing:4) {
                    brand.padding(.bottom,18)
                    navigation
                    Spacer()
                    Text("NEXUSBAR   /   0.1").font(.caption2.monospaced()).foregroundStyle(.secondary)
                }.padding(16).frame(width:185).background(.thinMaterial)
                Divider()
            }
            VStack(spacing:0) {
                HStack {
                    if !wide { brand } else { Text(model.page.rawValue).font(.title2.weight(.semibold)) }
                    Spacer()
                    if model.demo { Text("DEMO · SIMULATED").foregroundColor(.orange).bold() }
                    else if let mac = model.mac { Text(mac.time,style:.time).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                    if !wide {
                        Button { model.expand?() } label:{ Image(systemName:"arrow.up.left.and.arrow.down.right") }.buttonStyle(.plain).help("Open dashboard")
                    }
                }.padding(.horizontal,wide ? 24 : 16).frame(height:wide ? 58 : 46)
                if !wide { HStack(spacing:3) { navigation }.padding(.horizontal,12).padding(.bottom,10) }
                Divider()
                ScrollView {
                    VStack(alignment:.leading,spacing:model.page == .overview && !wide ? 12 : 16) {
                        if !model.message.isEmpty { Text(model.message).foregroundColor(.orange).textSelection(.enabled) }
                        content
                    }.padding(wide ? 24 : 16).frame(maxWidth:.infinity,alignment:.leading)
                }.id(model.page)
                if !wide {
                    Divider()
                    HStack {
                        Button { model.start() } label:{ Image(systemName:"arrow.clockwise") }.help("Refresh all sources").accessibilityLabel("Refresh all sources")
                        Text(model.demo ? "Isolated demonstration" : "—   Unavailable or sampling").foregroundStyle(.secondary)
                        Spacer()
                        Button("Dashboard") { model.expand?() }
                        Divider().frame(height:12)
                        Button { NSApp.terminate(nil) } label:{ Image(systemName:"power") }.help("Quit NexusBar").accessibilityLabel("Quit NexusBar")
                    }.font(.caption).buttonStyle(.plain).padding(.horizontal,16).frame(height:34).background(.thinMaterial)
                }
            }
        }.font(.system(size:13)).frame(minWidth:wide ? 790 : 480,maxWidth:wide ? .infinity : 480,minHeight:wide ? 500 : 610,maxHeight:wide ? .infinity : 610)
        .background(Color(nsColor:.windowBackgroundColor))
        .accentColor(.orange).environmentObject(model)
        .preferredColorScheme(model.config.appearance == "Dark" ? .dark : model.config.appearance == "Light" ? .light : nil)
    }
    var brand: some View {
        HStack(spacing:8) { Image(systemName:"waveform.path.ecg").foregroundColor(.orange).font(.title3.bold()); Text("NexusBar").font(.system(size:16,weight:.semibold)) }
    }
    var navigation: some View {
        ForEach(Page.allCases) { p in
            Button { model.page = p } label:{
                HStack(spacing:10) {
                    Image(systemName:p.icon).font(.system(size:14,weight:.medium)).frame(width:19)
                    if wide { Text(p.rawValue); Spacer() }
                }.frame(maxWidth:.infinity).padding(.horizontal,wide ? 10 : 0).frame(height:32)
                .background(RoundedRectangle(cornerRadius:7).fill(model.page==p ? Color.orange.opacity(0.14) : .clear))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundColor(model.page==p ? .orange : .secondary).help(p.rawValue).accessibilityLabel(p.rawValue)
        }
    }
    func heading(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size:10,weight:.semibold)).tracking(1.2).foregroundStyle(.secondary)
    }
    func metrics(_ s: Sample?, _ keys: [String], columns: Int = 3) -> some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:columns),alignment:.leading,spacing:12) {
            ForEach(keys,id:\.self) { key in
                VStack(alignment:.leading,spacing:4) {
                    Text(title(key)).font(.caption).foregroundStyle(.secondary)
                    Text(fmt(key,s?.m[key])).monospacedDigit().fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.7)
                }.accessibilityElement(children:.combine)
            }
        }
    }
    @ViewBuilder var content: some View {
        if model.page == .overview { overview }
        else if model.page == .settings { Preferences(model:model) }
        else if model.page == .ai { ai } else
        if model.page == .alerts { alerts }
        else if model.page == .kube { kube; if model.samples["Kubernetes"]?.ok==true { HistoryView(model:model,source:"Kubernetes",keys:["running","pending","failed","crash","restarts"],wide:wide) } }
        else if model.page == .network { network; HistoryView(model:model,source:"MacBook",keys:["down","up","traffic"],wide:wide) }
        else if model.page == .cluster {
            cluster
        } else { local }
    }
    @ViewBuilder var local: some View {
        heading("MacBook")
        summaryLine
        Divider()
        metrics(model.mac,["P","E","gpu","pressure","swap","memory","battery","health","cycles","remaining","uptime","thermal","read","write","up","storage","diskTotal","ramTotal"],columns:wide ? 5 : 3)
        HistoryView(model:model,source:"MacBook",keys:["cpu","ram","gpu","disk","battery","down","up","read","write","P","E","swap"],wide:wide)
        cores(model.mac); if let s = model.mac { details(s.facts) }
    }
    var summaryLine: some View {
        HStack(spacing:18) {
            ForEach(["cpu","ram","disk","down"] as [String],id:\.self) { (key: String) in
                VStack(alignment:.leading,spacing:5) {
                    Text(title(key)).font(.caption).foregroundStyle(.secondary)
                    Text(fmt(key,model.mac?.m[key])).font(.system(size:wide ? 22 : 17,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    Spark(values:model.trail["MacBook"]?.compactMap { $0.m[key] } ?? [],color:metricColor(key)).frame(height:30)
                }
            }
        }
    }
    func details(_ facts: [Fact]) -> some View {
        ForEach(facts) { f in FactView(f:f) }
    }
}
struct FactView: View {
    let f: Fact
    var body: some View {
        Group {
            if f.children.isEmpty { row }
            else {
                DisclosureGroup { VStack(spacing:9) { ForEach(f.children) { child in FactView(f:child) } }.padding(.leading,12).padding(.vertical,8) } label:{ row }
            }
        }
    }
    var row: some View {
        HStack { Text(f.name).lineLimit(2).help(f.name); if let fields = f.log { LogButton(fields:fields) }; Spacer(); Text(f.value).foregroundStyle(.secondary).monospacedDigit().multilineTextAlignment(.trailing) }.font(.callout)
    }
}

extension Panel {
    @ViewBuilder var cluster: some View {
        let total = aggregate(model.nodes,total:model.config.cluster.count)
        HStack { heading("Cluster  /  "+model.count+" reachable"); Spacer(); Text("Online totals").font(.caption).foregroundStyle(.secondary) }
        metrics(total,["cores","cpu","freeCPU","memory","ramTotal","freeRAM","storage","diskTotal","freeDisk","temp","peak","availability","up","down","ram"],columns:wide ? 5 : 3)
        if let busy = model.nodes.filter({ $0.m["cpu"] != nil }).max(by:{ ($0.m["cpu"] ?? 0)<($1.m["cpu"] ?? 0) }),
           let node = model.config.nodes.first(where:{ $0.id==busy.id }) {
            Text("Highest CPU    "+node.name+"    "+fmt("cpu",busy.m["cpu"])).font(.callout)
        }
        Divider()
        ForEach(model.config.nodes) { node in
            let s = model.samples[node.id]
            DisclosureGroup {
                if let issue = s?.issue { Text(issue).foregroundColor(.orange) }
                metrics(s,["cpu","ram","temp","disk","cores","memory","ramTotal","storage","diskTotal","read","write","down","up","uptime","latency","load1","load5","load15","containers","throttled"])
                cores(s)
                HistoryView(model:model,source:node.id,keys:["cpu","ram","temp","disk","down","up","read","write","latency","online"],wide:wide)
            } label:{ nodeLine(node) }
        }
        if wide { Divider(); Comparison(model:model) }
    }
    func nodeLine(_ node: Node) -> some View {
        let s = model.samples[node.id]
        return HStack {
            Circle().fill(s == nil ? Color.secondary : s?.ok == true ? mint : .orange).frame(width:7,height:7)
            VStack(alignment:.leading,spacing:2) {
                Text(node.name).fontWeight(.medium)
                Text(node.role).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if s?.ok == true {
                Spark(values:model.trail[node.id]?.compactMap { $0.m["cpu"] } ?? [],color:mint).frame(width:58,height:22)
                Text(fmt("cpu",s?.m["cpu"])).frame(width:54,alignment:.trailing)
                Text(fmt("temp",s?.m["temp"])).frame(width:68,alignment:.trailing)
            } else { Text(s == nil ? "Connecting" : "Unreachable").foregroundStyle(.secondary) }
        }.monospacedDigit()
    }
    func cores(_ s: Sample?) -> some View {
        let count = Int(min(256,max(0,s?.m["cores"] ?? 0)))
        return HStack(alignment:.bottom,spacing:5) {
            ForEach(0..<count,id:\.self) { i in
                let value = s?.m["core\(i)"]
                let label = "Core \(i)   "+fmt("cpu",value)
                VStack(spacing:4) {
                    GeometryReader { geo in
                        ZStack(alignment:.bottom) {
                            RoundedRectangle(cornerRadius:3).fill(Color.secondary.opacity(0.1))
                            RoundedRectangle(cornerRadius:3).fill(aqua).frame(height:geo.size.height*(value ?? 0)/100)
                        }
                    }.frame(height:34)
                    Text("\(i)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }.help(label).accessibilityLabel(label)
            }
        }.padding(.vertical,6)
    }
}
