import SwiftUI
import ServiceManagement
import UserNotifications

extension Config {
    func validate() throws {
        let ids = nodes.map(\.id)+endpoints.map(\.id)
        guard nodes.count<=64,endpoints.count<=48,Set(ids).count==ids.count,
              Set(menu).count==menu.count,ids.allSatisfy({ valid($0) && !["MacBook","Kubernetes","Tailscale","Cluster"].contains($0) }),
              (1...120).contains(local),(5...600).contains(remote),(5...600).contains(services),
              (2...60).contains(timeout),(1...90).contains(retention),(1...20).contains(sustain),(0...86400).contains(cooldown),
              refresh.values.allSatisfy({ (0...600).contains($0) }),thresholds.values.allSatisfy({ (0...60000).contains($0) }) else { throw Failure("Invalid identifiers, intervals or thresholds") }
        for node in nodes {
            guard valid(node.host),!node.name.isEmpty,node.probe.isEmpty || valid(node.probe) else { throw Failure("Check SSH alias, host name and probe address") }
            _ = try SSH.probe(node.mount)
        }
        guard !k3s || !cluster.isEmpty else { throw Failure("Add a control-plane host first") }
        for e in endpoints {
            guard e.url != nil, !e.name.isEmpty, e.metricsURL.isEmpty || Endpoint.safe(e.metricsURL) != nil else { throw Failure("Use a named HTTP(S) endpoint without credentials, fragment or query") }
        }
    }
}
@MainActor struct Preferences: View {
    @ObservedObject var model:Model
    @State private var draft = Config()
    @State private var page = "General"
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var note = ""
    @State private var tokens = [String:String]()
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Button(model.demo ? "Return to live monitoring" : "Enter demonstration mode") {
                    tokens = [:]
                    model.toggleDemo()
                    draft = model.config
                    note = ""
                }
                Spacer()
                if !model.demo { Button("Apply changes") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
            }
            if model.demo { Text("Simulated samples · Local memory only · Remote probes and notifications disabled.") }
            else {
                Picker("",selection:$page) {
                    ForEach(["General","Hosts","Services","Alerts","Data"],id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                if !note.isEmpty { Text(note).foregroundStyle(.secondary).textSelection(.enabled) }
                switch page {
                case "General": general
                case "Hosts": hosts
                case "Services": endpoints
                case "Alerts": rules
                default: data
                }
            }
        }.onAppear { draft=model.config }
    }
    func step(_ label:String,_ key:Binding<Int>,_ range:ClosedRange<Int>,_ unit:String="s",_ step:Int=1) -> some View {
        Stepper(value:key,in:range,step:step) { HStack { Text(label); Spacer(); Text("\(key.wrappedValue)"+unit).monospacedDigit() } }
    }
    @ViewBuilder var general:some View {
        Picker("Appearance",selection:$draft.appearance) {
            ForEach(["System","Light","Dark"],id:\.self) { Text($0).tag($0) }
        }
        Toggle("Launch at login",isOn:$login)
        Toggle("Battery saver · double polling intervals and stop motion",isOn:$draft.saver)
        step("MacBook",$draft.local,1...120)
        step("SSH hosts",$draft.remote,5...600,"s",5)
        step("APIs and Kubernetes",$draft.services,5...600,"s",5)
        step("Connection timeout",$draft.timeout,2...60)
        Divider()
        menuOptions
    }
    @ViewBuilder var menuOptions:some View {
        Toggle("Show activity icon",isOn:$draft.showIcon)
        ForEach(draft.menu,id:\.self) { m in metricOption(m) }
        Menu("Add menu metric") {
            ForEach(StatusMetric.allCases.filter { !draft.menu.contains($0) },id:\.self) { m in Button(m.rawValue) { draft.menu.append(m) } }
        }.fixedSize()
    }
    func metricOption(_ m:StatusMetric) -> some View {
        let seconds = Binding<Int>(get:{ draft.refresh[m.rawValue] ?? 0 },set:{ draft.refresh[m.rawValue]=$0 })
        return HStack {
                Text(m.rawValue); Spacer()
                Picker("Interval",selection:seconds) {
                    Text("On sample").tag(0)
                    ForEach([5,10,15,30,60] as [Int],id:\.self) { n in Text("\(n)s").tag(n) }
                }.labelsHidden().frame(width:110)
                Button { move(m,-1) } label:{ Image(systemName:"chevron.up") }.help("Move earlier")
                Button { move(m,1) } label:{ Image(systemName:"chevron.down") }.help("Move later")
                Button { draft.menu.removeAll { $0==m } } label:{ Image(systemName:"minus") }.help("Remove")
            }
    }
    func move(_ m:StatusMetric,_ delta:Int) {
        if let i=draft.menu.firstIndex(of:m),draft.menu.indices.contains(i+delta) { draft.menu.swapAt(i,i+delta) }
    }
    @ViewBuilder var hosts:some View {
        Toggle("Read Tailscale peer status", isOn: Binding(
            get: { draft.tailscale == true }, set: { draft.tailscale = $0 }
        ))
        Text("Use trusted OpenSSH aliases. The optional network probe takes a resolvable hostname or IPv4 address.").foregroundStyle(.secondary)
        ForEach($draft.nodes) { $node in
            DisclosureGroup(node.name.isEmpty ? "New host" : node.name) {
                VStack {
                    field("Display name",$node.name)
                    field("SSH alias",$node.host)
                    field("Role",$node.role)
                    field("Filesystem path",$node.mount)
                    field("Ping and DNS",$node.probe)
                    Toggle("Proxmox · exclude from Pi totals",isOn:$node.proxmox)
                    Button("Remove host",role:.destructive) { let id=node.id; draft.nodes.removeAll { $0.id==id } }
                }.padding(8)
            }
        }
        Button("Add host") { draft.nodes.append(Node(name:"",host:"",role:"Worker")) }
        Divider()
        Toggle("K3s over SSH on "+(draft.cluster.first?.name ?? "first Pi"),isOn:$draft.k3s)
        if !draft.k3s { field("kubectl context",$draft.context) }
        Toggle("Read kubelet volume stats when permitted",isOn:$draft.volumeStats)
        Text("Leave the context empty and SSH off to disable Kubernetes. No sudo.").font(.caption).foregroundStyle(.secondary)
    }
    func field(_ label:String,_ value:Binding<String>) -> some View {
        HStack { Text(label).frame(width:120,alignment:.leading); TextField(label,text:value).labelsHidden() }
    }
    @ViewBuilder var endpoints:some View {
        Text("Use the service base URL for Ollama, llama.cpp and Nexus. Include /v1 for OpenAI. Health and Custom use exact URLs.").foregroundStyle(.secondary)
        ForEach($draft.endpoints) { $e in
            DisclosureGroup(e.name.isEmpty ? "New endpoint" : e.name) {
                VStack(alignment:.leading,spacing:10) {
                    field("Name",$e.name)
                    Picker("Provider",selection:$e.kind) { ForEach(Kind.allCases,id:\.self) { k in Text(k.rawValue).tag(k) } }
                    field("URL",$e.address)
                    if e.kind != .health {
                        field("Metrics URL",$e.metricsURL)
                        field("JSON mapping",$e.mapping)
                        Text("For example, tokens=stats.tps,queue=queued").font(.caption)
                    }
                    SecureField("Bearer token · leave blank to keep",text:Binding(get:{ tokens[e.id] ?? "" },set:{ tokens[e.id]=$0 }))
                    HStack {
                        Button("Forget token") { do { try Vault.set(e,""); tokens[e.id]=nil; note="Token removed" } catch { note=error.localizedDescription } }
                        Spacer()
                        Button("Remove endpoint",role:.destructive) { let id=e.id; draft.endpoints.removeAll { $0.id==id } }
                    }
                }.padding(8)
            }
        }
        HStack {
            Button("Add endpoint") { draft.endpoints.append(Endpoint(name:"",address:"",kind:.ollama)) }
            Button("Discover from environment") {
                let found = Endpoint.discover().filter { item in !draft.endpoints.contains { $0.address==item.address } }
                draft.endpoints+=found
                note = "\(found.count) new endpoints. Review before applying."
            }
        }
    }
    @ViewBuilder var rules:some View {
        Toggle("macOS notifications",isOn:$draft.notify)
        Toggle("Notify on recovery",isOn:$draft.recover)
        step("Consecutive samples",$draft.sustain,1...20,"")
        step("Cooldown",$draft.cooldown,0...86400,"s",60)
        Divider()
        ForEach(Rules.keys,id:\.self) { key in
            HStack {
                Toggle(key=="latency" ? "Network latency" : title(key),isOn:Binding(get:{ !draft.muted.contains(key) },set:{ enabled in
                    draft.muted.removeAll { $0==key }
                    if !enabled { draft.muted.append(key) }
                }))
                Spacer()
                if let v=draft.thresholds[key] {
                    Text(key=="health" ? "below" : "above").foregroundStyle(.secondary)
                    TextField("",value:Binding(get:{ draft.thresholds[key] ?? v },set:{ draft.thresholds[key]=$0 }),format:.number).frame(width:65)
                    Text(key=="temp" ? "°C" : key=="latency" ? "ms" : "%")
                }
            }
        }
    }
    @ViewBuilder var data:some View {
        step("Retention",$draft.retention,1...90," days")
        Text("Imports replace the draft. Review hosts and endpoints before applying. API tokens stay in Keychain.").foregroundStyle(.secondary)
        HStack {
            Button("Import settings…") {
                let p=NSOpenPanel()
                if p.runModal() == .OK,let url=p.url {
                    do { let c=try JSONDecoder().decode(Config.self,from:Data(contentsOf:url)); try c.validate(); draft=c; tokens=[:]; note="Imported for review" }
                    catch { note=error.localizedDescription }
                }
            }
            Button("Export settings…") {
                let p=NSSavePanel()
                p.nameFieldStringValue="NexusBar.json"
                if p.runModal() == .OK,let url=p.url {
                    do { try draft.validate(); try Store.save(draft,url) } catch { note=error.localizedDescription }
                }
            }
        }
        Divider()
        Text("Export telemetry from a dashboard chart. A dash means a metric is unavailable or needs a second sample.").foregroundStyle(.secondary)
    }
    func save() {
        do {
            try draft.validate()
            for e in draft.endpoints {
                if let token = tokens[e.id],!token.isEmpty { try Vault.set(e,token) }
            }
            tokens = [:]
            try model.store.create()
            try Store.save(draft,model.store.settings)
            model.config=draft
            model.message=""
            model.start()
            note="Settings saved"
            if draft.notify,Bundle.main.bundleIdentifier != nil {
                Task {
                    do {
                        if try await !UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) { note="Notifications disabled in System Settings" }
                    } catch { note=error.localizedDescription }
                }
            }
            if login && SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            else if !login && SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
        } catch { note=error.localizedDescription }
    }
}
