import Foundation
extension Model {
    func toggleDemo() {
        if demo {
            demo = false
            guard let saved = savedConfig else { config = Config(); load(); return }
            config = saved
            savedConfig = nil
        } else {
            savedConfig = config
            demo = true
            config = Demo.configuration(appearance:config.appearance)
        }
        start()
    }
    func seedDemo() async {
        let now = Date()
        let event = Incident(id:"fixture",source:"ember",rule:"temp",start:now.addingTimeInterval(-420),end:now.addingTimeInterval(-330),severity:"Critical",evidence:"Simulated temperature reached 82 °C above the 75 °C threshold")
        incidents = [event]
        for t in stride(from:-750,through:0,by:15) {
            if Task.isCancelled { return }
            for sample in Demo.samples(config,now,Double(t)) {
                guard !Task.isCancelled else { return }
                samples[sample.id] = sample
                trail[sample.id,default:[]].append(sample)
                do { try await history?.record(sample,incidents:t == -750 && sample.id=="MacBook" ? [event] : [],days:30) }
                catch { message = error.localizedDescription }
            }
        }
        didUpdate?()
    }
    func runDemo() async {
        await seedDemo()
        let now = Date()
        while !Task.isCancelled {
            try? await Task.sleep(for:.seconds(4))
            for s in Demo.samples(config,now,Date().timeIntervalSince(now)) {
                guard !Task.isCancelled else { return }
                await accept(s)
            }
        }
    }
}
enum Demo {
    // The demo never loads the user's configuration or starts live providers.
    static func configuration(appearance:String = "System") -> Config {
        var config = Config()
        config.appearance = appearance
        config.tailscale = true
        config.nodes = [("atlas","Control plane"), ("cove","Worker"),
                        ("ember","Inference"), ("lumen","Storage")].map { name,role in
            let host = name + ".example.invalid"
            return Node(id:name, name:name, host:host, role:role, probe:host)
        }
        config.endpoints = [Endpoint(id:"example",name:"Inference lab",address:"",kind:.nexus)]
        return config
    }

    static func samples(_ config:Config,_ start:Date,_ t:Double) -> [Sample] {
        let surge = (-420...(-330)).contains(t) ? 1.0 : 0
        let g = 1073741824.0
        func wave(_ i:Double) -> Double { sin(t/23+i)*7 + cos(t/8+i)*5 }
        var result = [Sample]()
        let mac:Metrics = ["cpu":25+wave(2),"ram":63+wave(3)/4,"disk":51,"battery":87,"gpu":27+wave(3),"P":39,"E":15,"cores":11,"down":(14+wave(1))*100000,"up":300000,"thermal":0,"pressure":1,"health":96,"cycles":110,"ramTotal":18*g,"memory":11.3*g,"swap":256000000,"uptime":91244,"read":7e6,"write":2e6,"traffic":24e6,"storage":255*g,"diskTotal":500*g]
        var local = Sample("MacBook",mac,[Fact("Interfaces","1 up",[Fact("en0","Wi-Fi")])])
        for i in 0..<11 { local.m["core\(i)"] = 30+wave(Double(i)) }
        result.append(local)
        for (i,n) in config.nodes.enumerated() {
            let v = wave(Double(i)), boost = i==2 ? surge : 0
            let cpu = 20+Double(i)*10+v+boost*48
            let ram = 32+Double(i)*9+v/4, capacity = i==0 ? 931*g : 128*g
            var s = Sample(n.id,["cpu":cpu,"ram":ram,"memory":ram*8*g/100,"ramTotal":8*g,"disk":40,"storage":capacity*0.4,"diskTotal":capacity,"temp":49+Double(i)*4+v/3+boost*21,"cores":4,"up":320000,"down":524288,"latency":28+v,"uptime":402000,"containers":12,"load1":1.2,"load5":0.9,"load15":0.6,"throttled":boost,"read":190000,"write":75000])
            for j in 0..<4 { s.m["core\(j)"] = cpu+Double(j) }
            result.append(s)
            result.append(Sample("net/"+n.id,["rtt":15+v+boost*75,"dns":2,"loss":0]))
        }
        result.append(Sample("Tailscale",[:],[Fact("Peers","Running",config.nodes.map { Fact($0.name,"Direct") })]))
        let workload = Fact("Pod · inference-62","Running",[Fact("ember","CPU 835m / 500m"),Fact("engine","0 restarts")])
        let deploy = Fact("Deploy · inference","1/1 ready",[Fact("Available","True")])
        result.append(Sample("Kubernetes",["running":1,"ready":4,"nodes":4,"pending":0,"failed":0,"crash":0,"restarts":3,"unhealthy":0,"pod/lab/inference-62":835+surge*1560],[Fact("lab","CPU 835m / 500m",[deploy,workload])]))
        result.append(Sample("example",["active":2,"available":4,"workers":2,"tokens":18+wave(1)/3-surge*10,"response":902+surge*3000,"queue":1+surge*17,"ttft":244+surge*900,"worker":64+wave(4),"inflight":3,"failed":0,"modelMemory":5*g,"rpm":8,"requests":905,"probe":14],[Fact("Lab · 3B","Loaded"),Fact("Lab · 1B","Loaded")]))
        return result.map { var s=$0; s.time=start.addingTimeInterval(t); return s }
    }
}
