import SwiftUI
import AppKit

@main
struct BurnISOApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("BurnISO") {
            ContentView()
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About BurnISO") { AppDelegate.showAbout() }
            }
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) {
                Button("BurnISO Setup Guide…") {
                    NotificationCenter.default.post(name: .showWelcome, object: nil)
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched with `swift run` (no bundle); harmless inside the .app.
        // Writing into a pipe whose reader has quit must return EPIPE, not kill the app.
        signal(SIGPIPE, SIG_IGN)
        NSApp.setActivationPolicy(.regular)
        if Bundle.main.bundleIdentifier == nil, let icon = AppImages.mascot {
            NSApp.applicationIconImage = icon
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    static func showAbout() {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let credits = NSMutableAttributedString(
            string: "by AI Hack You\n",
            attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                         .foregroundColor: NSColor.labelColor, .paragraphStyle: centered])
        credits.append(NSAttributedString(
            string: "Bootable USB drives from Windows, Linux and other ISO images.",
            attributes: [.font: NSFont.systemFont(ofSize: 11),
                         .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: centered]))
        var options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationName: "BurnISO",
            .credits: credits
        ]
        if let logo = AppImages.logo { options[.applicationIcon] = logo }
        NSApp.orderFrontStandardAboutPanel(options: options)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Images shipped in Contents/Resources (copied there by build_app.sh).
/// Falls back to ./Resources so `swift run` from the project folder also shows them.
enum AppImages {
    static let mascot = load("Mascot")
    static let logo = load("Logo")

    private static func load(_ name: String) -> NSImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/\(name).png")
        return NSImage(contentsOf: local)
    }
}
