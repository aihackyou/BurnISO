import SwiftUI
import AppKit

extension Notification.Name {
    static let showWelcome = Notification.Name("BurnISO.showWelcome")
}

enum Welcome {
    private static let key = "welcomeShown.v1"
    static var shouldShowOnLaunch: Bool { !UserDefaults.standard.bool(forKey: key) }
    static func markShown() { UserDefaults.standard.set(true, forKey: key) }

    /// macOS runs apps opened straight from a downloaded DMG from a random read-only location
    /// ("App Translocation"). Full Disk Access is easier to set up once BurnISO is in Applications.
    static var isTranslocated: Bool {
        Bundle.main.bundlePath.contains("/AppTranslocation/") || Bundle.main.bundlePath.hasPrefix("/Volumes/")
    }

    static func relaunch() {
        let path = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}

struct WelcomeView: View {
    @ObservedObject var vm: BurnViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            if let logo = AppImages.mascot {
                Image(nsImage: logo).resizable().interpolation(.high).scaledToFit().frame(height: 110)
            }
            VStack(spacing: 4) {
                (Text("Welcome to Burn") + Text("ISO").foregroundColor(Color(red: 0.11, green: 0.45, blue: 0.96)))
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                Text("by AI Hack You")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("Bootable USB drives from Windows, Linux and other ISO images")
                    .foregroundStyle(.secondary)
            }

            if Welcome.isTranslocated {
                callout(icon: "folder.badge.plus", color: .orange,
                        title: "Move BurnISO to your Applications folder first",
                        text: "Quit BurnISO, drag it from the disk image into Applications, eject the disk image and open BurnISO from Applications. macOS's permissions work best from there.")
            }

            VStack(alignment: .leading, spacing: 12) {
                row(icon: "checkmark.circle.fill", color: .green,
                    title: "Windows installers: ready to go",
                    text: "Nothing to set up. Pick a Windows 10 or 11 ISO and burn.")

                Divider()

                row(icon: vm.hasFullDiskAccess ? "checkmark.circle.fill" : "lock.shield.fill",
                    color: vm.hasFullDiskAccess ? .green : .orange,
                    title: vm.hasFullDiskAccess ? "Linux and other images: Full Disk Access is on"
                                                : "Linux and other images: one-time setup",
                    text: vm.hasFullDiskAccess
                        ? "BurnISO can write disk images byte for byte."
                        : "macOS only lets apps write disk images when they have Full Disk Access, and it never asks for it by itself:")

                if !vm.hasFullDiskAccess {
                    VStack(alignment: .leading, spacing: 6) {
                        step(1, "Click “Open Full Disk Access…” below.")
                        step(2, "Turn on BurnISO in the list. If it isn't there, click + and choose BurnISO (a Finder window shows it).")
                        step(3, "Come back and click “Quit & Reopen”.")
                    }
                    .padding(.leading, 34)

                    HStack {
                        Button("Open Full Disk Access…") { Permissions.openFullDiskAccessSettings() }
                        Button("Quit & Reopen") { Welcome.relaunch() }
                    }
                    .padding(.leading, 34)
                }
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))

            HStack {
                if !vm.hasFullDiskAccess {
                    Text("You can do this later. BurnISO reminds you when it's needed.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Get Started") {
                    Welcome.markShown()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
            }
        }
        .padding(28)
        .frame(width: 560)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.refreshPermissions()
        }
    }

    private func row(icon: String, color: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(color).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)")
                .font(.caption.bold())
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func callout(icon: String, color: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}
