import Foundation
import Hardware
import Network

struct Probe: MetricProvider {
    let node: Node
    var runner: any Runner = Shell()
    func sample() async -> Sample {
        let host = node.probe, id = "net/"+node.id
        guard valid(host) else { return Sample(id,issue:"Invalid host") }
        let dns = await Task.detached(priority:.utility) { nb_dns(host) }.value
        guard dns>=0 else { return Sample(id,issue:"DNS failed") }
        var m = ["dns":dns]
        if let data = try? await runner.run("/sbin/ping",["-n","-c","3","-W","1200",host],6) {
            let text = String(decoding:data,as:UTF8.self)
            for line in text.split(separator:"\n") {
                if line.contains("packet loss"), let percent = line.split(separator:" ").first(where: { $0.contains("%") }) {
                    m["loss"] = Double(percent.dropLast())
                }
                if line.contains("round-trip"), let tail = line.split(separator:"=").last {
                    let values = tail.split(separator:"/")
                    if values.count>=3 { m["rtt"] = Double(values[1]) }
                }
            }
        }
        if m["loss"] == nil { m["online"] = nil; return Sample(id,m,issue:"ICMP unavailable") }
        return Sample(id,m,issue:m["loss"]==100 ? "No replies" : nil)
    }
}
struct Tailnet: MetricProvider {
    var runner: any Runner = Shell()
    func sample() async -> Sample {
        guard let path = executable("tailscale") ?? executable("Tailscale") else { return Sample("Tailscale",issue:"CLI unavailable") }
        do {
            let data = try await runner.run(path,["status","--json"],6)
            let result = try decode(data)
            let peers = result.object("Peer").values.compactMap { $0 as? Object }.sorted { $0.str("HostName")<$1.str("HostName") }
            let rows = peers.map { peer -> Fact in
                let active = peer["Active"] as? Bool == true
                let online = peer["Online"] as? Bool == true
                let relay = peer.str("Relay")
                let route = !peer.str("CurAddr").isEmpty ? "Direct" : !relay.isEmpty ? "Relay · "+relay : "Route unknown"
                return Fact(peer.str("HostName"),!online ? "Offline" : active ? route : "Idle")
            }
            let state = result.str("BackendState")
            return Sample("Tailscale",[:],[Fact("Peers",state,rows)],issue:state=="Running" ? nil : state)
        } catch { return Sample("Tailscale",issue:"Tailscale status unavailable") }
    }
}
