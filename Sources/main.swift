import AppKit
import Darwin
import Foundation

private enum MirrorError: LocalizedError {
    case toolMissing(String)
    case noWirelessDevice
    case connectionFailed(String)
    case pairingFailed(String)

    var errorDescription: String? {
        switch self {
        case .toolMissing(let path):
            return "필요한 프로그램을 찾을 수 없습니다: \(path)"
        case .noWirelessDevice:
            return "Galaxy를 찾지 못했습니다. 휴대폰에서 무선 디버깅을 켜고 Mac과 같은 Wi-Fi에 연결해 주세요. 처음 사용하는 경우 새 기기 무선 페어링을 실행해 주세요."
        case .connectionFailed(let detail):
            return "무선 연결에 실패했습니다. \(detail)"
        case .pairingFailed(let detail):
            return "무선 페어링에 실패했습니다. \(detail)"
        }
    }
}

private struct MirrorProfile {
    let id: String
    let title: String
    let detail: String
    let arguments: [String]
}

private final class CommandRunner {
    struct Result {
        let status: Int32
        let output: String
    }

    @discardableResult
    func run(_ executable: String, _ arguments: [String], input: String? = nil, timeout: TimeInterval = 5) -> Result {
        let process = Process()
        let pipe = Pipe()
        let inputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        if input != nil {
            process.standardInput = inputPipe
        }

        do {
            try process.run()
            if let input, let data = input.data(using: .utf8) {
                inputPipe.fileHandleForWriting.write(data)
                try? inputPipe.fileHandleForWriting.close()
            }
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }

            if process.isRunning {
                process.terminate()
                Thread.sleep(forTimeInterval: 0.15)
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
                process.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let partial = String(data: data, encoding: .utf8) ?? ""
                return Result(status: 124, output: partial + "\n명령 응답 시간이 초과되었습니다.")
            }

            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return Result(status: process.terminationStatus,
                          output: String(data: data, encoding: .utf8) ?? "")
        } catch {
            return Result(status: -1, output: error.localizedDescription)
        }
    }
}

private final class WirelessMirrorController {
    private let adb: String
    private let scrcpy: String
    private let runner = CommandRunner()
    private let defaults = UserDefaults.standard
    private var mirrorProcess: Process?
    private var activeEndpoint: String?
    private var usbSuspended = false

    private let profiles = [
        MirrorProfile(id: "balanced", title: "균형 모드", detail: "60FPS · 1920 · 12Mbps · 20ms", arguments: ["--max-fps=60", "--max-size=1920", "--video-codec=h264", "--video-encoder=c2.qti.avc.encoder", "--video-bit-rate=12M", "--video-buffer=20"]),
        MirrorProfile(id: "quality", title: "최고 화질", detail: "60FPS · 2400 · 20Mbps · 20ms", arguments: ["--max-fps=60", "--max-size=2400", "--video-codec=h264", "--video-encoder=c2.qti.avc.encoder", "--video-bit-rate=20M", "--video-buffer=20"]),
        MirrorProfile(id: "latency", title: "초저지연", detail: "60FPS · 1440 · 8Mbps · 0ms", arguments: ["--max-fps=60", "--max-size=1440", "--video-codec=h264", "--video-encoder=c2.qti.avc.encoder", "--video-bit-rate=8M", "--video-buffer=0"]),
        MirrorProfile(id: "performance", title: "120FPS 성능", detail: "120FPS · 1600 · 12Mbps · 10ms", arguments: ["--max-fps=120", "--max-size=1600", "--video-codec=h264", "--video-encoder=c2.qti.avc.encoder", "--video-bit-rate=12M", "--video-buffer=10"]),
        MirrorProfile(id: "economy", title: "저부하 모드", detail: "45FPS · 1280 · 6Mbps · 30ms", arguments: ["--max-fps=45", "--max-size=1280", "--video-codec=h264", "--video-encoder=c2.qti.avc.encoder", "--video-bit-rate=6M", "--video-buffer=30"])
    ]

