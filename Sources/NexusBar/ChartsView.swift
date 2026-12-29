import SwiftUI
import Charts

struct Trend {
    var points: [Point]
    var mean: Double? {
        let n = points.reduce(0) { $0+$1.count }
        return n==0 ? nil : points.reduce(0) { $0+$1.value*Double($1.count) }/Double(n)
    }
    var peak: Point? { points.max { $0.peak<$1.peak } }
    var forecast: String? {
        guard let first = points.first, let last = points.last, points.count>=8,
              last.time.timeIntervalSince(first.time)>=3600 else { return nil }
        let xs = points.map { $0.time.timeIntervalSince(first.time)/86400 }
        let x = avg(xs) ?? 0, y = avg(points.map(\.value)) ?? 0
        var xx = 0.0, xy = 0.0, yy = 0.0
        for (t,p) in zip(xs,points) {
            xx+=(t-x)*(t-x)
            xy+=(t-x)*(p.value-y)
            yy+=(p.value-y)*(p.value-y)
        }
        guard xx>0, yy>0, xy>0, xy*xy/(xx*yy)>0.5, last.value<100 else { return nil }
        let days = (100-last.value)*xx/xy
        return days<3650 ? "Linear estimate to full · "+number(days)+" days" : nil
    }
}
@MainActor struct HistoryView: View {
    @ObservedObject var model: Model
    let source: String
    let keys: [String]
    let wide: Bool
    @State private var metric = ""
    @State private var span = Span.five
    @State private var points = [Point]()
    @State private var focus: Date?
    @State private var end = Date()
    var selected: String { keys.contains(metric) ? metric : keys.first ?? "cpu" }
    var range: ClosedRange<Date> { end.addingTimeInterval(-Double(span.rawValue))...end }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                Picker("",selection:Binding(get:{ selected },set:{ metric=$0 })) {
                    ForEach(keys,id:\.self) { key in Text(title(key)).tag(key) }
                }.labelsHidden().frame(maxWidth:wide ? 195 : 124).accessibilityLabel("Metric")
                Spacer()
                Picker("",selection:$span) {
                    ForEach(Span.allCases) { s in Text(s.label).tag(s) }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize().accessibilityLabel("Time range")
            }
            if points.isEmpty {
                Text("No readings in this range").foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:80)
            } else {
                graph
                summary
            }
            if wide {
                HStack {
                    Text("History · "+model.name(source)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Menu("Export all sources") {
                        Button("CSV") { model.export(range,"csv") }
                        Button("JSON") { model.export(range,"json") }
                    }.fixedSize().controlSize(.small)
                }
            }
        }
        .task(id:source+"|"+selected+span.label+String(model.demo)) {
            points = []
            while !Task.isCancelled {
                let date = Date()
                do {
                    let window = date.addingTimeInterval(-Double(span.rawValue))...date
                    let values = try await model.history?.series(source,selected,window) ?? []
                    if Task.isCancelled { break }
                    points = values
                    end = date
                    try await Task.sleep(for:.seconds(max(model.config.local,span.rawValue>3600 ? 30 : 3)))
                } catch is CancellationError { break }
                catch { model.message = error.localizedDescription; break }
            }
        }
    }
    var nearest: Point? {
        guard let focus else { return nil }
        return points.min { abs($0.time.timeIntervalSince(focus))<abs($1.time.timeIntervalSince(focus)) }
    }
    var graph: some View {
        Chart {
            ForEach(points) { p in
                AreaMark(x:.value("Time",p.time),y:.value("Mean",p.value)).foregroundStyle(metricColor(selected).opacity(0.09))
                LineMark(x:.value("Time",p.time),y:.value("Mean",p.value)).foregroundStyle(metricColor(selected)).lineStyle(StrokeStyle(lineWidth:1.5))
                if points.count==1 { PointMark(x:.value("Time",p.time),y:.value("Value",p.value)).foregroundStyle(metricColor(selected)) }
            }
            if let p = nearest {
                RuleMark(x:.value("Time",p.time)).foregroundStyle(Color.secondary.opacity(0.5))
                PointMark(x:.value("Time",p.time),y:.value("Value",p.value)).foregroundStyle(metricColor(selected))
            }
        }.chartXScale(domain:range)
        .chartYAxis { AxisMarks(values:.automatic(desiredCount:4)) { v in
            AxisGridLine()
            AxisValueLabel { if let y = v.as(Double.self) { Text(fmt(selected,y)) } }
        } }
        .frame(height:wide ? 194 : 126)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    if case .active(let location) = phase {
                        focus = proxy.value(atX:location.x-geo[proxy.plotAreaFrame].origin.x)
                    } else { focus = nil }
                }
            }
        }
    }
    var summary: some View {
        let trend = Trend(points:points)
        return VStack(alignment:.leading,spacing:6) {
            if let p = nearest {
                Text(p.time.formatted()+"   "+fmt(selected,p.value)+"   High "+fmt(selected,p.peak))
            } else if let peak = trend.peak {
                Text("Avg "+fmt(selected,trend.mean)+"     Peak "+fmt(selected,peak.peak)+"  ·  "+peak.time.formatted(date:.abbreviated,time:.shortened))
            }
            if selected=="traffic" {
                Text("Total across sampled intervals   "+bytes(points.reduce(0) { $0+$1.value*Double($1.count) }))
            }
            if ["disk","ram"].contains(selected), let forecast = trend.forecast { Text(forecast) }
        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }
}
extension Panel {
    @ViewBuilder var alerts: some View {
        heading("Incidents  /  "+String(model.incidents.filter { $0.end==nil }.count)+" active")
        if model.incidents.isEmpty { Text("No incidents recorded").foregroundStyle(.secondary) }
        ForEach(model.incidents) { e in
            DisclosureGroup {
                Replay(model:model,incident:e)
                Text(e.evidence).textSelection(.enabled)
                Text("Detected "+e.start.formatted()+"   ·   "+(e.end?.formatted() ?? "Ongoing")).foregroundStyle(.secondary)
            } label:{
                HStack {
                    Circle().fill(e.end != nil ? mint : .orange).frame(width:7,height:7)
                    Text(model.name(e.source)+" · "+title(e.rule))
                    Spacer()
                    Text(e.end == nil || e.severity=="Stopped" ? e.severity : "Recovered").foregroundStyle(.secondary)
                }
            }
        }
    }
}

