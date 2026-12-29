import SwiftUI

extension Panel {
    func link(_ name:String,_ value:String,_ page:Page,_ color:Color) -> some View {
        Button { model.page=page } label:{
            HStack(spacing:7) {
                Image(systemName:page.icon).foregroundColor(color).frame(width:16)
                Text(name).fontWeight(.medium)
                Spacer()
                Text(value).lineLimit(1).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var services: some View {
        let kube = model.samples["Kubernetes"]
        let endpoints = model.config.endpoints.filter { $0.kind != .health }
        let live = endpoints.filter { model.samples[$0.id]?.ok==true }.count
        let active = model.incidents.filter { $0.end==nil }.count
        let workloads = kube?.ok == true ? fmt("running",kube?.m["running"])+" running  ·  "+fmt("failed",kube?.m["failed"])+" failed" : (kube == nil ? "Not connected" : "Unavailable")
        return VStack(spacing:12) {
            link("Kubernetes",workloads,.kube,aqua)
            link("Inference",endpoints.isEmpty ? "Not configured" : "\(live)/\(endpoints.count) APIs up",.ai,violet)
            link("Network","↓ "+fmt("down",model.mac?.m["down"])+"   ↑ "+fmt("up",model.mac?.m["up"]),.network,mint)
            link("Incidents",active==0 ? "None active" : "\(active) active",.alerts,active==0 ? .secondary : .orange)
        }
    }
    @ViewBuilder var overview: some View {
        Button { model.page = .mac } label:{
            VStack(alignment:.leading,spacing:10) {
                HStack { heading("MacBook"); Spacer(); Text(fmt("thermal",model.mac?.m["thermal"])+"   ·   "+fmt("battery",model.mac?.m["battery"])+" battery").font(.caption).foregroundStyle(.secondary) }
                summaryLine
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
        Divider()
        HStack {
            heading("Cluster")
            Spacer()
            if !model.config.cluster.isEmpty {
                Text(model.count+" reachable").font(.caption.weight(.medium)).foregroundColor(model.nodes.filter(\.ok).count==model.config.cluster.count ? mint : .orange)
            }
        }
        if model.config.cluster.isEmpty { Text("Add an SSH host in Settings").foregroundStyle(.secondary) }
        VStack(spacing:wide ? 15 : 8) {
            ForEach(model.config.cluster) { n in
                Button { model.page = .cluster } label:{ nodeLine(n).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        }
        Divider()
        services
        if wide {
            Divider()
            heading("Local history")
            HistoryView(model:model,source:"MacBook",keys:["cpu","ram","down","up","gpu","disk"],wide:wide)
        }
    }
}
