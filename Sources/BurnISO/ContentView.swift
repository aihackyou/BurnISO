import SwiftUI
import Combine

private let brandBlue = Color(red: 0.11, green: 0.45, blue: 0.96)
private let brandOrange = Color(red: 0.98, green: 0.52, blue: 0.13)

struct ContentView: View {
    @StateObject private var vm = BurnViewModel()
    private let refreshTimer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HeaderView()
                ImageSection(vm: vm)
                TargetSection(vm: vm)
                ModeSection(vm: vm)
                ProgressSection(vm: vm)
                FooterView(vm: vm)
            }
            .frame(minWidth: 540, maxWidth: .infinity)

            OptionsPanel(vm: vm)
                .frame(width: 320)
        }
        .padding(22)
        .frame(minWidth: 920, minHeight: 760)
        .task { await vm.refreshDisks() }
        .onReceive(refreshTimer) { _ in
            if !vm.isBurning { Task { await vm.refreshDisks() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: .showWelcome)) { _ in
            vm.refreshPermissions()
            vm.showWelcome = true
        }
        .sheet(isPresented: $vm.showWelcome) {
            WelcomeView(vm: vm)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, !vm.isBurning else { return false }
            vm.loadImage(url)
            return true
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil; vm.errorNeedsPrivacySettings = false } })
        ) {
            if vm.errorNeedsPrivacySettings {
                Button("Open Full Disk Access") { vm.openPrivacySettings() }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.errorMessage ?? "")
        }
    }
}

// MARK: - Header

private struct HeaderView: View {
    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let mascot = AppImages.mascot {
                    Image(nsImage: mascot).resizable().interpolation(.high).scaledToFit()
                } else {
                    Image(systemName: "flame.fill").resizable().scaledToFit().foregroundStyle(brandOrange)
                }
            }
            .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 2) {
                (Text("Burn").foregroundColor(.primary) + Text("ISO").foregroundColor(brandBlue))
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                Text("by AI Hack You")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("Bootable USB drives from Windows, Linux and other ISO images")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

// MARK: - 1. Image

private struct ImageSection: View {
    @ObservedObject var vm: BurnViewModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let url = vm.imageURL {
                            Text(url.lastPathComponent)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if vm.inspecting {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("Inspecting image…").font(.caption).foregroundStyle(.secondary)
                                }
                            } else if let info = vm.imageInfo {
                                Text(info.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            Text("Choose an image, or drag an .iso onto this window")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Choose…") { vm.chooseImage() }
                        .disabled(vm.isBurning)
                }

                if vm.imageURL != nil && !vm.inspecting {
                    Divider()
                    checksumRow
                }
            }
            .padding(6)
        } label: {
            Label("1. Image", systemImage: "opticaldisc")
        }
    }

    @ViewBuilder private var checksumRow: some View {
        HStack(spacing: 8) {
            TextField("Expected checksum (SHA-256, SHA-1 or MD5), optional", text: $vm.expectedChecksum)
                .textFieldStyle(.roundedBorder)
                .font(.system(.caption, design: .monospaced))
                .disabled(vm.isHashing)
            if vm.isHashing {
                Button("Stop") { vm.cancelHashing() }
            } else {
                Button(vm.expectedChecksum.isEmpty ? "Calculate" : "Verify") { vm.computeChecksum() }
                    .disabled(vm.isBurning)
            }
        }
        if vm.isHashing {
            HStack(spacing: 8) {
                ProgressView(value: vm.hashFraction)
                Text("\(Int(vm.hashFraction * 100))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 36, alignment: .trailing)
            }
        } else if let hash = vm.computedChecksum {
            HStack(alignment: .top, spacing: 6) {
                switch vm.checksumMatches {
                case .some(true):
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                case .some(false):
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                case .none:
                    Image(systemName: "number").foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(vm.computedAlgorithm?.rawValue ?? ""): \(hash)")
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                    if vm.checksumMatches == true {
                        Text("Checksum matches. The image is intact.").font(.caption).foregroundStyle(.green)
                    } else if vm.checksumMatches == false {
                        Text("Checksum does NOT match. Download the image again.").font(.caption).foregroundStyle(.red)
                    }
                }
            }
        }
    }
}

