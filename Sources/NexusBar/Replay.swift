import SwiftUI
struct Track: Identifiable, Sendable {
    var source:String
    var key:String
    var points:[Point]
    var id:String { source+"|"+key }
    func at(_ time:Date) -> Point? {
        guard let p = points.last(where:{ $0.time.timeIntervalSince(time)<=0.00001 }) else { return nil }
        let step = points.count>1 ? (points.last!.time.timeIntervalSince(points[0].time)/Double(points.count-1)) : 30
        return time.timeIntervalSince(p.time)<=max(30,step*2.5) ? p : nil
    }
    func spike(_ start:Date) -> String? {
        let previous = points.filter { $0.time.timeIntervalSince(start)<(-0.00001) }
        let after = points.filter { abs($0.time.timeIntervalSince(start))<=90 }
        guard previous.count>=3,let baseline=Trend(points:previous).mean,let peak=Trend(points:after).peak,
              peak.peak>baseline*1.3, peak.peak-baseline>max(0.5,["cpu","ram","temp"].contains(key) ? 5 : 0) else { return nil }
        return fmt(key,baseline)+" → "+fmt(key,peak.peak)+" at "+peak.time.formatted(date:.omitted,time:.standard)
    }
}
@MainActor struct Replay: View {
    @ObservedObject var model:Model
    let incident:Incident
    @State private var tracks = [Track]()
    @State private var window:ClosedRange<Date>
    @State private var position:Double = 0
    @State private var playing = false
    init(model:Model,incident:Incident) {
        self.model = model
        self.incident = incident
        _window = State(initialValue:incident.window)
    }
    var length:Double { max(1,window.upperBound.timeIntervalSince(window.lowerBound)) }
    var date:Date { window.lowerBound.addingTimeInterval(position) }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Button { playing.toggle() } label:{ Image(systemName:playing ? "pause.fill" : "play.fill") }.accessibilityLabel(playing ? "Pause" : "Play")
                Slider(value:$position,in:0...length).accessibilityLabel("Incident time")
                Text(date.formatted(date:.omitted,time:.standard)).font(.caption.monospacedDigit())
            }
            ForEach(tracks) { track in
                HStack {
                    Text(model.name(track.source)+" · "+title(track.key)).lineLimit(1).frame(width:138,alignment:.leading)
                    Canvas { ctx,size in
                        let maximum = max(1,track.points.map(\.peak).max() ?? 0)
                        @MainActor func x(_ t:Date) -> Double { t.timeIntervalSince(window.lowerBound)/length*size.width }
                        var p=Path()
                        for (index,v) in track.points.enumerated() {
                            let a = CGPoint(x:x(v.time),y:size.height*(1-v.value/maximum))
                            if index==0 { p.move(to:a) } else { p.addLine(to:a) }
                        }
                        ctx.stroke(p,with:.color(metricColor(track.key)),lineWidth:1.3)
                        for t in [incident.start,incident.end,date].compactMap({ $0 }) {
                            let rect = CGRect(x:x(t),y:0,width:1.5,height:size.height)
                            ctx.fill(Path(rect),with:.color(t==date ? .primary : .orange.opacity(0.55)))
                        }
                    }.frame(height:30)
                    Text(fmt(track.key,track.at(date)?.value)).monospacedDigit().frame(width:80,alignment:.trailing)
                }
            }
            Text("Coincident peaks · ±90 seconds around detection").fontWeight(.semibold)
            ForEach(tracks) { t in
                if let finding = t.spike(incident.start) { Text(model.name(t.source)+" · "+title(t.key)+"   "+finding) }
            }
            Text("Compared with the preceding five-minute mean. Shared timing alone cannot establish a cause.").foregroundStyle(.secondary)
        }.font(.caption).padding(.vertical,8)
        .task(id:incident.id) {
            window = incident.window
            position = min(300,length)
            var targets = [("MacBook","cpu"),("MacBook","ram"),("MacBook","down"),("Kubernetes","failed"),("Kubernetes","restarts")]
            for n in model.config.nodes { targets += [(n.id,"cpu"),(n.id,"temp"),("net/"+n.id,"rtt")] }
            for e in model.config.endpoints { targets += [(e.id,"queue"),(e.id,"response"),(e.id,"online")] }
            for key in (model.samples["Kubernetes"]?.m.keys.sorted() ?? []).filter({ $0.hasPrefix("pod/") }).prefix(6) { targets.append(("Kubernetes",key)) }
            let primary = ["inference":"online","disconnect":"online","restart":"restarts","pods":"crash"][incident.rule] ?? incident.rule
            targets.insert((incident.source,primary),at:0)
            var result = [Track]()
            for (source,key) in targets where !result.contains(where:{ $0.source==source && $0.key==key }) {
                if Task.isCancelled { return }
                if let points=try? await model.history?.series(source,key,window), !points.isEmpty {
                    result.append(Track(source:source,key:key,points:points))
                }
            }
            tracks = result
        }
        .task(id:playing) {
            if playing && position>=length { position=0 }
            while playing && !Task.isCancelled {
                try? await Task.sleep(for:.milliseconds(100))
                if Task.isCancelled { break }
                position = min(length,position+max(1,length/600))
                if position>=length { playing=false }
            }
        }
    }
}
