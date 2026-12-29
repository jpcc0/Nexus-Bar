import Foundation
import AppKit
import Hardware

struct StubRunner: Runner {
    var data: Data
    func run(_ path:String,_ args:[String],_ timeout:Int) async throws -> Data { data }
}
@main struct Checks {
    static func check(_ ok:Bool,_ label:String) {
        if !ok { fatalError("FAILED · "+label) }
        print("PASS · "+label)
    }
    @MainActor static func main() async throws {
        let example = try Data(contentsOf:URL(fileURLWithPath:"Examples/settings.json"))
        let imported = try JSONDecoder().decode(Config.self,from:example)
        try imported.validate()
        check(imported.nodes.count==4 && imported.endpoints.isEmpty,"sample settings validated")
        let roundTrip = try JSONEncoder().encode(imported)
        check(try JSONDecoder().decode(Config.self,from:roundTrip)==imported,"settings round trip")
        let defaults = Config()
        check(defaults.nodes.isEmpty && defaults.endpoints.isEmpty && defaults.context.isEmpty &&
              !defaults.k3s && defaults.tailscale != true,"fresh install starts with local telemetry only")
        var c = imported
        try c.validate()
        check(rate(9,12,5)==nil && rate(33,3,5)==6,"counter reset and delta")
        check(ticks((22,50),(7,20))==50 && ticks((1,3),nil)==nil,"tick utilization")
        check(fmt("cores",16)=="16" && fmt("ram",nil)=="—","missing data and core count")
        check((try? SSH.arguments("-Fconfig",4,"uptime"))==nil && (try? SSH.probe("/; exit"))==nil,"SSH injection rejection")
        let args = try SSH.arguments("pi-alias",4,"uptime")
        check(args.contains("-oStrictHostKeyChecking=yes") && args.contains("-oBatchMode=yes") && args.contains("-oForwardAgent=no"),"host trust and disabled forwarding")
        let fixture = """
        up 123
        cpu 10 0 30 60 0 0 0 0 0 0
        cpu0 10 0 30 60
        MemTotal: 4096 kB
        MemAvailable: 1024 kB
        disk 10000 4000
        io 1024 2048
        net 800 320
        temp 49500
        containers 5
        load 0.13 0.14 0.15 1/123 456
        throttled=0x50004
        """
        let first = try LinuxStats(fixture,previous:nil)
        let second = try LinuxStats(fixture.replacingOccurrences(of:"up 123",with:"up 125").replacingOccurrences(of:"10 0 30 60",with:"30 0 30 80").replacingOccurrences(of:"800 320",with:"1000 520"),previous:first)
        check(first.m["cpu"]==nil && second.m["cpu"]==50 && second.m["core0"]==50 && second.m["ram"]==75,"Linux CPU and memory")
        check(second.m["throttled"]==1 && second.m["temp"]==49.5 && second.m["down"]==100,"Pi thermal and bandwidth")
        let host = await PiProvider(c.nodes[0],4,runner:StubRunner(data:Data(fixture.utf8))).sample()
        check(host.ok && host.m["containers"]==5,"SSH collector integration")
        let summary = aggregate([host,Sample("worker",issue:"offline")],total:2)
        check(summary.m["availability"]==50 && summary.m["cores"]==1 && summary.m["disk"]==40,"partial aggregate")
        let echo = try await Shell().run("/bin/echo",["ok"],2)
        check(String(decoding:echo,as:UTF8.self)=="ok\n","subprocess transport")
        check((try? await Shell().run("/bin/sleep",["3"],1))==nil,"subprocess timeout")
        check(quantity("250m")==0.25 && abs((quantity("123000000n") ?? 0)-0.123)<1e-12 && quantity("2Gi")==2147483648,"Kubernetes quantities")
        let meta = ["name":"job","namespace":"lab","uid":"pod1"]
        let state:Object = ["name":"engine","restartCount":3,"state":["waiting":["reason":"CrashLoopBackOff"]]]
        let pod:Object = ["kind":"Pod","metadata":meta,"spec":["containers":[["name":"engine","resources":["requests":["cpu":"100m"]]] as Object]],"status":["phase":"Running","containerStatuses":[state]] as Object]
        let usage:Object = ["metadata":meta,"containers":[["name":"engine","usage":["cpu":"2m","memory":"2Mi"]] as Object]]
        let k = Kubernetes.parse([pod],usage:[usage],events:nil,volumes:[:])
        check(k.m["crash"]==1 && k.m["restarts"]==3 && k.m["ns/lab"]==2,"workload metrics and crash loops")
        check((try? await Kubernetes(config:c).logs(["x;echo","n","p"]))==nil,"read-only log target validation")
        let e = Endpoint(name:"test",address:"https://example.invalid",kind:.ollama)
        let ai = try Inference.parse(e,["models":[["name":"test"]]],["models":[["name":"test","size":1024] as Object]])
        check(ai.m["active"]==1 && ai.m["modelMemory"]==1024 && ai.m["tokens"]==nil,"Ollama inventory without invented throughput")
        let api = Endpoint(name:"test",address:e.address,kind:.custom,mapping:"tokens=stats.speed")
        let custom = try Inference.parse(api,["stats":["speed":12.5]])
        check(custom.m["tokens"]==12.5 && Inference.prometheus("llamacpp:requests_deferred 2\n")["queue"]==2,"mapped JSON and Prometheus metrics")
        check(Endpoint.safe("https://u:secret@example.invalid")==nil && Endpoint.safe("https://example.invalid?key=secret")==nil,"secret-bearing URL rejection")
        check(Endpoint.discover(["OPENAI_BASE_URL":"https://example.invalid/v1"]).first?.target?.path=="/v1/models","configured endpoint discovery")
        var rules=Rules()
        let hot=Sample("MacBook",["cpu":91]), cool=Sample("MacBook",["cpu":10])
        check(rules.evaluate(hot,c).isEmpty,"sustained threshold")
        let raised=rules.evaluate(hot,c)
        check(raised.count==1 && raised[0].1 && rules.evaluate(hot,c).isEmpty,"deduplication")
        check(rules.evaluate(Sample("MacBook"),c).isEmpty && rules.evaluate(cool,c).first?.0.end != nil,"unknown reading and recovery")
        _=rules.evaluate(hot,c)
        check(rules.evaluate(hot,c).first?.1==false,"cooldown")
        var partial = Rules()
        _ = partial.evaluate(hot,c)
        _ = partial.evaluate(Sample("MacBook"),c)
        check(partial.evaluate(hot,c).isEmpty,"missing samples break pending streaks")
        var restarts = k
        _=rules.evaluate(k,c)
        restarts.m["restart/pod1"]=4
        check(rules.evaluate(restarts,c).contains { $0.0.rule=="restart" },"restart delta")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let store = try History(path:dir.appendingPathComponent("test.sqlite").path)
        let t = Date(timeIntervalSince1970:1_700_000_100)
        let event = Incident(id:"1",source:"pi",rule:"temp",start:t,end:t.addingTimeInterval(30),severity:"Critical",evidence:"test")
        for i in [-600,-599,-300,0,330,600] {
            var s = Sample("pi",["temp":Double(i+700)])
            s.time=t.addingTimeInterval(Double(i))
            try await store.record(s,incidents:i==0 ? [event] : [],days:30)
        }
        try await store.prune(now:t.addingTimeInterval(7200),days:30)
        let range = t.addingTimeInterval(-660)...t.addingTimeInterval(660)
        let points = try await store.series("pi","temp",range,limit:2000)
        check(points.count==5 && points.first?.count==2 && points.first?.value==100.5 && points.first?.peak==101,"weighted downsampling")
        check(try await store.incidents()==[event] && points.filter { event.window.contains($0.time) }.count==3,"incident boundaries")
        for ext in ["json","csv"] {
            let url=dir.appendingPathComponent("out."+ext)
            try await store.export(url,range:range)
            let data=try Data(contentsOf:url)
            check(ext=="json" ? (try JSONSerialization.jsonObject(with:data) as? [Object])?.count==10 : data.starts(with:Data("unix,source".utf8)),"export "+ext)
        }
        let demoURL=dir.appendingPathComponent("demo.csv")
        try await store.export(demoURL,range:range,demo:true)
        check(try String(contentsOf:demoURL,encoding:.utf8).contains("SIMULATED"),"demo provenance in telemetry export")
        let reopened = try History(path:dir.appendingPathComponent("test.sqlite").path)
        check(try await reopened.incidents().first?.evidence=="test","durable incident state across connections")
        try await store.prune(now:t.addingTimeInterval(32*86400),days:30)
        check(try await store.series("pi","temp",range).isEmpty,"retention")
        let model=Model()
        model.demo=true
        model.config=Demo.configuration()
        model.history=try History(path:":memory:")
        await model.seedDemo()
        check(model.incidents.count==1 && model.trail["MacBook"]?.count==51,"isolated demo replay seed")
        let window = model.incidents[0].window
        let series = try await model.history!.series("ember","temp",window)
        let track = Track(source:"ember",key:"temp",points:series)
        check(track.spike(model.incidents[0].start) != nil,"correlated spike analysis")
        let mac=MacProvider()
        _=await mac.sample()
        try await Task.sleep(for:.milliseconds(500))
        let native=await mac.sample()
        check(native.m["cpu"] != nil && native.m["memory"] != nil && native.m["swap"] != Double(UInt64.max),"native Mac integration")
        var processes = [ProcessStat](repeating:ProcessStat(),count:4096)
        let before = nb_cost(0)
        let count = Int(nb_processes(&processes,4096))
        let after = nb_cost(0)
        let own = processes.prefix(count).first { $0.pid == getpid() }
        let cpuSeconds = Double(own?.cpu ?? 0) / 1e9
        check(own != nil && cpuSeconds >= before-0.002 && cpuSeconds <= after+0.002,"Top CPU matches process resource accounting")
        c.remote=0
        check((try? c.validate())==nil,"invalid polling interval")
        print("All checks passed")
    }
}
