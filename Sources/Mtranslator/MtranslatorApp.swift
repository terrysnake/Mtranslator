import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MtranslatorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var studio = Studio()

    var body: some Scene {
        Window("译声 · Mtranslator", id: "studio") {
            Workspace(studio: studio)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 926, height: 672)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { studio.showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("翻译") {
                Button(studio.buttonText) { studio.toggle() }
                    .disabled(studio.showSettings)
                Button(studio.showOverlay ? "收起悬浮字幕" : "显示悬浮字幕") {
                    studio.showOverlay.toggle()
                }
                Divider()
                Button("复制双语字幕") { studio.copy(studio.captions.bilingual) }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(studio.captions.isEmpty)
                Button("导出双语文本…") { studio.export(studio.captions.bilingual, name: "双语", ext: "txt") }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(studio.captions.isEmpty)
            }
        }
    }
}
