import Foundation
import Security

let aiKeys = ["available","active","requests","inflight","tokens","ttft","response","rpm","workers","modelMemory","queue","failed","worker","probe"]
extension Endpoint {
    var url: URL? { Self.safe(address) }
    static func safe(_ text:String) -> URL? {
        guard let c = URLComponents(string:text), let host = c.host, !host.isEmpty,
              ["http","https"].contains(c.scheme), c.user==nil, c.password==nil, c.fragment==nil, c.query==nil else { return nil }
        return c.url
    }
    var canAuthenticate: Bool {
        url?.scheme=="https" || ["127.0.0.1","localhost","[::1]"].contains(url?.host ?? "")
    }
    var account: String { id+"|"+address }
    var target:URL? {
        switch kind {
        case .ollama: return url?.appendingPathComponent("api/tags")
        case .openAI: return url?.appendingPathComponent("models")
        case .llama: return url?.appendingPathComponent("v1/models")
        case .nexus: return url?.appendingPathComponent("api/status")
        default: return url
        }
    }
    static func discover(_ env:[String:String] = ProcessInfo.processInfo.environment) -> [Endpoint] {
        var result = [Endpoint]()
        for (key,kind) in [("OLLAMA_HOST",Kind.ollama),("OPENAI_BASE_URL",.openAI),("LLAMA_BASE_URL",.llama),("NEXUS_BASE_URL",.nexus)] {
            if let value = env[key], safe(value) != nil {
                result.append(Endpoint(name:key,address:value,kind:kind))
            }
        }
        if let path = env["NEXUS_WORKERS_FILE"], let data = try? Data(contentsOf:URL(fileURLWithPath:path)),
           let items = try? JSONSerialization.jsonObject(with:data) as? [Object] {
            for worker in items where safe(worker.str("url")) != nil {
                result.append(Endpoint(name:worker.str("name"),address:worker.str("url"),kind:.ollama))
            }
        }
        return result
    }
}
enum Vault {
    static func query(_ account:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"local.nexusbar.api",kSecAttrAccount as String:account]
    }
    static func set(_ e:Endpoint, _ token:String) throws {
        guard e.canAuthenticate || token.isEmpty else { throw Failure("Tokens require HTTPS or loopback") }
        let q = query(e.account)
        if token.isEmpty { SecItemDelete(q as CFDictionary); return }
        let attrs = [kSecValueData as String:Data(token.utf8)]
        let rc = SecItemUpdate(q as CFDictionary,attrs as CFDictionary)
        if rc==errSecItemNotFound {
            guard SecItemAdd(q.merging(attrs) { _,b in b } as CFDictionary,nil)==errSecSuccess else { throw Failure("Cannot add Keychain item") }
        } else if rc != errSecSuccess { throw Failure("Keychain update failed") }
    }
    static func token(_ e:Endpoint) throws -> String? {
        guard e.canAuthenticate else { return nil }
        var q = query(e.account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result:CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary,&result)
        if status==errSecItemNotFound { return nil }
        guard status==errSecSuccess, let data = result as? Data else { throw Failure("Keychain unavailable") }
        return String(data:data,encoding:.utf8)
    }
}
private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse, newRequest request:URLRequest) async -> URLRequest? { nil }
}
protocol HTTPReading: Sendable {
    func get(_ url:URL, token:String?, timeout:Int) async throws -> Data
}
struct HTTP: HTTPReading {
    private static let session:URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.timeoutIntervalForResource = 45
        return URLSession(configuration:c,delegate:NoRedirect(),delegateQueue:nil)
    }()
    func get(_ url:URL, token:String?, timeout:Int) async throws -> Data {
        var req = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:Double(timeout))
        if let token { req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization") }
        let (stream,response) = try await Self.session.bytes(for:req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure("HTTP \(status)") }
        var data = Data()
        for try await byte in stream {
            if data.count>=2097152 { throw Failure("API response exceeds 2 MiB") }
            data.append(byte)
        }
        return data
    }
}
actor Inference: MetricProvider {
    let e: Endpoint, timeout: Int, http: any HTTPReading
    private var baseline: (Date,Double)?
    init(_ e:Endpoint,_ timeout:Int,http:any HTTPReading = HTTP()) { self.e = e; self.timeout = timeout; self.http = http }
    func sample() async -> Sample {
        guard let url = e.target else { return Sample(e.id,issue:"Invalid URL") }
        do {
            let token = try Vault.token(e)
            let now = Date()
            let data = try await http.get(url,token:token,timeout:timeout)
            let ms = Date().timeIntervalSince(now)*1000
            if e.kind == .health { return Sample(e.id,["response":ms]) }
            let root = try decode(data)
            var extra: Object?
            if e.kind == .ollama, let ps = e.url?.appendingPathComponent("api/ps") {
                extra = try? decode(await http.get(ps,token:token,timeout:timeout))
            }
            var result = try Self.parse(e,root,extra)
            result.m["probe"] = ms
            if let other = Endpoint.safe(e.metricsURL), let raw = try? await http.get(other,token:nil,timeout:timeout) {
                let values = Self.prometheus(String(decoding:raw,as:UTF8.self))
                result.m.merge(values) { _,b in b }
            }
            if let requests = result.m["requests"] {
                if let (t,v) = baseline,result.m["rpm"]==nil { result.m["rpm"] = rate(requests,v,now.timeIntervalSince(t)).map { $0*60 } }
                baseline = (now,requests)
            }
            return result
        } catch { return Sample(e.id,issue:(error as? Failure)?.message ?? "Endpoint unavailable") }
    }
    static func parse(_ e:Endpoint,_ obj:Object,_ extra:Object? = nil) throws -> Sample {
        var values = Metrics(), facts = [Fact]()
        var loaded = Set<String>(), names = [String]()
        switch e.kind {
        case .ollama:
            guard obj["models"] is [Object] else { throw Failure("Missing Ollama inventory") }
            names = obj.list("models").map { $0.str("name") }
            if let rows = extra?["models"] as? [Object] {
                loaded = Set(rows.map { $0.str("name") })
                values["active"] = Double(loaded.count)
                let memory = rows.compactMap { $0.num("size") }
                if memory.count==rows.count { values["modelMemory"] = memory.reduce(0,+) }
            }
        case .openAI,.llama:
            guard obj["data"] is [Object] else { throw Failure("Missing model list") }
            names = obj.list("data").map { $0.str("id") }
        case .nexus:
            guard let workers = obj["workers"] as? [Object] else { throw Failure("Missing Nexus workers") }
            values["workers"] = Double(workers.filter { $0["online"] as? Bool == true }.count)
            values["queue"] = obj.num("queue_depth")
            values["inflight"] = obj.num("active_requests")
            for w in workers {
                loaded.formUnion(w["loaded_models"] as? [String] ?? [])
                names += w["models"] as? [String] ?? []
                facts.append(Fact(w.str("name"),w["online"] as? Bool == true ? "Online" : "Offline"))
            }
            values["active"] = Double(loaded.count)
            let recent = obj.list("recent_inference")
            values["tokens"] = avg(recent.compactMap { $0.num("tokens_per_second") })
            values["ttft"] = avg(recent.compactMap { $0.num("time_to_first_token_ms") })
            values["response"] = avg(recent.compactMap { $0.num("duration_ms") })
        case .custom:
            names = obj["models"] as? [String] ?? []
            for key in aiKeys { values[key] = obj.num(key) }
            if obj["healthy"] as? Bool == false { return Sample(e.id,values,issue:"Reports unhealthy") }
        case .health: break
        }
        if !names.isEmpty || [.ollama,.openAI,.llama].contains(e.kind) { values["available"] = Double(Set(names).count) }
        for pair in e.mapping.split(separator:",") {
            let fields = pair.split(separator:"=").map(String.init)
            guard fields.count==2,aiKeys.contains(fields[0]) else { continue }
            var v:Any? = obj
            for part in fields[1].split(separator:".") { v = (v as? Object)?[String(part)] }
            if let n = v as? NSNumber { values[fields[0]] = n.doubleValue }
        }
        facts += Set(names).union(loaded).sorted().map { Fact($0,loaded.contains($0) ? "Loaded" : "Available") }
        return Sample(e.id,values,facts)
    }
    static func prometheus(_ text:String) -> Metrics {
        var result = Metrics()
        let keys = ["llamacpp:predicted_tokens_seconds":"tokens","llamacpp:requests_processing":"inflight","llamacpp:requests_deferred":"queue","requests_total":"requests","requests_failed_total":"failed","tokens_per_second":"tokens","worker_utilization_percent":"worker","time_to_first_token_ms":"ttft","queue_depth":"queue"]
        for line in text.split(separator:"\n") {
            let parts = line.split(whereSeparator:\.isWhitespace)
            if parts.count>=2,let key=keys[String(parts[0])],let n=Double(parts[1]),n.isFinite { result[key]=n }
        }
        return result
    }
}
