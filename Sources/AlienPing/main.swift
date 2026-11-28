import AppKit
import SwiftUI
import ApplicationServices
import AlienCore

final class Delegate: NSObject, NSApplicationDelegate {
    let model = Model()
    var status: NSStatusItem!
    var window: NSWindow?
    var mascotStage: MascotStageController?
    var vine:VineController?
    var vineMenuItem:NSMenuItem?
    var inboxWindow:NSWindow?
    var unreadItem:NSMenuItem?
    var terminationSignal: DispatchSourceSignal?
    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Psst")
        let menu=NSMenu()
        let trayItem=NSMenuItem(title:"Notification tray",action:#selector(showInbox),keyEquivalent:"i");trayItem.target=self;unreadItem=trayItem;menu.addItem(trayItem)
        let quietItem=NSMenuItem(title:"Toggle quiet mode",action:#selector(toggleQuiet),keyEquivalent:"d");quietItem.target=self;menu.addItem(quietItem)
        let vineItem=NSMenuItem(title:"Open notification vine",action:#selector(openVine),keyEquivalent:"v");vineItem.target=self;vineMenuItem=vineItem;menu.addItem(vineItem)
        for (title,action) in [("Hide notification vine",#selector(hideVine)),("Vine only for 30 minutes",#selector(pauseBubbles))] {
            let item=NSMenuItem(title:title,action:action,keyEquivalent:"");item.target=self;menu.addItem(item)
        }
        menu.addItem(.separator())
        let stageItem=NSMenuItem(title:"Mascot Stage",action:#selector(showMascotStage),keyEquivalent:"m");stageItem.target=self
        menu.addItem(stageItem)
        let settingsItem=NSMenuItem(title:"Psst Settings",action:#selector(showSettings),keyEquivalent:",");settingsItem.target=self
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem(title:"Quit Psst",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q"))
        status.menu=menu
        status.button?.target = self; status.button?.action = #selector(showSettings)
        signal(SIGTERM, SIG_IGN)
        terminationSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminationSignal?.setEventHandler { NSApp.terminate(nil) }
        terminationSignal?.resume()
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(showMascotStage),name:NSNotification.Name("local.alienping.showMascotStage"),object:nil)
        _ = SpriteLibrary.shared
        model.attention.showInbox = { [weak self] in self?.showInbox() }
        model.attention.onCountChanged = { [weak self] count in
            self?.unreadItem?.title = count == 0 ? "Notification tray" : "Notification tray (\(count) unread)"
            self?.status.length = count == 0 ? NSStatusItem.squareLength : NSStatusItem.variableLength
            self?.status.button?.title = count == 0 ? "" : " \(count)"
        }
        model.attention.start()
        vine=VineController(model:model);vine?.start()
        model.attention.onVineArrival = { [weak self] in self?.vine?.revealArrival() }
        model.monitor.start()
        if CommandLine.arguments.contains("-mascotPreview") { showMascotStage() }
        else if !CommandLine.arguments.contains("--login-item") && !CommandLine.arguments.contains("--background") { showSettings() }
        if let index = CommandLine.arguments.firstIndex(of: "--voice-test-chat"),
           CommandLine.arguments.indices.contains(index + 1),
           let chat = UUID(uuidString: CommandLine.arguments[index + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                var entry = self.model.attention.inbox.entries.first { $0.source == .codex && $0.chatID == chat }
                    ?? InboxEntry(source: .codex, title: "Psst", body: "")
                entry.chatID = chat
                var ping = Ping(source: .codex, title: "Voice test", body: "Say “open” to return to this chat.")
                ping.inboxIDs = [entry.id]
                ping.preview = true
                ping.voiceTestEntry = entry
                ping.openNotification = { self.model.attention.open(entry, focusComposer: true) }
                self.model.overlay.enqueue(ping)
            }
        }
        if CommandLine.arguments.contains("--preview-all") {
            DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                self.model.preview(.claude)
                self.model.preview(.codex)
            }
        }
        if CommandLine.arguments.contains("--preview") {
            DispatchQueue.main.asyncAfter(deadline: .now()+1) { self.model.preview() }
        }
    }
    @objc func openVine() { vine?.open() }
    @objc func hideVine() { vine?.hide() }
    @objc func pauseBubbles() { model.attention.pauseBubbles() }
    @objc func toggleQuiet() { model.attention.quietMode = model.attention.quietMode == "Quiet" ? "Automatic" : "Quiet" }
    @objc func showInbox() {
        if inboxWindow == nil {
            let w=NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:680),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
            w.title="Psst · Your notifications";w.isReleasedWhenClosed=false;w.minSize=NSSize(width:560,height:580)
            w.contentView=NSHostingView(rootView:AttentionView(attention:model.attention,model:model));w.center();inboxWindow=w
        }
        inboxWindow?.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    @objc func showMascotStage() {
        if mascotStage == nil { mascotStage=MascotStageController() }
        mascotStage?.present()
        NSApp.activate(ignoringOtherApps:true)
    }
    @objc func showSettings() {
        model.refreshApplications()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 720), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Psst"; w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(model: model))
            w.center(); window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showSettings(); return true }
    func applicationWillTerminate(_ notification: Notification) { vine?.stop();model.monitor.stop();model.attention.stop() }
}
if CommandLine.arguments.contains("--codex-stop") {
    do { try CodexHook.run();exit(0) } catch { exit(1) }
}
let app = NSApplication.shared
if let index=CommandLine.arguments.firstIndex(of:"--render-vine-motion"),CommandLine.arguments.count>index+1 {
    do { try MainActor.assumeIsolated { try VineMotionPreview.render(to:URL(fileURLWithPath:CommandLine.arguments[index+1])) };exit(0) }
    catch { fputs("Motion render failed: \(error)\n",stderr);exit(1) }
}
if CommandLine.arguments.contains("--verify-vine") {
    do { try VineVerification.run();exit(0) }
    catch { fputs("Vine verification failed: \(error.localizedDescription)\n",stderr);exit(1) }
}
if let index=CommandLine.arguments.firstIndex(of:"--render-readme"),CommandLine.arguments.count>index+1 {
    do { try MainActor.assumeIsolated { try ReadmePreview.render(to:URL(fileURLWithPath:CommandLine.arguments[index+1])) };exit(0) }
    catch { fputs("Render failed: \(error)\n",stderr);exit(1) }
}
if CommandLine.arguments.contains("--diagnostics") {
    // Report the running app's state, not this CLI process's TCC attribution.
    let state = Diagnostics.shared.stateURL
    if let data = try? Data(contentsOf: state), let text = String(data: data, encoding: .utf8) { print(text) }
    else { print("No runtime status yet. Open Psst.app first.") }
    print("Diagnostic log: \(Diagnostics.shared.logURL.path)")
    exit(0)
}
if let index=CommandLine.arguments.firstIndex(of:"--render-mascots") {
    let defaultPath=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/MascotPreview").path
    let path=CommandLine.arguments.count > index+1 ? CommandLine.arguments[index+1] : defaultPath
    do { try MascotMovie.renderAll(to:URL(fileURLWithPath:path));exit(0) }
    catch { fputs("Mascot export failed: \(error.localizedDescription)\n",stderr);exit(1) }
}
if CommandLine.arguments.contains("--show-mascot-stage") {
    DistributedNotificationCenter.default().postNotificationName(NSNotification.Name("local.alienping.showMascotStage"),object:nil,userInfo:nil,deliverImmediately:true)
    exit(0)
}
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