// MARK: - 2. Target

private struct TargetSection: View {
    @ObservedObject var vm: BurnViewModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Picker("Target", selection: $vm.selectedDiskID) {
                        Text("Select a USB drive…").tag(String?.none)
                        ForEach(vm.disks) { disk in
                            Text(disk.displayName).tag(Optional(disk.id))
                        }
                    }
                    .labelsHidden()
                    .disabled(vm.isBurning)

                    Button {
                        Task { await vm.refreshDisks() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Rescan drives")
                    .disabled(vm.isBurning)
                }
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        } label: {
            Label("2. Target USB drive", systemImage: "externaldrive")
        }
    }

    private var hint: String {
        if vm.disks.isEmpty {
            return vm.hiddenLargeDriveCount > 0
                ? "No USB drives found. \(vm.hiddenLargeDriveCount) drive(s) over 256 GB are hidden (see Options)."
                : "No external drives found. Plug in a USB flash drive (8 GB or larger for Windows)."
        }
        var text = "Only external drives are listed. Internal disks are never shown."
        if vm.hiddenLargeDriveCount > 0 { text += " \(vm.hiddenLargeDriveCount) large drive(s) hidden." }
        return text
    }
}

// MARK: - 3. Mode

private struct ModeSection: View {
    @ObservedObject var vm: BurnViewModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Mode", selection: $vm.mode) {
                    ForEach(BurnViewModel.Mode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(vm.isBurning)

                Text(vm.modeExplanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if vm.needsFullDiskAccess {
                    FullDiskAccessBanner {
                        NotificationCenter.default.post(name: .showWelcome, object: nil)
                    }
                }
            }
            .padding(6)
        } label: {
            Label("3. Write mode", systemImage: "slider.horizontal.3")
        }
    }
}

private struct FullDiskAccessBanner: View {
    let open: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text("One-time setup: allow Full Disk Access")
                    .font(.callout.weight(.semibold))
                Text("macOS only lets apps write disk images when they have Full Disk Access, and it never asks for it by itself. It takes a minute, once.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show Me How…", action: open)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Progress

private struct ProgressSection: View {
    @ObservedObject var vm: BurnViewModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    statusIcon
                    Text(vm.stageTitle)
                        .font(.headline)
                        .lineLimit(2)
                    Spacer()
                    if let t = vm.tracker, vm.isBurning {
                        Text("\(t.percent)%")
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(brandBlue)
                    }
                }

                if let t = vm.tracker, vm.isBurning {
                    ProgressView(value: t.fraction)
                        .tint(t.stage == RawWriter.stageVerify ? .green : brandBlue)
                        .controlSize(.large)
                    HStack {
                        Text([t.bytesText, t.speedText].filter { !$0.isEmpty }.joined(separator: " · "))
                        Spacer()
                        Text(t.remainingText).fontWeight(.medium)
                    }
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                } else if vm.isBurning {
                    ProgressView().progressViewStyle(.linear).controlSize(.large)
                } else if vm.outcome == .success {
                    ProgressView(value: 1).tint(.green).controlSize(.large)
                }

                if vm.isBurning {
                    HStack {
                        if !vm.currentItem.isEmpty {
                            Text(vm.currentItem).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        if let start = vm.burnStartedAt {
                            TimelineView(.periodic(from: .now, by: 1)) { _ in
                                Text("Elapsed \(formatDuration(Date().timeIntervalSince(start)))")
                            }
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                }

                LogView(lines: vm.logLines)
            }
            .padding(6)
        } label: {
            Label("Progress", systemImage: "chart.bar.fill")
        }
    }

