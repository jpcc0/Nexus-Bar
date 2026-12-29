import Foundation

typealias Metrics = [String: Double]
struct Fact: Identifiable, Sendable {
    var id: String { name }
    var name: String
    var value: String
    var children: [Fact]
    var log: [String]?
    init(_ name: String, _ value: String, _ children: [Fact] = [], log: [String]? = nil) {
        self.name = name
        self.value = value
        self.children = children
        self.log = log
    }
}
struct Sample: Sendable, Identifiable {
    var id: String
    var time = Date()
    var m: Metrics = [:]
    var facts: [Fact] = []
    var issue: String?
    var ok: Bool { m["online"] == 1 }
    init(_ id: String, _ m: Metrics = [:], _ facts: [Fact] = [], issue: String? = nil) {
        self.id = id
        self.m = m.filter { $0.value.isFinite }
        self.facts = facts
        self.issue = issue
        if self.m["online"] == nil { self.m["online"] = issue == nil ? 1 : 0 }
    }
}
protocol MetricProvider: Sendable {
    func sample() async -> Sample
}
enum Span: Int, CaseIterable, Identifiable, Sendable {
    case minute = 60, five = 300, fifteen = 900, hour = 3600, day = 86400, week = 604800, month = 2592000
    var id: Int { rawValue }
    var label: String { ["1m","5m","15m","1h","24h","7d","30d"][Self.allCases.firstIndex(of:self)!] }
}
struct Node: Codable, Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var name: String
    var host: String
    var role: String
    var mount = "/"
    var probe = ""
    var proxmox = false
}
enum Kind: String, Codable, CaseIterable, Sendable {
    case ollama = "Ollama", llama = "llama.cpp", openAI = "OpenAI", nexus = "Nexus", custom = "Custom", health = "Health"
}
struct Endpoint: Codable, Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var name: String
    var address: String
    var kind: Kind
    var metricsURL = ""
    var mapping = ""
}
enum StatusMetric: String, Codable, CaseIterable, Sendable {
    case cpu = "CPU", ram = "RAM", nodes = "Nodes", gpu = "GPU", down = "Download", up = "Upload", battery = "Battery"
}
struct Config: Codable, Equatable, Sendable {
    var nodes = [Node]()
    // Optional to keep previously exported configurations decodable.
    var tailscale: Bool? = nil
    var endpoints = [Endpoint]()
    var context = ""
    var k3s = false
    var volumeStats = false
    var local = 3
    var remote = 15
    var services = 30
    var timeout = 6
    var saver = false
    var retention = 30
    var appearance = "System"
    var menu: [StatusMetric] = [.cpu,.ram,.nodes]
    var refresh = [String:Int]()
    var showIcon = true
    var notify = false
    var recover = true
    var sustain = 2
    var cooldown = 900
    var thresholds: Metrics = ["cpu":90,"ram":90,"temp":75,"disk":85,"latency":150,"health":80]
    var muted = [String]()
    var cluster: [Node] { nodes.filter { !$0.proxmox } }
}
func pct(_ value: Double?, _ total: Double?) -> Double? {
    guard let value, let total, total>0 else { return nil }
    return value/total*100
}
func rate(_ value: Double?, _ prior: Double?, _ elapsed: Double) -> Double? {
    guard let value, let prior, value >= prior, elapsed > 0.01 else { return nil }
    return (value-prior)/elapsed
}
func ticks(_ now: (Double,Double), _ prev: (Double,Double)?) -> Double? {
    guard let prev, now.0>=prev.0, now.1>prev.1, now.0-prev.0<=now.1-prev.1 else { return nil }
    return pct(now.0-prev.0,now.1-prev.1)
}
func avg(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0,+)/Double(values.count) }
func number(_ n: Double, _ places: Int = 1) -> String { String(format:"%.*f",places,n) }
func bytes(_ n: Double) -> String {
    let scale = min(4,max(0,Int(floor(log2(max(1,n))/10))))
    return number(n/pow(1024,Double(scale)),scale == 0 ? 0 : 1)+" "+["B","KiB","MiB","GiB","TiB"][scale]
}
func fmt(_ key: String, _ n: Double?) -> String {
    guard let n, n.isFinite else { return "—" }
    switch key {
    case "cpu","ram","gpu","disk","battery","health","P","E","loss","worker","availability","freeCPU": return number(n,0)+"%"
    case "memory","ramTotal","storage","diskTotal","swap","modelMemory","freeRAM","freeDisk","traffic": return bytes(n)
    case "read","write","down","up": return bytes(n)+"/s"
    case "temp","peak": return number(n)+" °C"
    case "ttft","probe","latency","dns","rtt","response": return number(n)+" ms"
    case "uptime","remaining":
        let mins = Int(max(0,min(n/60,1e12)))
        return (mins >= 1440 ? "\(mins/1440)d " : "")+"\(mins/60%24)h \(mins%60)m"
    case "thermal": return [0:"Nominal",1:"Fair",2:"Serious",3:"Critical"][Int(n)] ?? "—"
    case "pressure": return [1:"Normal",2:"Warning",4:"Critical"][Int(n)] ?? "—"
    case "online": return n == 1 ? "Up" : n == 0 ? "Down" : number(n*100,0)+"%"
    case "throttled": return n == 0 ? "No" : "Yes"
    case "tokens": return number(n)+" t/s"
    default: return key != "cores" && key.hasPrefix("core") ? number(n,0)+"%" : number(n,n.rounded()==n ? 0 : 2)
    }
}
let titles = ["cpu":"CPU","ram":"Memory","memory":"RAM used","ramTotal":"Physical RAM","disk":"Disk","storage":"Disk used","diskTotal":"Capacity","down":"Download","up":"Upload","gpu":"GPU","pressure":"Pressure","temp":"Temperature","health":"Battery health","cycles":"Cycles","remaining":"Time left","P":"Performance","E":"Efficiency","latency":"SSH duration","loss":"Packet loss","rtt":"Ping","dns":"DNS","ttft":"First token","rpm":"Requests/min","worker":"Worker load","modelMemory":"Model RAM","response":"Response","queue":"Queue","peak":"Peak temp","freeRAM":"Free RAM","freeDisk":"Free disk","freeCPU":"Idle CPU","crash":"Crash loops","tokens":"Generation","load1":"Load 1m","load5":"Load 5m","load15":"Load 15m","ready":"Ready nodes","unhealthy":"Degraded deployments","traffic":"Transferred","available":"Available models","active":"Active models","online":"Reachable","disconnect":"Host unavailable","pods":"Pod failure","restart":"Container restart","inference":"Inference outage","inflight":"In progress","probe":"API round trip"]
func title(_ key: String) -> String { titles[key] ?? key.capitalized }
