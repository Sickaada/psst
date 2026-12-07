import AppKit
import SwiftUI
import Combine
import AlienCore

/// A nonactivating accessory; decorative space never owns the mouse.
final class VineController {
    let state:VineState
    private var presenting=true
    private let model:Model
    private final class Surface {
        let panel:NSPanel
        var targets:[VineHitTarget]=[]
        var position:CGFloat = 0.5
        var positionKey = ""
        var pointerDown: (y:CGFloat, origin:CGFloat)?
        var dragging = false
        init(_ panel:NSPanel) { self.panel=panel }
    }
    private var surfaces:[CGDirectDisplayID:Surface]=[:]
    private var subscriptions=Set<AnyCancellable>()
    private var timer:Timer?
    private var globalMouse:Any?
    private var localMouse:Any?
    private var lastLayout=""
    private var wasQuiet=false
    private var previousCount=0
    private var closeDeadline:TimeInterval?
    private let now:()->TimeInterval
    init(model:Model,state:VineState=VineState(),now:@escaping ()->TimeInterval={ ProcessInfo.processInfo.systemUptime }) { self.model=model;self.state=state;self.now=now }
    func start(present:Bool=true) {
        presenting=present
        for publisher in [state.objectWillChange.eraseToAnyPublisher(),model.attention.objectWillChange.eraseToAnyPublisher()] {
            publisher.receive(on:DispatchQueue.main).sink { [weak self] in self?.layout() }.store(in:&subscriptions)
        }
        NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification).receive(on:DispatchQueue.main).sink { [weak self] _ in self?.layout() }.store(in:&subscriptions)
        globalMouse=NSEvent.addGlobalMonitorForEvents(matching:[.mouseMoved,.leftMouseDragged,.rightMouseDragged]) { [weak self] _ in self?.updateMouse() }
        localMouse=NSEvent.addLocalMonitorForEvents(matching:[.mouseMoved,.leftMouseDown,.leftMouseDragged,.leftMouseUp,.scrollWheel]) { [weak self] event in
            guard let self else { return event }
            if self.handleCompactGesture(event) { return nil }
            self.updateMouse()
            return event
        }
        timer=Timer.scheduledTimer(withTimeInterval:0.2,repeats:true) { [weak self] _ in self?.layout();self?.updateMouse() }
        layout()
    }
    private func makeSurface(for id:CGDirectDisplayID) -> Surface {
        let p=NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.isOpaque=false;p.backgroundColor = .clear;p.hasShadow=false;p.level = .floating
        p.hidesOnDeactivate=false;p.isReleasedWhenClosed=false;p.becomesKeyOnlyIfNeeded=true
        p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        p.isMovable=false;p.acceptsMouseMovedEvents=true;p.ignoresMouseEvents=true
        let surface=Surface(p)
        if let uuid=CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
            surface.positionKey = "vineHeight." + (CFUUIDCreateString(nil,uuid) as String)
            surface.position = min(1,max(0,state.defaults.object(forKey:surface.positionKey) as? Double ?? 0.5))
        }
        let host=NSHostingView(rootView:VineView(attention:model.attention,model:model,state:state,targetsChanged:{ [weak self, weak surface] frames in
            surface?.targets=frames
            self?.updateMouse()
        }))
        host.sizingOptions=[]
        p.contentView=host
        return surface
    }
    func open() {
        state.enabled=true;state.expanded=true;state.manuallyExpanded=true
        closeDeadline=now()+20
    }
    func hide() { state.enabled=false;state.manuallyExpanded=false;closeDeadline=nil }
    func revealArrival() { if state.enabled && !model.attention.isQuiet { open() } }
    func stop() {
        timer?.invalidate();timer=nil;subscriptions.removeAll()
        if let globalMouse { NSEvent.removeMonitor(globalMouse) };globalMouse=nil
        if let localMouse { NSEvent.removeMonitor(localMouse) };localMouse=nil
        for surface in surfaces.values { surface.panel.orderOut(nil) };surfaces.removeAll()
    }
    private func layout() {
        let screens=NSScreen.screens
        let ids=screens.map { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0 }
        for id in Set(surfaces.keys).subtracting(ids) { surfaces.removeValue(forKey:id)?.panel.orderOut(nil) }
        guard state.enabled else { for surface in surfaces.values { surface.panel.orderOut(nil) };return }
        let count=VineSummary.previewable(model.attention.inbox.entries).count
        let quiet=model.attention.isQuiet
        if (quiet && !wasQuiet) || (count==0 && previousCount>0) { state.manuallyExpanded=false }
        wasQuiet=quiet;previousCount=count
        var expanded=state.visible(hasItems:count>0,quiet:model.attention.isQuiet)
        if expanded {
            if closeDeadline == nil { closeDeadline=now()+20 }
            if presenting && surfaces.values.contains(where:{ $0.panel.isVisible && $0.panel.frame.contains(NSEvent.mouseLocation) }) { closeDeadline=now()+20 }
            if let deadline=closeDeadline, now()>=deadline {
                state.manuallyExpanded=false;state.expanded=false;expanded=false
            }
        } else { closeDeadline=nil }
        for (screen,id) in zip(screens,ids) {
            let surface=surfaces[id] ?? makeSurface(for:id)
            surfaces[id]=surface
            place(surface, on:screen, expanded:expanded)
        }
        let key="\(expanded)-\(count)-\(ids)"
        if key != lastLayout {
            lastLayout=key
            Diagnostics.shared.event("vine_layout",["expanded":expanded,"unread":count,"displays":surfaces.count,"quiet":quiet])
        }
    }
    private func place(_ surface:Surface,on screen:NSScreen,expanded:Bool) {
        let panel=surface.panel
        let area=screen.visibleFrame
        let height=expanded ? area.height-24 : 116
        let width:CGFloat=expanded ? min(424,area.width-4) : 76
        let rect=NSRect(x:area.minX+4,y:area.minY+(area.height-height)*(expanded ? 0.5 : surface.position),width:width,height:height)
        if panel.frame != rect { panel.setFrame(rect,display:true) }
        if presenting && !panel.isVisible {
            panel.alphaValue=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1:0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0:0.28
                panel.animator().alphaValue=1
            }
        }
    }
    func handleCompactGesture(_ event:NSEvent) -> Bool {
        if event.type == .leftMouseDown {
            guard let surface=surfaces.values.first(where:{ $0.panel === event.window }),
                  surface.panel.frame.width == 76 else { return false }
            let panel=surface.panel
            let topPoint=CGPoint(x:event.locationInWindow.x,y:panel.frame.height-event.locationInWindow.y)
            guard visibleTargets(surface).contains(where:{ $0.contains(topPoint) }) else { return false }
            surface.pointerDown=(panel.convertPoint(toScreen:event.locationInWindow).y,panel.frame.minY)
            surface.dragging=false
            return true
        }
        guard event.type == .leftMouseDragged || event.type == .leftMouseUp,
              let surface=surfaces.values.first(where:{ $0.pointerDown != nil }),
              let down=surface.pointerDown else { return false }
        let mouse=event.window?.convertPoint(toScreen:event.locationInWindow) ?? NSEvent.mouseLocation
        let dy=mouse.y-down.y
        if abs(dy)>=4 { surface.dragging=true }
        if surface.dragging, let screen=surface.panel.screen {
            let area=screen.visibleFrame
            surface.position=min(1,max(0,(down.origin+dy-area.minY)/max(1,area.height-116)))
            place(surface,on:screen,expanded:false)
        }
        if event.type == .leftMouseUp {
            surface.pointerDown=nil
            if surface.dragging {
                if !surface.positionKey.isEmpty { state.defaults.set(surface.position,forKey:surface.positionKey) }
            } else if surface.panel.frame.contains(mouse) { open() }
            surface.dragging=false
            updateMouse(surface)
        }
        return true
    }

    func renderOffscreenForVerification() {
        guard !presenting else { return }
        for surface in surfaces.values {
            guard let host=surface.panel.contentView else { continue }
            host.layoutSubtreeIfNeeded()
            if let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) { host.cacheDisplay(in:host.bounds,to:bitmap) }
        }
    }
    var displayFrames:[CGRect] { surfaces.values.map { $0.panel.frame } }
    var layoutEvidence:(frame:CGRect,targets:[CGRect]) {
        guard let screen=NSScreen.screens.first, let surface=surfaces.values.first(where:{screen.frame.contains($0.panel.frame.origin)}) else { return (.zero,[]) }
        return (surface.panel.frame,visibleTargets(surface))
    }
    private func visibleTargets(_ surface:Surface)->[CGRect] {
        let panel=surface.panel
        let bounds=CGRect(origin:.zero,size:panel.frame.size)
        // Expanded header is 56pt and footer is 44pt; rows must stay inside the scroll viewport.
        let viewport=CGRect(x:0,y:56,width:bounds.width,height:max(0,bounds.height-100))
        return surface.targets.map { $0.rect.intersection($0.scrolled ? viewport : bounds) }.filter{!$0.isNull && !$0.isEmpty}
    }
    private func updateMouse() {
        for surface in surfaces.values { updateMouse(surface) }
    }
    private func updateMouse(_ surface:Surface) {
        let panel=surface.panel
        let mouse=NSEvent.mouseLocation
        let point=CGPoint(x:mouse.x-panel.frame.minX,y:panel.frame.maxY-mouse.y)
        let bounds=CGRect(origin:.zero,size:panel.frame.size)
        let interactive=state.enabled && panel.isVisible && bounds.contains(point) && visibleTargets(surface).contains { $0.contains(point) }
        panel.ignoresMouseEvents = surface.pointerDown == nil && !interactive
    }
}