    @ViewBuilder private var statusIcon: some View {
        switch vm.outcome {
        case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .cancelled: Image(systemName: "stop.circle.fill").foregroundStyle(.orange)
        case .none:
            if vm.isBurning {
                Image(systemName: "flame.fill").foregroundStyle(brandOrange)
            } else {
                Image(systemName: "circle.dashed").foregroundStyle(.secondary)
            }
        }
    }
}

private struct LogView: View {
    let lines: [String]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(lines.isEmpty ? "The log appears here." : lines.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(lines.isEmpty ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(6)
                Color.clear.frame(height: 1).id("bottom")
            }
            .frame(minHeight: 90, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .onChange(of: lines.count) { _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }
}

// MARK: - Footer

private struct FooterView: View {
    @ObservedObject var vm: BurnViewModel

    var body: some View {
        HStack {
            Spacer()
            if vm.isBurning {
                Button(role: .cancel) { vm.cancel() } label: {
                    Label("Cancel", systemImage: "stop.fill").padding(.horizontal, 8)
                }
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
            } else {
                Button { vm.showConfirm = true } label: {
                    Label("Erase & Burn", systemImage: "flame.fill").padding(.horizontal, 10)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .tint(brandOrange)
                .keyboardShortcut(.defaultAction)
                .disabled(!vm.canBurn)
            }
        }
        .alert("Erase this drive?", isPresented: $vm.showConfirm) {
            Button("Erase & Burn", role: .destructive) { vm.startBurn() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(vm.confirmationText)
        }
    }
}

// MARK: - Options

private struct OptionsPanel: View {
    @ObservedObject var vm: BurnViewModel

    var body: some View {
        GroupBox {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section("Writing", systemImage: "checkmark.shield") {
                        option("Verify after writing",
                               "Reads the drive back and compares it with the image. Catches faulty and fake drives; takes about as long as the write.",
                               isOn: $vm.options.verifyAfterWrite)
                        option("Eject when finished",
                               "So the drive can be unplugged right away.",
                               isOn: $vm.options.ejectWhenDone)
                        option("Notify when finished",
                               "Sound and a notification if BurnISO is in the background.",
                               isOn: $vm.options.notifyWhenDone)
                    }

                    section("Drives", systemImage: "externaldrive") {
                        option("Show drives larger than 256 GB",
                               "Off by default so external backup disks can't be picked by mistake.",
                               isOn: $vm.options.showLargeDrives)
                    }

                    section("Windows installer", systemImage: "macwindow") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Volume label").font(.callout)
                            TextField("WINUSB", text: $vm.options.volumeLabel)
                                .textFieldStyle(.roundedBorder)
                            Text("Saved as “\(vm.options.sanitizedLabel)” (FAT32 allows 11 characters).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        option("Remove Windows 11 requirements",
                               "Skips the TPM 2.0, Secure Boot, 4 GB RAM and CPU checks so it installs on older PCs.",
                               isOn: $vm.options.bypassRequirements)
                        option("Create a local account",
                               "Skips the Microsoft account and internet requirement during setup.",
                               isOn: $vm.options.createLocalAccount)
                        if vm.options.createLocalAccount {
                            TextField("User name", text: $vm.options.localAccountName)
                                .textFieldStyle(.roundedBorder)
                                .padding(.leading, 22)
                            Text("No password at first; Windows asks for one at first sign-in.")
                                .font(.caption).foregroundStyle(.secondary)
                                .padding(.leading, 22)
                        }
                        option("Skip privacy questions",
                               "Answers the data-collection screens with the most private settings.",
                               isOn: $vm.options.skipPrivacyQuestions)
                        option("Turn off automatic BitLocker",
                               "Stops Windows from silently encrypting the disk.",
                               isOn: $vm.options.disableBitLocker)
                        if !vm.windowsOptionsApply {
                            Label("Only used when writing a Windows installer.", systemImage: "info.circle")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .opacity(vm.windowsOptionsApply ? 1 : 0.55)
                }
                .padding(8)
                .disabled(vm.isBurning)
            }
        } label: {
            Label("Options", systemImage: "gearshape")
        }
    }

    private func section<Content: View>(_ title: String, systemImage: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func option(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
    }
}