    private var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/scrcpy-auto", isDirectory: true)
    }

    private var modeFile: URL { supportDirectory.appendingPathComponent("mode") }
    private var wirelessFlag: URL { supportDirectory.appendingPathComponent("wireless-active") }
    private var wirelessSerialFile: URL { supportDirectory.appendingPathComponent("wireless-device-serial") }
    private var usbSerialFile: URL { supportDirectory.appendingPathComponent("device-serial") }

    init() {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let bundledRoot = Bundle.main.resourceURL?
            .appendingPathComponent("Runtime", isDirectory: true)
            .appendingPathComponent(architecture, isDirectory: true)
            .path
        let installRoot = "/Library/Application Support/Galaxy Mirror/runtime/\(architecture)"
        self.adb = Self.firstExecutable([
            bundledRoot.map { "\($0)/adb" },
            "\(installRoot)/adb", "/opt/homebrew/bin/adb", "/usr/local/bin/adb"
        ].compactMap { $0 }) ?? "\(installRoot)/adb"
        self.scrcpy = Self.firstExecutable([
            bundledRoot.map { "\($0)/scrcpy" },
            "\(installRoot)/scrcpy", "/opt/homebrew/bin/scrcpy", "/usr/local/bin/scrcpy"
        ].compactMap { $0 }) ?? "\(installRoot)/scrcpy"
    }

    private static func firstExecutable(_ candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var isRunning: Bool { mirrorProcess?.isRunning == true }
    var onStopped: (() -> Void)?

    var profileChoices: [(title: String, detail: String)] {
        profiles.map { ($0.title, $0.detail) }
    }

    var currentProfileIndex: Int {
        let selected = (try? String(contentsOf: modeFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "balanced"
        return profiles.firstIndex(where: { $0.id == selected }) ?? 0
    }

    func selectProfile(at index: Int) throws {
        guard profiles.indices.contains(index), !isRunning else { return }
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try (profiles[index].id + "\n").write(to: modeFile, atomically: true, encoding: .utf8)
    }

    var currentProfile: MirrorProfile {
        let selected = (try? String(contentsOf: modeFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "balanced"
        return profiles.first(where: { $0.id == selected }) ?? profiles[0]
    }

    func start() throws -> String {
        guard FileManager.default.isExecutableFile(atPath: adb) else {
            throw MirrorError.toolMissing(adb)
        }
        guard FileManager.default.isExecutableFile(atPath: scrcpy) else {
            throw MirrorError.toolMissing(scrcpy)
        }

        _ = runner.run(adb, ["start-server"])
        try suspendUSBMirroring()

        var endpoint: String?
        for attempt in 0..<4 {
            endpoint = findConnectedFold() ?? connectDiscoveredFold() ?? connectSavedFold() ?? connectViaUSB()
            if endpoint != nil { break }
            if attempt < 3 { Thread.sleep(forTimeInterval: 0.8) }
        }

        guard let endpoint else {
            resumeUSBMirroring()
            throw MirrorError.noWirelessDevice
        }

        defaults.set(endpoint, forKey: "lastWirelessEndpoint")
        do {
            try launchScrcpy(serial: endpoint)
        } catch {
            _ = runner.run(adb, ["disconnect", endpoint])
            resumeUSBMirroring()
            throw error
        }
        return endpoint
    }

    func stop() {
        guard let process = mirrorProcess, process.isRunning else {
            finishWirelessSession()
            return
        }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }

    func pair(endpoint: String, code: String) throws -> String {
        guard FileManager.default.isExecutableFile(atPath: adb) else {
            throw MirrorError.toolMissing(adb)
        }

        let result = runner.run(adb, ["pair", endpoint], input: code + "\n", timeout: 15)
        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.status == 0, output.localizedCaseInsensitiveContains("successfully paired") else {
            throw MirrorError.pairingFailed(output.isEmpty ? "ADB 응답이 없습니다." : output)
        }
        return output
    }

    private func suspendUSBMirroring() throws {
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try ("\(ProcessInfo.processInfo.processIdentifier)\n").write(to: wirelessFlag, atomically: true, encoding: .utf8)
        usbSuspended = true
        if let serial = preferredHardwareSerial() {
            _ = runner.run("/usr/bin/pkill", ["-f", "scrcpy --serial \(serial)"])
        }
        Thread.sleep(forTimeInterval: 0.4)
    }

    private func resumeUSBMirroring() {
        guard usbSuspended || FileManager.default.fileExists(atPath: wirelessFlag.path) else { return }
        try? FileManager.default.removeItem(at: wirelessFlag)
        usbSuspended = false
        _ = runner.run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/com.kimbumjoo.scrcpy-auto"])
    }

    private func finishWirelessSession() {
        if let endpoint = activeEndpoint {
            _ = runner.run(adb, ["disconnect", endpoint])
        }
        activeEndpoint = nil
        mirrorProcess = nil
        resumeUSBMirroring()
    }

    private func findConnectedFold() -> String? {
        let devices = runner.run(adb, ["devices"]).output
        let endpoints = devices
            .split(separator: "\n")
            .compactMap { line -> String? in
                let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard fields.count >= 2, fields[1] == "device" else { return nil }
                let serial = String(fields[0])
                return serial.contains(":") ? serial : nil
            }

        return endpoints.first(where: isTargetDevice)
    }

    private func connectDiscoveredFold() -> String? {
        let services = runner.run(adb, ["mdns", "services"]).output
        let endpoints = extractEndpoints(from: services)

        for endpoint in endpoints {
            let result = runner.run(adb, ["connect", endpoint])
            if result.status == 0, isTargetDevice(endpoint) {
                return endpoint
            }
        }
        return nil
    }

    private func connectSavedFold() -> String? {
        guard let endpoint = defaults.string(forKey: "lastWirelessEndpoint"), !endpoint.isEmpty else {
            return nil
        }

        // An endpoint may remain listed as `offline` after scrcpy exits. Remove
        // that stale transport before reconnecting so adb does not return
        // "already connected" for an unusable session.
        _ = runner.run(adb, ["disconnect", endpoint])
        let result = runner.run(adb, ["connect", endpoint])
        guard result.status == 0, isTargetDevice(endpoint) else { return nil }
        return endpoint
    }

    private func connectViaUSB() -> String? {
        guard let usbSerial = preferredUSBSerial() else { return nil }
        let usbState = runner.run(adb, ["-s", usbSerial, "get-state"])
        guard usbState.status == 0,
              usbState.output.trimmingCharacters(in: .whitespacesAndNewlines) == "device" else {
            return nil
        }

        let addressOutput = runner.run(adb, ["-s", usbSerial, "shell", "ip", "-4", "addr", "show", "wlan0"])
        let pattern = #"inet\s+((?:\d{1,3}\.){3}\d{1,3})/"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: addressOutput.output,
                range: NSRange(addressOutput.output.startIndex..., in: addressOutput.output)
              ),
              let addressRange = Range(match.range(at: 1), in: addressOutput.output) else {
            return nil
        }

        let endpoint = "\(addressOutput.output[addressRange]):5555"
        let tcpResult = runner.run(adb, ["-s", usbSerial, "tcpip", "5555"])
        guard tcpResult.status == 0 else { return nil }
        Thread.sleep(forTimeInterval: 1.2)

        let connectResult = runner.run(adb, ["connect", endpoint])
        guard connectResult.status == 0, isTargetDevice(endpoint) else { return nil }
        return endpoint
    }

    private func isTargetDevice(_ endpoint: String) -> Bool {
        let state = runner.run(adb, ["-s", endpoint, "get-state"])
        guard state.status == 0, state.output.trimmingCharacters(in: .whitespacesAndNewlines) == "device" else {
            return false
        }

        let serial = runner.run(adb, ["-s", endpoint, "shell", "getprop", "ro.serialno"])
            .output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !serial.isEmpty else { return false }
        if let preferred = preferredHardwareSerial() {
            return serial == preferred
        }
        try? (serial + "\n").write(to: wirelessSerialFile, atomically: true, encoding: .utf8)
        return true
    }

    private func preferredHardwareSerial() -> String? {
        for file in [wirelessSerialFile, usbSerialFile] {
            guard let value = try? String(contentsOf: file, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty, !value.contains(":") else { continue }
            return value
        }
        return nil
    }

    private func preferredUSBSerial() -> String? {
        let devices = runner.run(adb, ["devices", "-l"]).output
        let usbSerials = devices.split(separator: "\n").compactMap { line -> String? in
            guard line.contains("usb:") else { return nil }
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 2, fields[1] == "device" else { return nil }
            return String(fields[0])
        }
        if let preferred = preferredHardwareSerial(), usbSerials.contains(preferred) {
            return preferred
        }
        return usbSerials.first
    }

    private func extractEndpoints(from text: String) -> [String] {
        let pattern = #"(?:\d{1,3}\.){3}\d{1,3}:\d+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var seen = Set<String>()
        return regex.matches(in: text, range: range).compactMap { match in
            guard let swiftRange = Range(match.range, in: text) else { return nil }
            let endpoint = String(text[swiftRange])
            return seen.insert(endpoint).inserted ? endpoint : nil
        }
    }

    private func launchScrcpy(serial: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: scrcpy)
        var environment = ProcessInfo.processInfo.environment
        environment["ADB"] = adb
        environment["PATH"] = [
            URL(fileURLWithPath: adb).deletingLastPathComponent().path,
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"
        ].joined(separator: ":")
        process.environment = environment
        let profile = currentProfile
        process.arguments = [
            "--serial", serial,
            "--keyboard=uhid"
        ] + profile.arguments + [
            "--audio-codec=raw",
            "--audio-buffer=80",
            "--render-driver=metal",
            "--shortcut-mod=lalt,lsuper",
            "--screen-off-timeout=86400",
            "--stay-awake",
            "--window-title", "Galaxy 무선 미러링 · \(profile.title)"
        ]

        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/galaxy-wireless-mirror.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            _ = try? handle.seekToEnd()
            process.standardOutput = handle
            process.standardError = handle
        }

        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            if let endpoint = self.activeEndpoint {
                _ = self.runner.run(self.adb, ["-s", endpoint, "shell", "input", "keyevent", "224"])
            }
            DispatchQueue.main.async {
                self.finishWirelessSession()
                self.onStopped?()
            }
        }

        do {
            try process.run()
            mirrorProcess = process
            activeEndpoint = serial
            startDeviceWakeWatcher(serial: serial)
        } catch {
            throw MirrorError.connectionFailed(error.localizedDescription)
        }
    }

    private func startDeviceWakeWatcher(serial: String) {
        var serverPID: String?

        for _ in 0..<20 {
            let result = runner.run(adb, [
                "-s", serial, "shell",
                "ps -A -o PID,NAME,ARGS | awk '$2 == \"app_process\" && /com.genymobile.scrcpy.Server/ {print $1; exit}'"
            ])
            let value = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if Int32(value) != nil {
                serverPID = value
                break
            }
            Thread.sleep(forTimeInterval: 0.25)
        }

        guard let serverPID else { return }
        let watcher = "setsid sh -c 'while kill -0 \(serverPID) 2>/dev/null; do sleep 1; done; sleep 1; input keyevent 224' >/dev/null 2>&1 </dev/null &"
        _ = runner.run(adb, ["-s", serial, "shell", watcher])
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let mirror = WirelessMirrorController()
    private var window: NSWindow!
    private var button: NSButton!
    private var pairButton: NSButton!
    private var statusLabel: NSTextField!
    private var profileLabel: NSTextField!
    private var profilePopup: NSPopUpButton!
    private var progress: NSProgressIndicator!

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildWindow()
        mirror.onStopped = { [weak self] in
            self?.showIdle("무선 미러링이 종료되었습니다.")
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        mirror.stop()
    }

    private func buildWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Galaxy Wireless Mirror"
        window.center()

        let title = NSTextField(labelWithString: "Galaxy 무선 미러링")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        title.alignment = .center

        let subtitle = NSTextField(labelWithString: "기존 USB 자동 미러링과 독립적으로 작동합니다.")
        subtitle.textColor = .secondaryLabelColor
        subtitle.alignment = .center

        let profile = mirror.currentProfile
        profileLabel = NSTextField(labelWithString: "현재 화질: \(profile.title) — \(profile.detail)")
        profileLabel.font = .systemFont(ofSize: 12, weight: .medium)
        profileLabel.textColor = .systemBlue
        profileLabel.alignment = .center

        profilePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for choice in mirror.profileChoices {
            profilePopup.addItem(withTitle: "\(choice.title) — \(choice.detail)")
        }
        profilePopup.selectItem(at: mirror.currentProfileIndex)
        profilePopup.target = self
        profilePopup.action = #selector(changeProfile)

        button = NSButton(title: "무선 미러링 시작", target: self, action: #selector(toggleMirror))
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.keyEquivalent = "\r"

        pairButton = NSButton(title: "새 기기 무선 페어링", target: self, action: #selector(showPairingDialog))
        pairButton.bezelStyle = .rounded

        progress = NSProgressIndicator()
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false

        statusLabel = NSTextField(wrappingLabelWithString: "Galaxy에서 무선 디버깅을 켠 뒤 버튼을 누르세요.")
        statusLabel.alignment = .center
        statusLabel.textColor = .secondaryLabelColor

        let buttonRow = NSStackView(views: [progress, button])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 10
        buttonRow.alignment = .centerY

        let stack = NSStackView(views: [title, subtitle, profileLabel, profilePopup, buttonRow, pairButton, statusLabel])
        stack.orientation = .vertical
        stack.spacing = 16
        stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints = false

        window.contentView?.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -28),
            stack.centerYAnchor.constraint(equalTo: window.contentView!.centerYAnchor),
            statusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    @objc private func changeProfile() {
        do {
            try mirror.selectProfile(at: profilePopup.indexOfSelectedItem)
            let profile = mirror.currentProfile
            profileLabel.stringValue = "현재 화질: \(profile.title) — \(profile.detail)"
            statusLabel.stringValue = "화질 설정이 저장되었습니다."
            statusLabel.textColor = .secondaryLabelColor
        } catch {
            showMessage("화질 저장 실패", error.localizedDescription, style: .warning)
        }
    }

    @objc private func toggleMirror() {
        if mirror.isRunning {
            statusLabel.stringValue = "종료하는 중…"
            button.isEnabled = false
            mirror.stop()
            return
        }

        button.isEnabled = false
        pairButton.isEnabled = false
        profilePopup.isEnabled = false
        progress.startAnimation(nil)
        statusLabel.stringValue = "페어링된 Galaxy를 찾는 중…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let endpoint = try self.mirror.start()
                DispatchQueue.main.async {
                    self.progress.stopAnimation(nil)
                    self.button.title = "무선 미러링 종료"
                    self.button.isEnabled = true
                    self.pairButton.isEnabled = false
                    self.profilePopup.isEnabled = false
                    self.statusLabel.stringValue = "연결됨: \(endpoint)"
                    self.statusLabel.textColor = .systemGreen
                }
            } catch {
                DispatchQueue.main.async {
                    self.showIdle(error.localizedDescription)
                    self.statusLabel.textColor = .systemRed
                }
            }
        }
    }

    @objc private func showPairingDialog() {
        let endpointField = NSTextField(string: "")
        endpointField.placeholderString = "예: 192.168.0.10:37123"
        let codeField = NSTextField(string: "")
        codeField.placeholderString = "6자리 페어링 코드"

        let endpointLabel = NSTextField(labelWithString: "IP 주소와 페어링 포트")
        let codeLabel = NSTextField(labelWithString: "페어링 코드")
        let stack = NSStackView(views: [endpointLabel, endpointField, codeLabel, codeField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.frame = NSRect(x: 0, y: 0, width: 340, height: 100)
        endpointField.widthAnchor.constraint(equalToConstant: 340).isActive = true
        codeField.widthAnchor.constraint(equalToConstant: 340).isActive = true

        let alert = NSAlert()
        alert.messageText = "Galaxy 무선 디버깅 페어링"
        alert.informativeText = "휴대폰의 개발자 옵션 → 무선 디버깅 → 페어링 코드로 기기 페어링에 표시된 값을 입력하세요."
        alert.accessoryView = stack
        alert.addButton(withTitle: "페어링")
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = endpointField

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let endpoint = endpointField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = codeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpointPattern = #"^(?:\d{1,3}\.){3}\d{1,3}:\d+$"#
        guard endpoint.range(of: endpointPattern, options: .regularExpression) != nil,
              code.range(of: #"^\d{6}$"#, options: .regularExpression) != nil else {
            showMessage("입력값 확인", "IP:포트와 6자리 코드를 정확히 입력해 주세요.", style: .warning)
            return
        }

        button.isEnabled = false
        pairButton.isEnabled = false
        progress.startAnimation(nil)
        statusLabel.stringValue = "Galaxy와 페어링하는 중…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                _ = try self.mirror.pair(endpoint: endpoint, code: code)
                DispatchQueue.main.async {
                    self.progress.stopAnimation(nil)
                    self.button.isEnabled = true
                    self.pairButton.isEnabled = true
                    self.statusLabel.stringValue = "페어링 완료. 무선 미러링 시작을 누르세요."
                    self.statusLabel.textColor = .systemGreen
                }
            } catch {
                DispatchQueue.main.async {
                    self.showIdle(error.localizedDescription)
                    self.statusLabel.textColor = .systemRed
                }
            }
        }
    }

    private func showMessage(_ title: String, _ message: String, style: NSAlert.Style) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.runModal()
    }

    private func showIdle(_ message: String) {
        progress.stopAnimation(nil)
        button.title = "무선 미러링 시작"
        button.isEnabled = true
        pairButton.isEnabled = true
        profilePopup.isEnabled = true
        let profile = mirror.currentProfile
        profileLabel.stringValue = "현재 화질: \(profile.title) — \(profile.detail)"
        statusLabel.stringValue = message
        if statusLabel.textColor != .systemRed {
            statusLabel.textColor = .secondaryLabelColor
        }
    }
}

let application = NSApplication.shared
private let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
