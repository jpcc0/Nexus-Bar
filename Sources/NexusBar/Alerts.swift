import Foundation
import UserNotifications

struct Rules {
    static let keys = ["cpu","ram","disk","temp","health","latency","disconnect","pods","restart","inference"]
    private var active = [String:Incident]()
    private var streak = [String:Int]()
    private var last = [String:Date]()
    private var restarts = Metrics()
    mutating func restore(_ entries:[Incident]) {
        for e in entries.reversed() {
            let id = e.source+"|"+e.rule
            last[id] = e.start
            if e.end==nil { active[id] = e }
        }
    }
    mutating func evaluate(_ s:Sample, _ config:Config) -> [(Incident,Bool)] {
        var result = [(Incident,Bool)]()
        func check(_ key:String,_ bad:Bool,_ why:String,immediate:Bool=false) {
            let id = s.id+"|"+key
            guard !config.muted.contains(key) else { return }
            if !bad {
                streak[id] = 0
                if var event = active.removeValue(forKey:id) {
                    event.end = s.time
                    result.append((event,config.recover))
                }
            } else if active[id]==nil {
                streak[id,default:0]+=1
                if immediate || (streak[id] ?? 0)>=config.sustain {
                    let severity = ["disconnect","inference","pods","temp"].contains(key) ? "Critical" : "Warning"
                    let e = Incident(id:UUID().uuidString,source:s.id,rule:key,start:s.time,severity:severity,evidence:why)
                    active[id] = e
                    let send = s.time.timeIntervalSince(last[id] ?? .distantPast)>=Double(config.cooldown)
                    if send { last[id] = s.time }
                    result.append((e,send))
                }
            }
        }
        if config.nodes.contains(where:{ $0.id==s.id }) { check("disconnect",!s.ok,"SSH probe failed") }
        if config.endpoints.contains(where:{ $0.id==s.id && $0.kind != .health }) { check("inference",!s.ok,"Inference API unavailable") }
        guard s.ok else {
            for k in config.thresholds.keys { streak[s.id+"|"+k] = 0 }
            return result
        }
        for (k,limit) in config.thresholds {
            let reading = k=="latency" ? (s.m["rtt"] ?? s.m["latency"]) : s.m[k]
            guard let v = reading else { streak[s.id+"|"+k] = 0; continue }
            let below = k=="health"
            check(k,below ? v<limit : v>limit,title(k)+" "+fmt(k,v)+(below ? " < " : " > ")+fmt(k,limit))
        }
        if s.id=="Kubernetes" {
            let failed = (s.m["failed"] ?? 0)+(s.m["crash"] ?? 0)
            check("pods",failed>0,number(failed,0)+" failed or crash-looping pods")
            let next = s.m.filter { $0.key.hasPrefix("restart/") }
            let more = next.reduce(0.0) { $0+max(0,$1.value-(restarts[$1.key] ?? $1.value)) }
            restarts = next
            check("restart",more>0,number(more,0)+" new container restarts",immediate:true)
        }
        return result
    }
}
@MainActor func notify(_ event:Incident, name:String) {
    guard Bundle.main.bundleIdentifier != nil else { return }
    let content = UNMutableNotificationContent()
    content.title = (event.end == nil ? event.severity : "Recovered")+" · "+name
    content.body = event.end == nil ? event.evidence : title(event.rule)+" returned to normal"
    content.sound = .default
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:event.id,content:content,trigger:nil)) { error in
        if error != nil { NSLog("NexusBar notification unavailable") }
    }
}
