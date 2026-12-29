import SwiftUI

extension Panel {
    @ViewBuilder var kube: some View {
        if let s = model.samples["Kubernetes"] {
            if let issue = s.issue { Text(issue).foregroundColor(.orange) }
            else {
                let healthy = s.m["nodes"] == s.m["ready"] && s.m["nodes"] != 0 && ["failed","crash","unhealthy","pending"].allSatisfy { s.m[$0]==0 }
                Label(healthy ? "Workloads healthy" : "Review cluster conditions",systemImage:healthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundColor(healthy ? mint : .orange)
                metrics(s,["ready","nodes","running","pending","failed","crash","restarts","unhealthy"])
                Divider()
                heading("Namespaces  /  measured vs requested")
                details(s.facts)
            }
        } else { Text(model.config.k3s || !model.config.context.isEmpty ? "Fetching inventory…" : "Choose a kubectl context or enable K3s over SSH in Settings.").foregroundStyle(.secondary) }
    }
    @ViewBuilder var network: some View {
        Topology(model:model,wide:wide)
        metrics(model.mac,["down","up"])
        if let f = model.mac?.facts.first { details([f]) }
        Divider()
        heading("Reachability  /  DNS • ping • loss")
        ForEach(model.config.nodes.filter { !$0.probe.isEmpty }) { n in
            let s = model.samples["net/"+n.id]
            HStack {
                Text(n.name)
                Spacer()
                Text(["dns","rtt","loss"].map { fmt($0,s?.m[$0]) }.joined(separator:"    ")).monospacedDigit()
            }.help(s?.issue ?? n.probe)
            HStack(spacing:2) {
                ForEach(Array((model.trail["net/"+n.id] ?? []).suffix(45)),id:\.time) { v in
                    Capsule().fill(v.ok ? mint : v.m["loss"]==100 ? .orange : .secondary).frame(height:5)
                        .help(v.time.formatted()+"   "+(v.issue ?? "Reachable"))
                }
            }
        }
        if model.config.tailscale == true { heading("Tailscale") }
        if let tail = model.samples["Tailscale"] {
            if let issue = tail.issue { Text(issue).foregroundStyle(.secondary) }
            details(tail.facts)
        }
        ForEach(model.config.endpoints.filter { $0.kind == .health }) { e in
            let s = model.samples[e.id]
            HStack { Text(e.name); Spacer(); Text(s?.issue ?? fmt("response",s?.m["response"])) }
        }
    }
}
@MainActor struct LogButton: View {
    @EnvironmentObject var model: Model
    var fields: [String]
    @State private var showing = false
    @State private var value = ""
    var body: some View {
        Button("Logs") { showing = true }.disabled(model.demo).sheet(isPresented:$showing,onDismiss:{ value = "" }) {
            VStack(alignment:.leading) {
                HStack { Text(fields.joined(separator:" / ")).bold(); Spacer(); Button("Done") { showing = false } }
                ScrollView { Text(value).font(.system(.caption,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
            }.padding().frame(width:680,height:460).task {
                guard !model.demo else { return }
                value = "Loading…"
                do { value = try await Kubernetes(config:model.config).logs(fields) }
                catch { value = error.localizedDescription }
            }
        }
    }
}
struct Vertex: Identifiable {
    let id: String, label: String, icon: String
    let point: CGPoint
    let sample: Sample?
    var parent: String = "MacBook"
    var color: Color { sample == nil ? .secondary : sample?.ok == true ? mint : .orange }
}
@MainActor struct Topology: View {
    @ObservedObject var model: Model
    var wide: Bool
    @State private var selected = "MacBook"
    @State private var animating = false
    var podGroups: [String:[Fact]] {
        let pods = model.samples["Kubernetes"]?.facts.flatMap(\.children).filter { $0.name.hasPrefix("Pod · ") } ?? []
        return Dictionary(grouping:pods) { pod in
            let host = pod.children.first?.name
            return model.config.nodes.first { $0.name==host || $0.host==host }?.id ?? "Kubernetes"
        }
    }
    @Environment(\.accessibilityReduceMotion) private var reduce
    func vertices(_ width:Double) -> [Vertex] {
        let hosts = model.config.nodes
        let kube = model.samples["Kubernetes"]
        let groups = podGroups
        var result = [Vertex(id:"MacBook",label:"MacBook",icon:"laptopcomputer",point:CGPoint(x:width/2,y:33),sample:model.mac)]
        for (i,node) in hosts.enumerated() {
            let x = width*(Double(i)+0.5)/Double(hosts.count)
            result.append(Vertex(id:node.id,label:node.name,icon:node.proxmox ? "square.stack.3d.up" : "server.rack",point:CGPoint(x:x,y:125),sample:model.samples[node.id]))
        }
        let services = model.config.endpoints
        let columns = services.count + (kube == nil ? 0 : max(1,groups.count))
        for (i,e) in services.enumerated() {
            let x = width*(Double(i)+0.5)/Double(columns)
            result.append(Vertex(id:e.id,label:e.name,icon:e.kind == .health ? "network" : "cpu",point:CGPoint(x:x,y:230),sample:model.samples[e.id]))
        }
        if let kube {
            let ordered = hosts.map(\.id).filter { groups[$0] != nil } + (groups["Kubernetes"] != nil || groups.isEmpty ? ["Kubernetes"] : [])
            for (i,id) in ordered.enumerated() {
                let count = groups[id]?.count ?? 0
                let label = !kube.ok ? "Kubernetes" : count==1 ? "1 pod" : "\(count) pods"
                let x = width*(Double(services.count+i)+0.5)/Double(columns)
                result.append(Vertex(id:"pods/"+id,label:label,icon:"shippingbox",point:CGPoint(x:x,y:230),sample:kube,parent:id=="Kubernetes" ? "MacBook" : id))
            }
        }
        return result
    }
    var body: some View {
        let width = max(wide ? 744.0 : 440.0,Double(max(model.config.nodes.count,model.config.endpoints.count+max(1,podGroups.count)))*98)
        let points = vertices(width)
        let current = points.first { $0.id==selected }
        let latest = points.dropFirst().compactMap { $0.sample?.ok == true ? $0.sample?.time : nil }.max()
        VStack(alignment:.leading) {
            HStack { headingText; Spacer(); Text("Select a target").font(.caption).foregroundStyle(.secondary) }
            ScrollView(.horizontal,showsIndicators:false) {
                ZStack(alignment:.topLeading) {
                    TimelineView(.animation(minimumInterval:1/12,paused:reduce || !animating || model.config.saver)) { tick in
                        Canvas { ctx,_ in
                            for node in points.dropFirst() {
                                guard let parent = points.first(where:{ $0.id==node.parent }) else { continue }
                                let a = parent.point, b = node.point, mid = (a.y+b.y)/2
                                var path = Path()
                                path.move(to:a)
                                path.addCurve(to:b,control1:CGPoint(x:a.x,y:mid),control2:CGPoint(x:b.x,y:mid))
                                ctx.stroke(path,with:.color(node.color.opacity(0.45)),lineWidth:1)
                                if let s = node.sample, s.ok, !reduce, !model.config.saver {
                                    let t = tick.date.timeIntervalSince(s.time)/2
                                    if t>0 && t<1 { ctx.stroke(path.trimmedPath(from:max(t-0.06,0),to:t),with:.color(aqua),lineWidth:2) }
                                }
                            }
                        }
                    }
                    .task(id:latest) {
                        guard let latest, !reduce, !model.config.saver else { animating=false; return }
                        animating = Date().timeIntervalSince(latest)<2
                        try? await Task.sleep(for:.seconds(2))
                        if !Task.isCancelled { animating=false }
                    }
                    ForEach(points) { v in
                        Button { selected = v.id } label:{
                            VStack(spacing:4) {
                                Image(systemName:v.icon).font(.system(size:17)).frame(width:37,height:33).background(.regularMaterial,in:RoundedRectangle(cornerRadius:9))
                                    .overlay(RoundedRectangle(cornerRadius:9).stroke(v.color,lineWidth:selected==v.id ? 2 : 0.7))
                                Text(v.label).lineLimit(1).font(.caption).padding(.horizontal,3).background(.regularMaterial)
                            }.frame(width:96)
                        }.buttonStyle(.plain).position(v.point).help(v.label)
                    }
                }.frame(width:width,height:points.contains { $0.point.y>180 } ? 270 : 172)
            }
            HStack {
                Text(current?.label ?? "Target").fontWeight(.medium)
                Text(current?.sample?.issue ?? (current?.sample?.ok == true ? "Reachable" : "Waiting")).foregroundStyle(.secondary)
                Spacer()
                Button("Inspect") {
                    if selected=="MacBook" { model.page = .mac }
                    else if selected.hasPrefix("pods/") { model.page = .kube }
                    else if model.config.nodes.contains(where:{ $0.id==selected }) { model.page = .cluster }
                    else { model.page = .ai }
                }.buttonStyle(.link)
            }
            if selected.hasPrefix("pods/"), let pods=podGroups[String(selected.dropFirst(5))] {
                ForEach(Array(pods.prefix(8))) { pod in
                    HStack { Text(pod.name); Spacer(); Text(pod.value).foregroundStyle(.secondary) }.font(.caption)
                }
            }
        }
    }
    var headingText: some View { Text("MONITORING PATHS").font(.caption.bold()).tracking(1).foregroundStyle(.secondary) }
}
extension Panel {
    @ViewBuilder var ai: some View {
        let endpoints = model.config.endpoints.filter { $0.kind != .health }
        if endpoints.isEmpty {
            Label("No inference services configured",systemImage:"cpu").font(.headline)
            Text("Add a model server in Settings or discover URLs from your launch environment. Only configured services are queried.").foregroundStyle(.secondary)
            Button("Configure endpoints") { model.page = .settings }
        }
        ForEach(endpoints) { e in
            let s = model.samples[e.id]
            HStack { heading(e.name+" / "+e.kind.rawValue); Spacer(); Text(s?.ok == true ? "Healthy" : s?.issue ?? "Connecting").foregroundColor(s?.ok==true ? mint : .orange) }
            metrics(s,aiKeys,columns:wide ? 5 : 3)
            if let facts=s?.facts, !facts.isEmpty { DisclosureGroup("Models and workers") { details(facts) } }
            HistoryView(model:model,source:e.id,keys:aiKeys+["online"],wide:wide)
            Divider()
        }
    }
}
