import SwiftUI
import AppKit
import AVFoundation
import CoreImage
import NarCore

/// The video picture as a plain player layer. A layer keeps playing under any layout, and it can
/// turn and flip the picture itself, so SwiftUI never has to transform the native view.
struct VideoLayerView:NSViewRepresentable {
    let player:AVPlayer
    var rotation=0
    var flip=false
    var onTime:(Double)->Void = {_ in}
    var onPlayback:(Bool)->Void = {_ in}
    /// The player's zoom and pan (the editors leave it at none).
    var zoom=ZoomTransform()
    final class LayerView:NSView {
        let playerLayer=AVPlayerLayer()
        var zoom=ZoomTransform() { didSet { if oldValue != zoom { zoom.apply(to:layer,bounds:bounds) } } }
        var rotation=0 { didSet { if oldValue != rotation { needsLayout=true } } }
        var flip=false { didSet { if oldValue != flip { needsLayout=true } } }
        override init(frame:NSRect) {
            super.init(frame:frame)
            wantsLayer=true;layer=CALayer();layer?.backgroundColor=NSColor.black.cgColor;layer?.masksToBounds=true
            playerLayer.videoGravity = .resizeAspect;layer?.addSublayer(playerLayer)
        }
        required init?(coder:NSCoder) { fatalError() }
        override func hitTest(_ point:NSPoint)->NSView? { nil }
        override func layout() {
            super.layout()
            CATransaction.begin();CATransaction.setDisableActions(true)
            let turned=(rotation%180+180)%180 != 0
            playerLayer.bounds=turned ? CGRect(x:0,y:0,width:bounds.height,height:bounds.width):bounds
            playerLayer.position=CGPoint(x:bounds.midX,y:bounds.midY)
            // Flip first, then turn clockwise, as the export does.
            var transform=CATransform3DMakeRotation(-CGFloat(rotation) * .pi/180,0,0,1)
            if flip { transform=CATransform3DScale(transform,-1,1,1) }
            playerLayer.transform=transform
            CATransaction.commit()
            if zoom.scale != 1 || zoom.offset != .zero { var still=zoom;still.animated=false;still.apply(to:layer,bounds:bounds) }
        }
    }
    func makeCoordinator()->PlayerView.Coordinator { PlayerView.Coordinator() }
    func makeNSView(context:Context)->LayerView {
        let view=LayerView();view.setAccessibilityElement(false)
        view.playerLayer.player=player;view.rotation=rotation;view.flip=flip
        context.coordinator.observe(player,onTime:onTime,onPlayback:onPlayback);return view
    }
    func updateNSView(_ view:LayerView,context:Context) {
        if view.playerLayer.player !== player { view.playerLayer.player=player }
        view.rotation=rotation;view.flip=flip;view.zoom=zoom
        context.coordinator.observe(player,onTime:onTime,onPlayback:onPlayback)
    }
    static func dismantleNSView(_ view:LayerView,coordinator:PlayerView.Coordinator) { coordinator.stopObserving();view.playerLayer.player=nil }
}

struct LivePreviewKey:Equatable {
    var settings:VideoPreviewSettings
    var player:ObjectIdentifier?
    var processed:Bool
    var ready:Bool
}

