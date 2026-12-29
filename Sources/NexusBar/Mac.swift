import Foundation
import IOKit
import Hardware

private func properties(_ name: String, key: String) -> [Any] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching(name),&iterator) == 0 else { return [] }
    defer { IOObjectRelease(iterator) }
    var found = [Any]()
    while true {
        let item = IOIteratorNext(iterator)
        if item == 0 { return found }
        defer { IOObjectRelease(item) }
        if let v = IORegistryEntryCreateCFProperty(item,key as CFString,kCFAllocatorDefault,0) {
            found.append(v.takeRetainedValue())
        }
    }
}

private func classes() -> [Int:String] {
    var result = [Int:String]()
    let cpus = IORegistryEntryFromPath(kIOMainPortDefault,"IODeviceTree:/cpus")
    guard cpus != 0 else { return result }
    defer { IOObjectRelease(cpus) }
    var it: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(cpus,"IODeviceTree",&it) == 0 else { return result }
    defer { IOObjectRelease(it) }
    while true {
        let cpu = IOIteratorNext(it)
        if cpu == 0 { break }
        defer { IOObjectRelease(cpu) }
        func prop(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(cpu,key as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() }
        if let id = prop("logical-cpu-id") as? Int, let data = prop("cluster-type") as? Data, let v = data.first {
            result[id] = String(UnicodeScalar(v))
        }
    }
    return result
}
private func cString<T>(_ field: inout T) -> String {
    withUnsafeBytes(of:&field) { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
}
actor MacProvider: MetricProvider {
    private var previous = [CoreTicks]()
    private let types = classes()
    private var last = Metrics()
    private var clock = 0.0
    private var processTimes = [Int32:Double]()
    private var processClock = 0.0
    private var processes = [Fact]()
    private var slowClock = 0.0
    private var slow = Metrics()
    func sample() async -> Sample {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now-clock
        var m = Metrics(), current = Metrics(), facts = [Fact]()
        var cpu = [CoreTicks](repeating:CoreTicks(),count:256)
        let n = Int(nb_cpu(&cpu,256))
        cpu = Array(cpu.prefix(n))
        m["cores"] = n>0 ? Double(n) : nil
        if n == previous.count {
            var groups = [String:[Double]]()
            for (i,pair) in zip(cpu,previous).enumerated() {
                if let v = ticks((Double(pair.0.used),Double(pair.0.total)),(Double(pair.1.used),Double(pair.1.total))) {
                    m["core\(i)"] = v
                    groups[types[i] ?? "?",default:[]].append(v)
                }
            }
            m["P"] = avg(groups["P"] ?? [])
            m["E"] = avg(groups["E"] ?? [])
            m["cpu"] = avg(groups.values.flatMap { $0 })
        }
        previous = cpu
        m["gpu"] = (properties("IOAccelerator",key:"PerformanceStatistics").first as? [String:Any])?["Device Utilization %"] as? Double
        var memory = 0.0, swap = 0.0
        m["ramTotal"] = Double(ProcessInfo.processInfo.physicalMemory)
        if nb_memory(&memory,&swap)>0 {
            m["memory"] = memory
            m["ram"] = pct(memory,m["ramTotal"])
            if swap>=0 { m["swap"] = swap }
        }
        let pressure = nb_pressure()
        if pressure>0 { m["pressure"] = Double(pressure) }
        let uptime = nb_uptime()
        if uptime>=0 { m["uptime"] = uptime }
        m["thermal"] = Double(ProcessInfo.processInfo.thermalState.rawValue)
        for entry in properties("IOBlockStorageDriver",key:"Statistics") {
            if let stat = entry as? [String:Any] {
                for (field,key) in [("Bytes (Read)","read"),("Bytes (Write)","write")] {
                    if let v = stat[field] as? Double { current[key,default:0] += v }
                }
            }
        }
        for k in ["read","write"] { m[k] = rate(current[k],last[k],elapsed) }
        var links = [LinkStat](repeating:LinkStat(),count:128)
        let count = Int(nb_links(&links,128))
        var network = [Fact]()
        for var link in links.prefix(count) {
            let name = cString(&link.name)
            var info = [String]()
            for (key,v) in [("down",link.rx),("up",link.tx)] {
                let id = name+key
                if link.up == 1 {
                    current[id] = Double(v)
                    let speed = rate(current[id],last[id],elapsed)
                    if name.hasPrefix("en"), let speed { m[key,default:0] += speed }
                    info.append((key=="down" ? "↓ " : "↑ ")+fmt(key,speed))
                }
            }
            network.append(Fact(name,link.up == 1 ? info.joined(separator:"   ") : "Inactive"))
        }
        network.sort { ($0.value == "Inactive" ? 1 : 0,$0.name) < ($1.value == "Inactive" ? 1 : 0,$1.name) }
        facts.append(Fact("Interfaces","\(network.filter { $0.value != "Inactive" }.count) up",network))
        if let down=m["down"],let up=m["up"] { m["traffic"]=(down+up)*elapsed }
        clock = now
        last = current
        if now-slowClock>=30 || slowClock==0 {
            slow = [:]
            if let space = try? FileManager.default.attributesOfFileSystem(forPath:NSHomeDirectory()),
               let total = space[.systemSize] as? Double, let free = space[.systemFreeSize] as? Double {
                slow["diskTotal"] = total
                slow["storage"] = total-free
                slow["disk"] = pct(total-free,total)
            }
            func battery(_ key: String) -> Double? { properties("AppleSmartBattery",key:key).first as? Double }
            slow["battery"] = pct(battery("CurrentCapacity"),battery("MaxCapacity"))
            slow["health"] = pct(battery("AppleRawMaxCapacity"),battery("DesignCapacity"))
            slow["cycles"] = battery("CycleCount")
            if battery("ExternalConnected")==0, let minutes = battery("TimeRemaining"), minutes>0, minutes<65535 { slow["remaining"] = minutes*60 }
            slowClock = now
        }
        if now-processClock>=10 || processClock==0 {
            var list = [ProcessStat](repeating:ProcessStat(),count:4096)
            let count = Int(nb_processes(&list,4096))
            var next = [Int32:Double]()
            var ranked = [(Double,Double,Fact)]()
            for var item in list.prefix(count) {
                let total = Double(item.cpu)*1e-9
                next[item.pid] = total
                let cpu = rate(total,processTimes[item.pid],now-processClock).map { $0*100 }
                ranked.append((cpu ?? 0,Double(item.bytes),Fact(cString(&item.name)+" · \(item.pid)",fmt("cpu",cpu)+"   "+bytes(Double(item.bytes)))))
            }
            processTimes = next
            processClock = now
            processes = [Fact("Top CPU","% of one core · RSS",ranked.sorted { $0.0>$1.0 }.prefix(8).map(\.2)),
                         Fact("Top memory","% of one core · RSS",ranked.sorted { $0.1>$1.1 }.prefix(8).map(\.2))]
        }
        return Sample("MacBook",m.merging(slow) { _,b in b },facts+processes)
    }
}
