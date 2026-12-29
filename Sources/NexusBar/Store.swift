import Foundation
import AppKit
import UserNotifications

struct Store {
    let root:URL
    init(_ override:URL? = nil) {
        root = override ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NexusBar")
    }
    var settings: URL { root.appendingPathComponent("settings.json") }
    func create() throws { try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]) }
    static func save(_ c:Config,_ url:URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        try encoder.encode(c).write(to:url,options:.atomic)
    }
    func database(_ demo:Bool) throws -> History {
        if !demo { try create() }
        return try History(path:demo ? ":memory:" : root.appendingPathComponent("history.sqlite").path)
    }
}
extension Model {
    func name(_ id:String) -> String {
        if id.hasPrefix("net/") { return "Network · "+name(String(id.dropFirst(4))) }
        return config.nodes.first { $0.id==id }?.name ?? config.endpoints.first { $0.id==id }?.name ?? id
    }
    func load() {
        do {
            if FileManager.default.fileExists(atPath:store.settings.path) {
                let loaded = try JSONDecoder().decode(Config.self,from:Data(contentsOf:store.settings)); try loaded.validate(); config = loaded
            }
        } catch { message = "Unable to read settings. Using defaults." }
        start()
    }
    func export(_ range:ClosedRange<Date>,_ ext:String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "NexusBar"+(demo ? "-DEMO" : "")+"."+ext
        if panel.runModal() == .OK, let url=panel.url {
            Task {
                do { try await history?.export(url,range:range,demo:demo) }
                catch { message = error.localizedDescription }
            }
        }
    }
}
