import AppKit
import SwiftUI
import AlienCore

final class OverlayController {
    unowned let model:Model
    private var queue:[Ping]=[]
    private var cards:[UUID:(panel:NSPanel,anchor:CGPoint,ping:Ping,slot:Int)]=[:]
    let voice = BannerVoice()
    private var placement = BubblePlacement()
    private var stopping=false
    init(model:Model) { self.model=model }
    func enqueue(_ ping:Ping) {
        stopping=false
        Diagnostics.shared.event("overlay_queued",["app":ping.source.rawValue,"preview":ping.preview])
        if queue.count >= 6 { queue.removeFirst();Diagnostics.shared.event("queue_oldest_dropped") }
        queue.append(ping);presentAvailable()
    }
    private func presentAvailable() {
        guard !stopping,let screen=NSScreen.main ?? NSScreen.screens.first else { return }
        let bounds=screen.visibleFrame.insetBy(dx:16,dy:16)
        let capacity=max(1,min(3,Int(bounds.height/198)))
        while !queue.isEmpty && cards.count < capacity {
            let occupied=Set(cards.values.map(\.slot));guard let slot=(0..<capacity).first(where:{!occupied.contains($0)}) else { return }
            let width=min(CGFloat(452),bounds.width),height=min(CGFloat(198),bounds.height)
            let x=model.corner == .topLeft || model.corner == .bottomLeft ? bounds.minX : bounds.maxX-width
            let bottom=model.corner == .bottomLeft || model.corner == .bottomRight
            let y=bottom ? bounds.minY+CGFloat(slot)*height : bounds.maxY-height-CGFloat(slot)*height
            let frame: CGRect
            if model.corner == .random {
                guard let available = placement.next(in: bounds, size: CGSize(width: width, height: height),
                                                     avoiding: cards.values.map { $0.panel.frame }) else { return }
                frame = available
            } else {
                frame = CGRect(x:x,y:y,width:width,height:height)
            }
            let ping=queue.removeFirst(),id=UUID()
            let anchor=CGPoint(x:frame.minX+32,y:frame.minY+38)
            let panel=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=false;panel.level = .floating
            panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.transient];panel.hidesOnDeactivate=false
            let dismiss:()->Void = { [weak self] in self?.dismiss(id) }
            panel.contentView=NSHostingView(rootView:VoiceBannerView(id:id,voice:voice,ping:ping,color:model.color(ping.source),hideText:model.hideText,open:{[weak self] in self?.model.openPing(ping);dismiss()},dismiss:dismiss))
            cards[id]=(panel,anchor,ping,slot);panel.orderFrontRegardless()
            voice.stop()
            if model.voiceOpen, cards.count == 1, (!ping.preview || ping.voiceTestEntry != nil), ping.actionLabel != "Open tray",
               ping.inboxIDs.count == 1, let entry = ping.voiceTestEntry ?? model.attention.inbox.entries.first(where: { ping.inboxIDs.contains($0.id) }),
               entry.chatURL != nil {
                voice.status = { [weak self] message in self?.model.status = message }
                voice.listen(to: id) { [weak self] in
                    guard let self, self.cards[id] != nil, self.cards.count == 1,
                          self.model.enabled, self.model.voiceOpen, (ping.voiceTestEntry != nil || !self.model.attention.isQuiet) else { return }
                    self.model.attention.open(entry, focusComposer: true)
                    self.dismiss(id)
                }
            }
            let preference=model.attention.preference(ping.source)
            let name=preference.character
            Diagnostics.shared.event("overlay_displayed",["app":ping.source.rawValue,"preview":ping.preview,"character":name,"slot":slot,"randomPerimeter":true,"cardStyle":"speech_bubble"])
            Diagnostics.shared.event("message_presented",["app":ping.source.rawValue,"preview":ping.preview])
            MascotDirector.shared.holdDuration=model.duration
            MascotDirector.shared.summon(named:name,at:anchor,styles:preference.styles,edges:preference.edges,calm:preference.calm) { [weak self] in self?.finish(id) }
            MascotDirector.shared.setHoverRect(frame,at:anchor)
        }
    }
    private func dismiss(_ id:UUID) {
        if voice.banner == id { voice.stop() }
        guard let card=cards[id] else { return }
        MascotDirector.shared.dismiss(at:card.anchor)
        NSAnimationContext.runAnimationGroup { context in context.duration=0.16;card.panel.animator().alphaValue=0 }
    }
    private func finish(_ id:UUID) {
        if voice.banner == id { voice.stop() }
        guard let card=cards.removeValue(forKey:id) else { return }
        card.panel.orderOut(nil)
        Diagnostics.shared.event("overlay_finished",["app":card.ping.source.rawValue,"preview":card.ping.preview])
        presentAvailable()
    }
    func removeReadNotifications(_ ids:Set<UUID>) {
        queue=queue.compactMap { original in
            guard !original.inboxIDs.isEmpty else { return original }
            var ping=original;ping.inboxIDs.subtract(ids)
            return ping.inboxIDs.isEmpty ? nil:ping
        }
        for (id,card) in Array(cards) where !card.ping.inboxIDs.isEmpty {
            var ping=card.ping;ping.inboxIDs.subtract(ids)
            cards[id]=(card.panel,card.anchor,ping,card.slot)
            if ping.inboxIDs.isEmpty { dismiss(id) }
        }
    }
    func stop() {
        voice.stop()
        stopping=true;queue.removeAll();MascotDirector.shared.stop()
        let old=cards;cards.removeAll();for card in old.values { card.panel.orderOut(nil) }
    }
}

private struct VoiceBannerView: View {
    let id: UUID
    @ObservedObject var voice: BannerVoice
    let ping: Ping
    let color: Color
    let hideText: Bool
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        var displayed = ping
        if voice.listeningBanner == id { displayed.actionLabel = "Say “open”" }
        return PingView(ping: displayed, color: color, hideText: hideText, open: open, dismiss: dismiss)
    }
}
