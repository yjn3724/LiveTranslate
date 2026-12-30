import AppKit
import SwiftUI
import Combine

@main struct LiveTranslate {
    @MainActor static func main() {
        let app=NSApplication.shared
        let delegate=MenuController()
        app.setActivationPolicy(.regular)
        app.delegate=delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class MenuController:NSObject,NSApplicationDelegate,NSWindowDelegate {
    private var window:NSWindow!
    private var captions:NSPanel!
    private var cropSheet:NSPanel?
    private let session=Session()
    private var bar:NSStatusItem!
    private var position:Int?
    private var placedOn:Int?
    private var displaySubscription:AnyCancellable?

    func applicationDidFinishLaunching(_ notification:Notification) {
        let appMenu=NSMenu()
        let top=appMenu.addItem(withTitle:"LiveTranslate",action:nil,keyEquivalent:"")
        let sub=NSMenu()
        sub.addItem(withTitle:"打开控制台",action:#selector(openWindow),keyEquivalent:"0").target=self
        sub.addItem(withTitle:"停止识别",action:#selector(stop),keyEquivalent:".").target=self
        sub.addItem(.separator())
        sub.addItem(withTitle:"隐藏 LiveTranslate",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        sub.addItem(withTitle:"退出 LiveTranslate",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        top.submenu=sub
        let edit=appMenu.addItem(withTitle:"编辑",action:nil,keyEquivalent:"")
        let clipboard=NSMenu(title:"编辑")
        clipboard.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        clipboard.addItem(withTitle:"全选",action:#selector(NSResponder.selectAll(_:)),keyEquivalent:"a")
        edit.submenu=clipboard
        NSApp.mainMenu=appMenu
        bar=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        bar.button?.image=NSImage(systemSymbolName:"captions.bubble",accessibilityDescription:"LiveTranslate")
        let menu=NSMenu()
        menu.addItem(withTitle:"打开 LiveTranslate",action:#selector(openWindow),keyEquivalent:"").target=self
        menu.addItem(.separator())
        for (i,opt) in ListeningMode.allCases.enumerated() {
            let item=menu.addItem(withTitle:opt.rawValue,action:#selector(mode(_:)),keyEquivalent:"")
            item.target=self;item.tag=i
        }
        menu.addItem(.separator())
        menu.addItem(withTitle:"停止采集",action:#selector(stop),keyEquivalent:"").target=self
        menu.addItem(withTitle:"退出",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"")
        bar.menu=menu
        let host=NSHostingController(rootView:MainView(s:session) { [weak self] image in
            self?.openCrop(image)
        })
        host.sizingOptions=[]
        let area=NSScreen.main?.visibleFrame.size ?? CGSize(width:1100,height:800)
        let initial=NSSize(width:668,height:min(680,area.height-42))
        window=NSWindow(contentRect:NSRect(origin:.zero,size:initial),
                        styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.contentViewController=host
        window.contentMinSize=NSSize(width:668,height:min(460,initial.height))
        window.setContentSize(initial)
        window.title="LiveTranslate"
        window.isReleasedWhenClosed=false
        window.titlebarAppearsTransparent=true
        window.backgroundColor=NSColor(calibratedRed:0.078,green:0.104,blue:0.156,alpha:1)
        window.appearance=NSAppearance(named:.darkAqua)
        window.delegate=self
        window.center()
        captions=NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        captions.isReleasedWhenClosed=false
        captions.isOpaque=false; captions.backgroundColor = .clear; captions.hasShadow=false
        captions.isMovableByWindowBackground=true;captions.level = .floating
        captions.hidesOnDeactivate=false
        captions.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        captions.contentView=NSHostingView(rootView:FloatingCaptions(s:session))
        captions.sharingType = .none
        session.onFocus={ [weak self] in self?.openWindow() }
        session.onOverlayChange={ [weak self] in self?.updateOverlay() }
        displaySubscription=NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in
            self?.position=nil;self?.updateOverlay()
        }
        openWindow()
    }
    private func openCrop(_ image:CGImage) {
        guard cropSheet == nil, session.active, session.mode != .voice else {return}
        let draft=CropDraft(image:image,crop:session.crop)
        let area=(window.screen ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width:1100,height:800)
        let size=NSSize(width:min(1120,area.width-44),height:min(760,area.height-86))
        let sheet=NSPanel(contentRect:NSRect(origin:.zero,size:size),
                          styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        let host=NSHostingController(rootView:CropEditor(draft:draft,latest:{ [weak self] in
            self?.session.preview
        },finish:{ [weak self,weak sheet] apply in
            guard let self,let sheet else {return}
            self.window.endSheet(sheet,returnCode:apply ? .OK : .cancel)
        }))
        host.sizingOptions=[]
        sheet.contentViewController=host
        sheet.contentMinSize=NSSize(width:min(675,size.width),height:min(345,size.height))
        sheet.setContentSize(size)
        sheet.appearance=NSAppearance(named:.darkAqua)
        sheet.isReleasedWhenClosed=false
        cropSheet=sheet
        captions.orderOut(nil)
        window.beginSheet(sheet) { [weak self] result in
            guard let self else {return}
            self.cropSheet=nil
            if result == .OK && self.session.active && self.session.mode != .voice {
                self.session.setCrop(draft.normalized)
            }
            self.updateOverlay()
        }
    }
    private func updateOverlay() {
        bar.button?.image=NSImage(systemSymbolName:session.active ? "captions.bubble.fill":"captions.bubble",accessibilityDescription:"LiveTranslate")
        if let sheet=cropSheet {
            if !session.active || session.mode == .voice {window.endSheet(sheet,returnCode:.cancel)}
            return
        }
        guard session.active, session.showOverlay, !session.japanese.isEmpty else {
            captions.orderOut(nil);return
        }
        captions.ignoresMouseEvents=session.passThrough
        if position != session.position || placedOn != session.screenIndex || captions.frame.width < 100 {
            let n=session.screenIndex-1
            let preferred=NSScreen.screens.indices.contains(n) ? NSScreen.screens[n] : (window.screen ?? NSScreen.main)
            let area=preferred?.visibleFrame ?? CGRect(x:0,y:0,width:1200,height:800)
            placedOn=session.screenIndex
            let width=min(area.width-32,1080)
            let height:CGFloat=220
            let y=session.position==0 ? area.maxY-height+32 : area.minY-32
            captions.setFrame(NSRect(x:area.midX-width/2,y:y,width:width,height:height),display:true)
            position=session.position
        }
        if !captions.isVisible {captions.orderFrontRegardless()}
    }
    func windowDidChangeScreen(_ note:Notification) {
        guard captions != nil,session.screenIndex==0 else {return}
        position=nil;updateOverlay()
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {sender.orderOut(nil);return false}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {openWindow();return true}
    func applicationWillTerminate(_ notification:Notification) {
        session.stop()
        NSStatusBar.system.removeStatusItem(bar)
    }
    @objc private func openWindow() {
        if window.isMiniaturized {window.deminiaturize(nil)}
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    @objc private func stop(){session.stop()}
    @objc private func mode(_ sender:NSMenuItem){session.changeMode(ListeningMode.allCases[sender.tag])}
}