@MainActor struct Comparison: View {
    @ObservedObject var model: Model
    @State private var key = "cpu"
    @State private var span = Span.hour
    @State private var lines = [Track]()
    @State private var stamp = Date()
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Picker("Compare",selection:$key) {
                    ForEach(["cpu","ram","disk","temp","latency","online"] as [String],id:\.self) { v in Text(title(v)).tag(v) }
                }.frame(width:220)
                Spacer()
                Picker("",selection:$span) { ForEach(Span.allCases) { v in Text(v.label).tag(v) } }
                    .pickerStyle(.segmented).controlSize(.small).fixedSize().labelsHidden()
            }
            if lines.isEmpty { Text("Waiting for node samples").foregroundStyle(.secondary) }
            else {
                Chart(lines) { line in
                    ForEach(line.points) { p in
                        LineMark(x:.value("Time",p.time),y:.value(title(key),p.value),series:.value("Host",line.id))
                            .foregroundStyle(by:.value("Host",model.name(line.source)))
                    }
                }.frame(height:166).chartXScale(domain:stamp.addingTimeInterval(-Double(span.rawValue))...stamp)
                ForEach(lines) { line in
                    let t = Trend(points:line.points)
                    HStack {
                        Text(model.name(line.source))
                        Spacer()
                        Text((key=="online" ? "Successful probes  " : "Mean  ")+fmt(key,t.mean))
                        if key != "online",let peak=t.peak {
                            Text("Peak  "+fmt(key,peak.peak)+"  ·  "+peak.time.formatted(date:.abbreviated,time:.shortened))
                        }
                    }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }.task(id:key+span.label+String(model.demo)) {
            lines = []
            while !Task.isCancelled {
                let end = Date()
                let range = end.addingTimeInterval(-Double(span.rawValue))...end
                var result = [Track]()
                for n in model.config.cluster {
                    if Task.isCancelled { return }
                    if let points = try? await model.history?.series(n.id,key,range), !points.isEmpty {
                        result.append(Track(source:n.id,key:key,points:points))
                    }
                }
                if Task.isCancelled { return }
                lines = result
                stamp = end
                try? await Task.sleep(for:.seconds(max(15,model.config.remote)))
            }
        }
    }
}
