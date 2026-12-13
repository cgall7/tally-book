import SwiftUI
import AppKit

@main struct TallyBookApplication:App {
    @NSApplicationDelegateAdaptor(TallyBookDelegate.self) var delegate
    @StateObject private var model=AppModel()
    @AppStorage("tallybook.appearance") private var appearance = AppAppearance.system
    var body:some Scene {
        WindowGroup {
            RootView().environmentObject(model)
                .frame(minWidth:1000,minHeight:700)
                .sheet(isPresented:$model.showingImport){ImportWizard().environmentObject(model)}
                .onAppear{NSApp.setActivationPolicy(.regular);NSApp.activate(ignoringOtherApps:true)}
                .onChange(of: appearance, initial: true) { _, value in
                    // App-wide appearance covers SwiftUI sheets and native file panels.
                    // nil restores live inheritance from the macOS system setting.
                    NSApp.appearance = value.nativeAppearance
                }
        }
        .defaultSize(width:1440,height:900)
        .windowStyle(.hiddenTitleBar)
        .commands{
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.selectedPage = "Settings" }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing:.newItem){Button("New environment…"){model.showingNewEnvironment=true}.keyboardShortcut("n",modifiers:[.command,.shift]);Button("Import statements…"){model.showingImport=true}.keyboardShortcut("i").disabled(!model.hasActiveAccounts)}
            CommandGroup(after:.undoRedo){Button(model.undoTitle){model.undoLastChange()}.keyboardShortcut("z").disabled(!model.canUndoFinancialChange)}
            CommandMenu("Vault"){Button("Lock environment"){model.lockCurrent()}.keyboardShortcut("l",modifiers:[.command,.shift]);Button("Lock all environments"){model.lockAll()};Button("Back up environment…"){model.backup()}.disabled(model.state==nil);Button("Restore backup…"){model.restore()}}
        }
    }
}
final class TallyBookDelegate:NSObject,NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Read the bundled artwork directly rather than a stale Launch Services icon.
        if let url = Bundle.main.url(forResource: "TallyBook", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) { NSApp.applicationIconImage = icon }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{false}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{if !flag{sender.windows.first?.makeKeyAndOrderFront(nil)};return true}
}
