import Foundation
import SQLite3

struct Incident: Identifiable, Sendable, Equatable {
    var id: String
    var source: String
    var rule: String
    var start: Date
    var end: Date?
    var severity: String
    var evidence: String
    var window: ClosedRange<Date> {
        let lower=start.addingTimeInterval(-300)
        return lower...max(lower,min(Date(),end?.addingTimeInterval(300) ?? Date()))
    }
}
struct Point: Identifiable, Sendable {
    var id: Date { time }
    var time: Date
    var value: Double
    var peak: Double
    var low: Double
    var count: Int
}
struct Bucket: Codable, Sendable {
    var sum: Metrics
    var high: Metrics
    var low: Metrics
    var n: [String:Int]
    init(_ values:Metrics = [:]) {
        sum = values
        high = values
        low = values
        n = values.mapValues { _ in 1 }
    }
    mutating func merge(_ b: Bucket) {
        for (key,value) in b.sum {
            sum[key,default:0]+=value
            high[key] = max(high[key] ?? -.infinity,b.high[key] ?? value)
            low[key] = min(low[key] ?? .infinity,b.low[key] ?? value)
            n[key,default:0]+=b.n[key] ?? 1
        }
    }
    func point(_ key:String, _ time:Date) -> Point? {
        guard let value=sum[key],let count=n[key], count>0 else { return nil }
        return Point(time:time,value:value/Double(count),peak:high[key] ?? value,low:low[key] ?? value,count:count)
    }
}
private final class Database {
    private var db: OpaquePointer?
    init(path:String) throws {
        guard sqlite3_open(path,&db)==SQLITE_OK else { throw Failure("Cannot open history database") }
        sqlite3_busy_timeout(db,2000)
        try execute("PRAGMA journal_mode=WAL")
        try execute("PRAGMA synchronous=NORMAL")
        try execute("CREATE TABLE IF NOT EXISTS sample(src TEXT,t REAL,step INTEGER,data BLOB,PRIMARY KEY(src,t,step)) WITHOUT ROWID")
        try execute("CREATE INDEX IF NOT EXISTS age ON sample(step,t)")
        try execute("CREATE TABLE IF NOT EXISTS incident(id TEXT PRIMARY KEY,src TEXT,rule TEXT,start REAL,finish REAL,severity TEXT,evidence TEXT)")
    }
    deinit { sqlite3_close(db) }
    enum Value { case str(String), num(Double), blob(Data), null }
    func execute(_ sql:String,_ values:[Value] = [],_ row: (OpaquePointer) throws -> Void = { _ in }) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK, let stmt else { throw Failure("Cannot prepare history query") }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        for (i,v) in values.enumerated() {
            let index = Int32(i+1)
            switch v {
            case let .str(s): sqlite3_bind_text(stmt,index,s,-1,transient)
            case let .num(n): sqlite3_bind_double(stmt,index,n)
            case let .blob(data): _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt,index,$0.baseAddress,Int32(data.count),transient) }
            case .null: sqlite3_bind_null(stmt,index)
            }
        }
        while true {
            let rc = sqlite3_step(stmt)
            if rc==SQLITE_DONE { return }
            guard rc==SQLITE_ROW else { throw Failure("History read/write failed (\(rc))") }
            try row(stmt)
        }
    }
}
actor History {
    private let db: Database
    private var maintenance = Date.distantPast
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    init(path:String) throws { db = try Database(path:path) }
    private func write(_ src:String,_ t:Double,_ step:Int,_ data:Data) throws {
        try db.execute("INSERT OR REPLACE INTO sample VALUES(?,?,?,?)",[.str(src),.num(t),.num(Double(step)),.blob(data)])
    }
    func record(_ s:Sample, incidents:[Incident], days:Int) throws {
        try db.execute("BEGIN IMMEDIATE")
        do {
            try write(s.id,s.time.timeIntervalSince1970,0,encoder.encode(s.m.filter { !$0.key.hasPrefix("restart/") }))
            for e in incidents {
                try db.execute("INSERT OR REPLACE INTO incident VALUES(?,?,?,?,?,?,?)",[.str(e.id),.str(e.source),.str(e.rule),.num(e.start.timeIntervalSince1970),e.end.map { .num($0.timeIntervalSince1970) } ?? .null,.str(e.severity),.str(e.evidence)])
            }
            try db.execute("COMMIT")
        } catch { try? db.execute("ROLLBACK"); throw error }
        if s.time.timeIntervalSince(maintenance)>300 {
            try prune(now:s.time,days:days)
            maintenance = s.time
        }
    }
    private func bucket(_ row:OpaquePointer) throws -> Bucket {
        guard let ptr = sqlite3_column_blob(row,3) else { throw Failure("Invalid history row") }
        let data = Data(bytes:ptr,count:Int(sqlite3_column_bytes(row,3)))
        if sqlite3_column_int(row,2)==0 { return Bucket(try decoder.decode(Metrics.self,from:data)) }
        return try decoder.decode(Bucket.self,from:data)
    }
    func prune(now:Date,days:Int) throws {
        let t = now.timeIntervalSince1970, cutoff = t-Double(days)*86400
        try db.execute("BEGIN IMMEDIATE")
        do {
            try db.execute("DELETE FROM incident WHERE finish+300<?",[.num(cutoff)])
            let free = "NOT EXISTS (SELECT 1 FROM incident WHERE sample.t BETWEEN start-300 AND COALESCE(finish+300,1e15))"
            try db.execute("DELETE FROM sample WHERE t<? AND "+free,[.num(cutoff)])
            for (step,next,age) in [(0,60,3600),(60,900,86400)] {
                let before = floor((t-Double(age))/Double(next))*Double(next)
                let filter = "step=? AND t<? AND ("+free+" OR t<\(floor((t-86400)/900)*900))"
                let args: [Database.Value] = [.num(Double(step)),.num(before)]
                var results = [String:[Double:Bucket]]()
                try db.execute("SELECT * FROM sample WHERE "+filter,args) { row in
                    let src = String(cString:sqlite3_column_text(row,0))
                    let time = floor(sqlite3_column_double(row,1)/Double(next))*Double(next)
                    results[src,default:[:]][time,default:Bucket()].merge(try bucket(row))
                }
                guard !results.isEmpty else { continue }
                try db.execute("DELETE FROM sample WHERE "+filter,args)
                for (src,series) in results {
                    for (time,var group) in series {
                        try db.execute("SELECT * FROM sample WHERE src=? AND t=? AND step=?",[.str(src),.num(time),.num(Double(next))]) { group.merge(try bucket($0)) }
                        try write(src,time,next,encoder.encode(group))
                    }
                }
            }
            try db.execute("COMMIT")
        } catch { try? db.execute("ROLLBACK"); throw error }
    }
    func incidents(reconciling config:Config? = nil) throws -> [Incident] {
        // A removed host cannot report a recovery. Stop pinning its open window.
        if let config {
            var ids = Set(config.nodes.map(\.id)+config.endpoints.map(\.id))
            ids.insert("MacBook")
            if config.k3s || !config.context.isEmpty { ids.insert("Kubernetes") }
            for node in config.nodes where !node.probe.isEmpty { ids.insert("net/"+node.id) }
            var stopped = [String]()
            try db.execute("SELECT id,src,rule FROM incident WHERE finish IS NULL") { row in
                func value(_ n:Int32) -> String { String(cString:sqlite3_column_text(row,n)) }
                if !ids.contains(value(1)) || config.muted.contains(value(2)) { stopped.append(value(0)) }
            }
            for id in stopped {
                try db.execute("UPDATE incident SET finish=?,severity='Stopped' WHERE id=?",[.num(Date().timeIntervalSince1970),.str(id)])
            }
        }
        var result = [Incident]()
        try db.execute("SELECT * FROM incident ORDER BY (finish IS NULL) DESC,start DESC LIMIT 500") { row in
            func text(_ i:Int32) -> String { String(cString:sqlite3_column_text(row,i)) }
            func date(_ i:Int32) -> Date { Date(timeIntervalSince1970:sqlite3_column_double(row,i)) }
            result.append(Incident(id:text(0),source:text(1),rule:text(2),start:date(3),end:sqlite3_column_type(row,4)==SQLITE_NULL ? nil : date(4),severity:text(5),evidence:text(6)))
        }
        return result
    }
    func series(_ src:String, _ key:String, _ range:ClosedRange<Date>, limit:Int = 360) throws -> [Point] {
        let t = range.lowerBound.timeIntervalSince1970
        let width = max(0.001,range.upperBound.timeIntervalSince(range.lowerBound)/Double(limit))
        var groups = [Int:(Double,Bucket)]()
        try db.execute("SELECT * FROM sample WHERE src=? AND t BETWEEN ? AND ? ORDER BY t",[.str(src),.num(t),.num(range.upperBound.timeIntervalSince1970)]) { row in
            let stamp = sqlite3_column_double(row,1), slot = Int((stamp-t)/width)
            let b = try bucket(row)
            guard let sum=b.sum[key] else { return }
            var single = Bucket([key:sum])
            single.high[key] = b.high[key]
            single.low[key] = b.low[key]
            single.n[key] = b.n[key]
            groups[slot,default:(stamp,Bucket())].1.merge(single)
        }
        return groups.sorted { $0.key<$1.key }.compactMap { $0.value.1.point(key,Date(timeIntervalSince1970:$0.value.0)) }
    }
    func export(_ url:URL, range:ClosedRange<Date>,demo:Bool = false) throws {
        let json = url.pathExtension.lowercased()=="json"
        let mode = demo ? "SIMULATED" : "live"
        let tmp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath:tmp.path,contents:nil,attributes:[.posixPermissions:0o600]) else { throw Failure("Cannot create export") }
        defer { try? FileManager.default.removeItem(at:tmp) }
        let out = try FileHandle(forWritingTo:tmp)
        defer { try? out.close() }
        func write(_ s:String) throws { try out.write(contentsOf:Data(s.utf8)) }
        func quoted(_ s:String) -> String { "\""+s.replacingOccurrences(of:"\"",with:"\"\"")+"\"" }
        try write(json ? "[" : "unix,source,metric,average,min,max,count,mode\n")
        var first = true
        try db.execute("SELECT * FROM sample WHERE t BETWEEN ? AND ? ORDER BY t",[.num(range.lowerBound.timeIntervalSince1970),.num(range.upperBound.timeIntervalSince1970)]) { row in
            let src = String(cString:sqlite3_column_text(row,0)), t = sqlite3_column_double(row,1)
            let group = try bucket(row)
            for k in group.sum.keys.sorted() {
                guard let p=group.point(k,Date(timeIntervalSince1970:t)) else { continue }
                if json {
                    if !first { try write(",\n") }
                    let obj:Object = ["unix":t,"source":src,"metric":k,"average":p.value,"min":p.low,"max":p.peak,"count":p.count,"mode":mode]
                    try out.write(contentsOf:JSONSerialization.data(withJSONObject:obj))
                    first = false
                } else { try write("\(t),\(quoted(src)),\(quoted(k)),\(p.value),\(p.low),\(p.peak),\(p.count),\(mode)\n") }
            }
        }
        if json { try write("]") }
        try out.synchronize()
        guard rename(tmp.path,url.path)==0 else { throw Failure("Cannot save export") }
    }
}
