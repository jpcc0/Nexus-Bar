import SwiftUI
import os

enum Page: String, CaseIterable, Identifiable {
    case overview = "Overview", mac = "MacBook", cluster = "Cluster", kube = "Kubernetes", ai = "AI", network = "Network", alerts = "Alerts", settings = "Settings"
    var id: String { rawValue }
    var icon: String { ["square.grid.2x2","laptopcomputer","server.rack","shippingbox","cpu","point.3.connected.trianglepath.dotted","bell","gearshape"][Self.allCases.firstIndex(of:self)!] }
}
@MainActor final class Model: ObservableObject {
    @Published var page = Page.overview
    @Published var samples = [String:Sample]()
    @Published var trail = [String:[Sample]]()
    @Published var config = Config()
    @Published var message = ""
    @Published var demo = false
    @Published var incidents = [Incident]()
    var savedConfig:Config?
    private let log = Logger(subsystem:"local.nexusbar.monitor",category:"Collectors")
    var store = Store()
    var history: History?
    var rules = Rules()
    var didReset: (() -> Void)?
    var didUpdate: (() -> Void)?
    var expand: (() -> Void)?
    var tasks = [Task<Void,Never>]()
    var mac: Sample? { samples["MacBook"] }
    var nodes: [Sample] { config.cluster.compactMap { samples[$0.id] } }
    var count: String { "\(nodes.filter(\.ok).count)/\(config.cluster.count)" }
    func start() {
        tasks.forEach { $0.cancel() }
        tasks = []
        samples = [:]
        trail = [:]
        rules = Rules()
        do { history = try store.database(demo) }
        catch { history = nil; message = error.localizedDescription }
        incidents = []
        didReset?()
        tasks.append(Task {
            do {
                let restored = try await history?.incidents(reconciling:config) ?? []
                if Task.isCancelled { return }
                incidents = restored
            }
            catch { message = error.localizedDescription }
            if Task.isCancelled { return }
            rules.restore(incidents)
            if demo { await runDemo() } else { runProviders() }
        })
    }
    func runProviders() {
        loop(MacProvider(),config.local)
        if config.k3s || !config.context.isEmpty { loop(Kubernetes(config:config),config.services) }
        if config.tailscale == true { loop(Tailnet(),max(30,config.services)) }
        for endpoint in config.endpoints { loop(Inference(endpoint,config.timeout),config.services) }
        for node in config.nodes {
            loop(PiProvider(node,config.timeout),config.remote)
            if !node.probe.isEmpty { loop(Probe(node:node),max(15,config.services)) }
        }
    }
    func loop(_ source: any MetricProvider, _ seconds: Int) {
        tasks.append(Task { [weak self] in
            var failures = 0
            while !Task.isCancelled, let self {
                let s = await source.sample()
                if Task.isCancelled { return }
                await self.accept(s)
                failures = s.ok ? 0 : min(6,failures+1)
                let delay = min(900,seconds * (1 << max(0,failures-1))) * (self.config.saver ? 2 : 1)
                try? await Task.sleep(for:.seconds(delay))
            }
        })
    }
    func accept(_ s: Sample) async {
        if !demo && samples[s.id]?.ok != s.ok {
            if s.ok { log.info("Provider ready: \(s.id,privacy:.private)") }
            else { log.error("Provider unavailable: \(s.id,privacy:.private)") }
        }
        samples[s.id] = s
        // Inventory and process trees belong to the latest snapshot only.
        let summary = ["cpu","ram","disk","down","online","loss"].reduce(into:Metrics()) { $0[$1]=s.m[$1] }
        var recent = Sample(s.id,summary,issue:s.issue)
        recent.time = s.time
        trail[s.id] = Array(((trail[s.id] ?? [])+[recent]).suffix(60))
        didUpdate?()
        let changes = rules.evaluate(s,config)
        for (event,send) in changes {
            incidents.removeAll { $0.id==event.id }
            incidents.insert(event,at:0)
            if incidents.count>500 { incidents.removeLast() }
            if !demo && config.notify && send { notify(event,name:name(s.id)) }
        }
        do { try await history?.record(s,incidents:changes.map { $0.0 },days:config.retention) }
        catch { message = error.localizedDescription }
    }
}
