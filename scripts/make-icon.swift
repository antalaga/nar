// Draws Nar's logo from Sources/NarApp/NarArtwork.swift and writes Resources/NarIcon.icns and the
// pictures in Resources/Brand. Run from the repository root:
// swiftc -swift-version 5 -parse-as-library scripts/make-icon.swift Sources/NarApp/NarArtwork.swift -o .build/make-icon && .build/make-icon
import AppKit

@main struct MakeNarIcon {
    static func png(_ pixels:Int,_ draw:(NSRect)->Void)->Data {
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!.retagging(with:.sRGB)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
        draw(NSRect(x:0,y:0,width:pixels,height:pixels));NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using:.png,properties:[:])!
    }
    static func main() throws {
        let resources=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Resources"),brand=resources.appendingPathComponent("Brand")
        let iconset=FileManager.default.temporaryDirectory.appendingPathComponent("NarIcon-\(UUID().uuidString).iconset")
        try FileManager.default.createDirectory(at:iconset,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:iconset) }
        for size in [16,32,128,256,512] { for factor in [1,2] {
            try png(size*factor) { NarArtwork.drawIcon(in:$0) }.write(to:iconset.appendingPathComponent("icon_\(size)x\(size)\(factor == 2 ? "@2x":"").png"))
        } }
        try png(1024) { NarArtwork.drawIcon(in:$0) }.write(to:brand.appendingPathComponent("NarIcon.png"))
        try png(1024) { NarArtwork.draw(in:$0) }.write(to:brand.appendingPathComponent("NarMark.png"))
        let task=Process();task.executableURL=URL(fileURLWithPath:"/usr/bin/iconutil")
        task.arguments=["-c","icns",iconset.path,"-o",resources.appendingPathComponent("NarIcon.icns").path]
        try task.run();task.waitUntilExit()
        print(task.terminationStatus == 0 ? "Wrote Resources/NarIcon.icns":"iconutil failed")
    }
}
