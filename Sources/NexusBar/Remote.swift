import Foundation

func valid(_ text: String, _ pattern: String = "^[A-Za-z0-9][A-Za-z0-9._-]{0,200}$") -> Bool {
    !text.contains(where: { $0.isNewline }) && text.range(of:pattern,options:.regularExpression) != nil
}
struct Failure: Error, LocalizedError, Sendable {
    let message: String
    init(_ s: String) { message = s }
    var errorDescription: String? { message }
}
protocol Runner: Sendable {
    func run(_ path: String, _ args: [String], _ timeout: Int) async throws -> Data
}
struct Shell: Runner {
    // Drain stdout on a blocking queue, never on a Swift cooperative worker.
    func run(_ path: String, _ args: [String], _ timeout: Int) async throws -> Data {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos:.utility).async {
                let p = Process(), pipe = Pipe()
                p.executableURL = URL(fileURLWithPath:path)
                p.arguments = args
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                var env = ProcessInfo.processInfo.environment
                env["LC_ALL"] = "C"
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                p.environment = env
                do {
                    try p.run()
                    let deadline = DispatchWorkItem {
                        if p.isRunning { kill(p.processIdentifier,SIGKILL) }
                    }
                    DispatchQueue.global().asyncAfter(deadline:.now()+Double(timeout),execute:deadline)
                    defer { deadline.cancel(); try? pipe.fileHandleForReading.close() }
                    var data = Data()
                    while let chunk = try pipe.fileHandleForReading.read(upToCount:65536), !chunk.isEmpty {
                        data.append(chunk)
                        if data.count>16_777_216 { throw Failure("Response exceeds 16 MiB") }
                    }
                    p.waitUntilExit()
                    guard p.terminationStatus == 0 || (path=="/sbin/ping" && p.terminationStatus==2 && !data.isEmpty) else {
                        throw Failure(p.terminationReason == .uncaughtSignal ? "Timed out" : "Exit \(p.terminationStatus)")
                    }
                    continuation.resume(returning:data)
                } catch {
                    if p.isRunning { p.terminate() }
                    continuation.resume(throwing:error)
                }
            }
        }
    }
}
enum SSH {
    static let socket: String? = {
        var pattern = Array("/tmp/nxb.XXXXXXXX".utf8CString)
        guard mkdtemp(&pattern) != nil else { return nil }
        return String(cString:pattern)+"/%C"
    }()
    static func arguments(_ host: String, _ timeout: Int, _ script: String) throws -> [String] {
        guard valid(host) else { throw Failure("Invalid SSH alias") }
        var args = ["-T","-n","-oBatchMode=yes","-oStrictHostKeyChecking=yes","-oUpdateHostKeys=no",
                    "-oForwardAgent=no","-oForwardX11=no","-oClearAllForwardings=yes","-oPermitLocalCommand=no",
                    "-oConnectionAttempts=1","-oConnectTimeout=\(timeout)","-oServerAliveInterval=5","-oServerAliveCountMax=2"]
        if let path = socket {
            args += ["-oControlMaster=auto","-oControlPersist=60","-oControlPath="+path]
        }
        return args+[host,script]
    }
    static func probe(_ mount: String) throws -> String {
        guard valid(mount,"^/[A-Za-z0-9_./-]{0,180}$") else { throw Failure("Invalid storage path") }
        return #"""
        export LC_ALL=C
        echo "up $(cut -d ' ' -f1 /proc/uptime)"
        echo "load $(cat /proc/loadavg)"
        grep '^cpu' /proc/stat
        grep -E '^(MemTotal|MemAvailable):' /proc/meminfo
        df -Pk \#(mount) | awk 'NR==2 {print "disk",$2,$3}'
        awk '$3 ~ /^(sd[a-z]+|vd[a-z]+|nvme[0-9]+n[0-9]+|mmcblk[0-9]+)$/ {r+=$6; w+=$10; n++} END {if(n) printf "io %.0f %.0f\n",r*512,w*512}' /proc/diskstats
        awk '$1 ~ /^(en|eth|wl|bond)/ {r+=$2; w+=$10; n++} END {if(n) printf "net %.0f %.0f\n",r,w}' /proc/net/dev
        for z in /sys/class/thermal/thermal_zone*; do
          case "$(cat "$z/type" 2>/dev/null)" in cpu-thermal|cpu_thermal|x86_pkg_temp) echo "temp $(cat "$z/temp")"; break;; esac
        done
        if command -v vcgencmd >/dev/null; then vcgencmd get_throttled 2>/dev/null; fi
        if command -v k3s >/dev/null && ids=$(k3s crictl ps -q 2>/dev/null); then :
        elif command -v docker >/dev/null && ids=$(docker ps -q 2>/dev/null); then :
        elif command -v crictl >/dev/null && ids=$(crictl ps -q 2>/dev/null); then :
        else exit 0; fi
        echo "containers $(printf '%s\n' "$ids" | grep -c .)"
        """#
    }
}
struct LinuxStats: Sendable {
    var counters = Metrics()
    var cpu = [String:(Double,Double)]()
    var m = Metrics()
    init(_ raw: String, previous: LinuxStats?) throws {
        var available: Double?
        for line in raw.split(separator:"\n") {
            let items = line.split(whereSeparator:\.isWhitespace).map(String.init)
            guard let key = items.first else { continue }
            let v = items.dropFirst().compactMap(Double.init)
            if key.hasPrefix("cpu"), v.count>=4 {
                let total = v.prefix(8).reduce(0,+)
                cpu[key] = (total-v[3]-(v.count>4 ? v[4] : 0),total)
            } else if key.hasPrefix("throttled=0x"), let bits = Int(key.dropFirst(12),radix:16) {
                m["throttled"] = (bits & 4)>0 ? 1 : 0
            } else if let x = v.first {
                switch key {
                case "up": m["uptime"] = x
                case "load" where v.count>=3: m["load1"] = x; m["load5"] = v[1]; m["load15"] = v[2]
                case "MemTotal:": m["ramTotal"] = x*1024
                case "MemAvailable:": available = x*1024
                case "disk" where v.count>=2: m["diskTotal"] = x*1024; m["storage"] = v[1]*1024
                case "temp": m["temp"] = x/1000
                case "containers": m[key] = x
                case "io" where v.count>=2: counters["read"] = x; counters["write"] = v[1]
                case "net" where v.count>=2: counters["down"] = x; counters["up"] = v[1]
                default: break
                }
            }
        }
        guard cpu["cpu"] != nil, let uptime = m["uptime"] else { throw Failure("Missing Linux /proc counters") }
        m["cores"] = Double(cpu.count-1)
        if let available, let total = m["ramTotal"] { m["memory"] = total-available }
        m["ram"] = pct(m["memory"],m["ramTotal"])
        m["disk"] = pct(m["storage"],m["diskTotal"])
        if let previous, let old = previous.m["uptime"], uptime>old {
            for (key,pair) in cpu {
                m[key=="cpu" ? key : "core"+key.dropFirst(3)] = ticks(pair,previous.cpu[key])
            }
            for (key,x) in counters { m[key] = rate(x,previous.counters[key],uptime-old) }
        }
    }
}
actor PiProvider: MetricProvider {
    let node: Node, timeout: Int, runner: any Runner
    private var previous: LinuxStats?
    init(_ node: Node, _ timeout: Int, runner: any Runner = Shell()) { self.node = node; self.timeout = timeout; self.runner = runner }
    func sample() async -> Sample {
        do {
            let args = try SSH.arguments(node.host,timeout,SSH.probe(node.mount))
            let now = ProcessInfo.processInfo.systemUptime
            let result = try await runner.run("/usr/bin/ssh",args,timeout+4)
            let elapsed = ProcessInfo.processInfo.systemUptime-now
            var stats = try LinuxStats(String(decoding:result,as:UTF8.self),previous:previous)
            previous = stats
            stats.m["latency"] = elapsed*1000
            return Sample(node.id,stats.m)
        } catch {
            previous = nil
            return Sample(node.id,issue:"SSH · \(error.localizedDescription) · Check route, alias and known_hosts")
        }
    }
}
func aggregate(_ samples: [Sample], total: Int) -> Sample {
    let up = samples.filter(\.ok)
    var m = Metrics()
    m["availability"] = pct(Double(up.count),Double(total))
    for k in ["cores","memory","ramTotal","storage","diskTotal","down","up"] {
        let values = up.compactMap { $0.m[k] }
        if !values.isEmpty && values.count == up.count { m[k] = values.reduce(0,+) }
    }
    let temps = up.compactMap { $0.m["temp"] }
    m["temp"] = avg(temps)
    m["peak"] = temps.max()
    for (key,a,b,free) in [("ram","memory","ramTotal","freeRAM"),("disk","storage","diskTotal","freeDisk")] {
        if let used=m[a], let all=m[b] { m[key] = pct(used,all); m[free] = all-used }
    }
    let loads = up.compactMap { s -> Double? in
        guard let cpu=s.m["cpu"], let cores=s.m["cores"] else { return nil }
        return cpu*cores
    }
    if loads.count==up.count, let n=m["cores"], n>0 {
        m["cpu"] = loads.reduce(0,+)/n
        m["freeCPU"] = 100-(m["cpu"] ?? 0)
    }
    return Sample("Cluster",m)
}
