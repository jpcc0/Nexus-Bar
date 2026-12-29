import Foundation

typealias Object = [String:Any]
extension Dictionary where Key==String, Value==Any {
    func object(_ k:String) -> Object { self[k] as? Object ?? [:] }
    func list(_ k:String) -> [Object] { self[k] as? [Object] ?? [] }
    func str(_ k:String) -> String { self[k] as? String ?? "" }
    func num(_ k:String) -> Double? { (self[k] as? NSNumber)?.doubleValue ?? Double(str(k)) }
    var name: String { object("metadata").str("name") }
    var ns: String { object("metadata").str("namespace") }
    var path: String { ns+"/"+name }
    var state: Object { object("status") }
    var spec: Object { object("spec") }
}
func decode(_ data: Data) throws -> Object {
    guard let obj = try JSONSerialization.jsonObject(with:data) as? Object else { throw Failure("Expected JSON object") }
    return obj
}
func quantity(_ text:String) -> Double? {
    for (unit,scale) in [("Ki",1024.0),("Mi",1048576),("Gi",1073741824),("Ti",1099511627776),("n",1e-9),("u",1e-6),("m",0.001),("k",1e3),("M",1e6),("G",1e9),("T",1e12)] where text.hasSuffix(unit) {
        return Double(text.dropLast(unit.count)).map { $0*scale }
    }
    return Double(text)
}
func executable(_ name:String) -> String? {
    ["/opt/homebrew/bin/","/usr/local/bin/","/usr/bin/","/Applications/Tailscale.app/Contents/MacOS/"].map { $0+name }.first { FileManager.default.isExecutableFile(atPath:$0) }
}
struct Kubernetes: MetricProvider {
    let config: Config
    var runner: any Runner = Shell()
    func command(_ args:[String]) async throws -> Data {
        let options = ["--request-timeout=\(config.timeout)s"]+args
        if config.k3s {
            guard let node = config.cluster.first, options.allSatisfy({ valid($0,"^[A-Za-z0-9./=_,-]+$") }) else { throw Failure("Invalid K3s target") }
            let argv = try SSH.arguments(node.host,config.timeout,"k3s kubectl "+options.joined(separator:" "))
            return try await runner.run("/usr/bin/ssh",argv,config.timeout+4)
        }
        guard !config.context.isEmpty, let path = executable("kubectl") else { throw Failure("Select a kubectl context or enable K3s over SSH") }
        return try await runner.run(path,["--context",config.context]+options,config.timeout+4)
    }
    func logs(_ fields:[String]) async throws -> String {
        guard fields.count==3, fields.allSatisfy({ valid($0) }) else { throw Failure("Invalid log target") }
        let data = try await command(["logs","-n",fields[0],fields[1],"-c",fields[2],"--tail=150","--limit-bytes=65536"])
        return String(decoding:data,as:UTF8.self)
    }
    func sample() async -> Sample {
        do {
            let data = try await command(["get","nodes,pods,deployments,pvc","-A","-o","json"])
            let objects = try decode(data).list("items")
            let usage = try? await command(["get","--raw=/apis/metrics.k8s.io/v1beta1/pods"])
            let events = try? await command(["get","events","-A","-o","json"])
            var volumes = [String:Double]()
            if config.volumeStats {
                for node in objects where node.str("kind")=="Node" && valid(node.name) {
                    guard let result = try? await command(["get","--raw=/api/v1/nodes/"+node.name+"/proxy/stats/summary"]),
                          let stats = try? decode(result) else { continue }
                    for pod in stats.list("pods") {
                        for vol in pod.list("volume") {
                            let claim = vol.object("pvcRef")
                            volumes[claim.str("namespace")+"/"+claim.str("name")] = vol.num("usedBytes")
                        }
                    }
                }
            }
            let metrics = try usage.map { try decode($0).list("items") }
            let recent = try events.map { try decode($0).list("items") }
            return Self.parse(objects,usage:metrics,events:recent,volumes:volumes)
        } catch { return Sample("Kubernetes",issue:"Kubernetes · "+error.localizedDescription+" · Verify context, kubectl and read access") }
    }
    static func parse(_ objects:[Object], usage:[Object]?, events:[Object]?, volumes:[String:Double]) -> Sample {
        var m: Metrics = ["running":0,"pending":0,"failed":0,"crash":0,"restarts":0,"ready":0,"nodes":0,"unhealthy":0]
        var nodes = [Fact](), byNS = [String:[Fact]](), sums = [String:Metrics]()
        var measured = [String:Object]()
        for item in usage ?? [] { measured[item.path] = item }
        func resources(_ values:Metrics) -> String {
            let cpu = values["cpu"].map { number($0*1000,0)+"m" } ?? "—"
            let req = values["request"].map { number($0*1000,0)+"m" } ?? "—"
            return "CPU \(cpu) / \(req)   RAM \(fmt("memory",values["memory"])) / \(fmt("memory",values["reserved"]))"
        }
        for item in objects {
            let ns = item.ns, status = item.state
            switch item.str("kind") {
            case "Node":
                let ready = status.list("conditions").first { $0.str("type")=="Ready" }?.str("status")
                m["nodes",default:0]+=1
                if ready=="True" { m["ready",default:0]+=1 }
                nodes.append(Fact(item.name,ready=="True" ? "Ready" : ready=="False" ? "Not ready" : "Unknown"))
            case "Pod":
                let phase = status.str("phase")
                if ["Running","Pending","Failed"].contains(phase) { m[phase.lowercased(),default:0]+=1 }
                let statuses = status.list("containerStatuses")+status.list("initContainerStatuses")
                let restarts = statuses.compactMap { $0.num("restartCount") }.reduce(0,+)
                let crash = statuses.contains { $0.object("state").object("waiting").str("reason")=="CrashLoopBackOff" }
                if crash { m["crash",default:0]+=1 }
                m["restarts",default:0]+=restarts
                let identity = item.object("metadata").str("uid")
                m["restart/"+(identity.isEmpty ? item.path : identity)] = restarts
                var values = Metrics(), children = [Fact]()
                for container in item.spec.list("containers") {
                    let requests = container.object("resources").object("requests")
                    let name = container.str("name")
                    let actual = measured[item.path]?.list("containers").first { $0.str("name")==name }?.object("usage") ?? [:]
                    for (key,value) in [("cpu",actual.str("cpu")),("memory",actual.str("memory")),("request",requests.str("cpu")),("reserved",requests.str("memory"))] {
                        if let n = quantity(value) {
                            values[key,default:0]+=n
                            sums[ns,default:[:]][key,default:0]+=n
                        }
                    }
                    let state = statuses.first { $0.str("name")==name } ?? [:]
                    let reason = state.object("state").object("waiting").str("reason")
                    children.append(Fact(name,reason+" · \(Int(state.num("restartCount") ?? 0)) restarts",log:[ns,item.name,name]))
                }
                if let cpu = values["cpu"] { m["pod/"+item.path] = cpu*1000 }
                children.insert(Fact(item.spec.str("nodeName"),resources(values)),at:0)
                byNS[ns,default:[]].append(Fact("Pod · "+item.name,crash ? "CrashLoopBackOff" : phase,children))
            case "Deployment":
                let want = item.spec.num("replicas") ?? 1, ready = status.num("readyReplicas") ?? 0
                if ready<want { m["unhealthy",default:0]+=1 }
                let reasons = status.list("conditions").map { Fact($0.str("type"),$0.str("reason")+" · "+$0.str("status")) }
                byNS[ns,default:[]].append(Fact("Deploy · "+item.name,"\(Int(ready))/\(Int(want)) ready",[Fact("Updated",number(status.num("updatedReplicas") ?? 0,0))]+reasons))
            case "PersistentVolumeClaim":
                let capacity = status.object("capacity").str("storage")
                byNS[ns,default:[]].append(Fact("PVC · "+item.name,status.str("phase")+"  "+fmt("memory",volumes[item.path])+" / "+capacity))
            default: break
            }
        }
        var facts = [Fact("Nodes","\(nodes.count)",nodes)]
        for ns in byNS.keys.sorted() {
            let values = sums[ns] ?? [:]
            m["ns/"+ns] = values["cpu"].map { $0*1000 }
            facts.append(Fact(ns,resources(values),byNS[ns] ?? []))
        }
        func stamp(_ event:Object) -> String { event.str("lastTimestamp").isEmpty ? event.object("metadata").str("creationTimestamp") : event.str("lastTimestamp") }
        let recent = (events ?? []).sorted { stamp($0)>stamp($1) }.prefix(20).enumerated().map { i,e in
            Fact("\(i+1) · "+e.ns+" · "+e.str("reason"),stamp(e)+"  "+String(e.str("message").prefix(220)))
        }
        facts.append(Fact("Recent events",events == nil ? "Unavailable" : "\(recent.count)",recent))
        return Sample("Kubernetes",m,facts)
    }
}
