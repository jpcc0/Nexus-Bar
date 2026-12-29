import AppKit

@main struct Icon {
    @MainActor static func main() throws {
        let directory = URL(fileURLWithPath:".build/NexusBar.iconset")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var chunks = Data()
        func length(_ n:Int) -> Data { withUnsafeBytes(of:UInt32(n).bigEndian) { Data($0) } }
        var codes = ["icp4","ic11","icp5","ic12","ic07","ic13","ic08","ic14","ic09","ic10"]
        for size in [16,32,128,256,512] {
            for scale in 1...2 {
                let n = size*scale
                guard let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
                      let c = NSGraphicsContext(bitmapImageRep:rep)?.cgContext else { continue }
                c.scaleBy(x:Double(n)/1024,y:Double(n)/1024)
                let tile = CGPath(roundedRect:CGRect(x:86,y:86,width:852,height:852),cornerWidth:196,cornerHeight:196,transform:nil)
                c.addPath(tile)
                c.setFillColor(CGColor(red:0.095,green:0.11,blue:0.14,alpha:1))
                c.fillPath()
                c.addPath(tile)
                c.setStrokeColor(CGColor(gray:0.38,alpha:1))
                c.setLineWidth(8)
                c.strokePath()
                c.setLineCap(.round)
                c.setLineJoin(.round)
                c.setStrokeColor(CGColor(red:1,green:0.51,blue:0.14,alpha:1))
                c.setLineWidth(68)
                c.addLines(between:[CGPoint(x:189,y:510),CGPoint(x:313,y:510),CGPoint(x:356,y:750),CGPoint(x:662,y:274),CGPoint(x:711,y:510),CGPoint(x:835,y:510)])
                c.strokePath()
                c.setFillColor(CGColor(red:0.26,green:0.84,blue:0.89,alpha:1))
                c.fillEllipse(in:CGRect(x:604,y:620,width:124,height:124))
                c.fillEllipse(in:CGRect(x:296,y:280,width:124,height:124))
                let file = "icon_\(size)x\(size)"+(scale==2 ? "@2x" : "")+".png"
                guard let png = rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
                try png.write(to:directory.appendingPathComponent(file))
                chunks.append(contentsOf:codes.removeFirst().utf8)
                chunks.append(length(png.count+8))
                chunks.append(png)
            }
        }
        let icon = Data("icns".utf8)+length(chunks.count+8)+chunks
        try icon.write(to:URL(fileURLWithPath:"Resources/NexusBar.icns"))
    }
}
