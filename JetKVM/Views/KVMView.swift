import SwiftUI
@preconcurrency import WebRTC
import os
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Main KVM session view — shows video, handles input, manages the WebRTC connection.
struct KVMView: View {
    let device: KVMDevice
    @Environment(AppState.self) private var appState

    @State private var viewModel = KVMViewModel()

    private var toolbarLeading: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    private var toolbarTrailing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }

    var body: some View {
        ZStack {
            #if os(iOS)
            Color(uiColor: .systemBackground).ignoresSafeArea()
            #else
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            #endif

            switch viewModel.state {
            case .disconnected:
                connectPrompt

            case .authenticating:
                LoginView(device: device) {
                    viewModel.didAuthenticate()
                }

            case .connecting, .signaling, .discovering:
                VStack(spacing: 16) {
                    ProgressView()
                        .controlSize(.large)
                    Text(viewModel.state.label)
                        .foregroundStyle(.primary)
                }

            case .connected:
                videoContent

            case .error(let message):
                errorView(message)
            }
        }
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(viewModel.state.isActive ? .green : .red)
                        .frame(width: 8, height: 8)
                    Text(device.name)
                        .font(.headline)
                }
            }

            ToolbarItemGroup(placement: toolbarLeading) {
                #if os(iOS)
                Button {
                    viewModel.softwareKeyboardVisible.toggle()
                } label: {
                    Image(systemName: viewModel.softwareKeyboardVisible ? "keyboard.chevron.compact.down" : "keyboard")
                }
                .disabled(!viewModel.state.isActive)
                #endif

                if viewModel.isPasting {
                    Button {
                        viewModel.cancelPaste()
                    } label: {
                        Label("Cancel", systemImage: "xmark.circle")
                            .font(.caption)
                    }
                } else {
                    Button {
                        viewModel.pasteFromClipboard()
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                            .font(.caption)
                    }
                    .disabled(!viewModel.state.isActive)
                }

                ForEach(device.shortcuts) { shortcut in
                    Button {
                        viewModel.sendShortcut(shortcut)
                    } label: {
                        Text(shortcut.label)
                            .font(.caption)
                    }
                    .disabled(!viewModel.state.isActive)
                }
            }

            ToolbarItem(placement: toolbarTrailing) {
                Button {
                    viewModel.disconnect()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .disabled(viewModel.state == .disconnected)
            }
        }
        .onAppear {
            viewModel.connect(to: device, onSessionExpired: { appState.cloudAccount.invalidateSession() })
        }
        .onDisappear {
            viewModel.disconnect()
        }
        .onChange(of: appState.keyboardCaptureEnabled) { _, enabled in
            viewModel.keyboardManager.isCaptureSuspended = !enabled
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            viewModel.keyboardManager.isWindowFocused = true
            viewModel.resumeInput()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            viewModel.keyboardManager.isWindowFocused = false
            viewModel.suspendInput()
        }
        #endif
    }

    // MARK: - Subviews

    private var connectPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.circle")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Button("Connect") {
                viewModel.connect(to: device, onSessionExpired: { appState.cloudAccount.invalidateSession() })
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var videoContent: some View {
        ZStack {
            VideoView(
                videoTrack: viewModel.videoTrack,
                onVideoSizeChange: { size in
                    viewModel.mouseManager.updateVideoSize(size)
                }
            )

            // Transparent overlay captures all mouse/touch/keyboard input
            #if os(iOS)
            InputOverlayView(
                mouseManager: viewModel.mouseManager,
                keyboardManager: viewModel.keyboardManager,
                viewModel: viewModel
            )
            #else
            InputOverlayView(
                mouseManager: viewModel.mouseManager,
                keyboardManager: viewModel.keyboardManager
            )
            #endif


        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 48))
                .foregroundStyle(.yellow)
            Text(message)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Button("Retry") {
                viewModel.connect(to: device, onSessionExpired: { appState.cloudAccount.invalidateSession() })
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }

}

// MARK: - View Model

@Observable
@MainActor
final class KVMViewModel {
    private let logger = Logger(subsystem: "com.jetkvm.app", category: "KVMViewModel")

    var state: ConnectionState = .disconnected
    var videoTrack: RTCVideoTrack?
    var isPasting = false
    var softwareKeyboardVisible = false {
        didSet {
            #if os(iOS)
            inputView?.showSoftwareKeyboard = softwareKeyboardVisible
            #endif
        }
    }

    #if os(iOS)
    weak var inputView: KVMInputUIView?
    #endif

    private var device: KVMDevice?
    private let authService = AuthService()
    private let signalingClient = SignalingClient()
    private let webrtcClient = WebRTCClient()
    private var cloudICEServers: [RTCIceServer] = []
    private var cloudSession: CloudSession?
    private var connectionTask: Task<Void, Never>?
    private var connectionGeneration = UUID()
    private var retryPolicy = RetryPolicy()
    private var retryTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var sessionExpired: (() -> Void)?
    private var signalingStarted = false
    private var jsonRPC: JSONRPCClient?
    private var hidService: HIDService?

    let keyboardManager = KeyboardManager()
    let mouseManager = MouseManager()

    // MARK: - Connection Flow

    func connect(to device: KVMDevice, onSessionExpired: (() -> Void)? = nil, recovery: Bool = false) {
        let budget = retryPolicy
        disconnect()
        retryPolicy = recovery ? budget : RetryPolicy()
        if let onSessionExpired { sessionExpired = onSessionExpired }
        let teardown = connectionTask
        self.device = device
        let generation = connectionGeneration
        state = .connecting
        timeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(35)) } catch { return }
            guard let self, self.connectionGeneration == generation else { return }
            self.connectionFailed("Connection timed out")
        }

        connectionTask = Task {
            await teardown?.value
            do {
                if let cloudID = device.cloudDeviceID {
                    guard let session = try CloudSessionStore.load() else { throw CloudError.expiredSession }
                    let ice = try await CloudAPI().iceConfiguration(session: session)
                    try Task.checkCancellation()
                    guard generation == connectionGeneration else { return }
                    cloudSession = session
                    cloudICEServers = ice.iceServers.map {
                        RTCIceServer(urlStrings: $0.urls, username: $0.username ?? "", credential: $0.credential ?? "")
                    }
                    guard !cloudID.isEmpty else { throw CloudError.invalidDevice }
                    await startSignaling(device: device)
                    return
                }
                // Step 1: Check device status
                let status = try await authService.checkDeviceStatus(device: device)
                try Task.checkCancellation()
                guard generation == connectionGeneration else { return }
                if !status.isSetup {
                    state = .error("Device is not set up. Please configure it via the web interface first.")
                    return
                }

                // Step 2: Try to get device info (may require auth)
                do {
                    _ = try await authService.getDeviceInfo(device: device)
                    try Task.checkCancellation()
                    guard generation == connectionGeneration else { return }
                    // No auth required or already authenticated
                    await startSignaling(device: device)
                } catch {
                    guard !Task.isCancelled, generation == connectionGeneration else { return }
                    // Probably needs authentication
                    timeoutTask?.cancel()
                    state = .authenticating
                }
            } catch {
                guard !Task.isCancelled, generation == connectionGeneration else { return }
                if case CloudError.expiredSession = error {
                    let callback = sessionExpired
                    disconnect()
                    state = .error(CloudError.expiredSession.localizedDescription)
                    callback?()
                } else {
                    connectionFailed("Cannot connect: \(error.localizedDescription)")
                }
            }
        }
    }

    func didAuthenticate() {
        guard let device else { return }
        connectionTask = Task {
            await startSignaling(device: device)
        }
    }

    func disconnect() {
        connectionGeneration = UUID()
        retryTask?.cancel()
        retryTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        signalingStarted = false
        connectionTask?.cancel()
        connectionTask = nil
        if isPasting { hidService?.sendCancelKeyboardMacro() }
        isPasting = false
        keyboardManager.detach()
        mouseManager.detach()
        hidService = nil
        jsonRPC = nil
        cloudSession = nil
        cloudICEServers = []
        webrtcClient.disconnect()
        let signaling = signalingClient
        connectionTask = Task { await signaling.disconnect() }
        videoTrack = nil
        state = .disconnected
    }

    /// Send a shortcut key combo (press modifier+key, release after brief delay)
    func sendShortcut(_ shortcut: KVMShortcut) {
        guard let hidService else { return }
        let keys: [UInt8] = shortcut.keycode != 0 ? [shortcut.keycode] : []
        Task {
            hidService.sendKeyboardReport(modifier: shortcut.modifiers, keys: keys)
            try? await Task.sleep(for: .milliseconds(50))
            hidService.sendKeyboardReport(modifier: 0, keys: [])
        }
    }

    /// Paste text from the host clipboard into the guest by sending a keyboard macro.
    func pasteFromClipboard() {
        guard let hidService else { return }

        let text: String?
        #if os(iOS)
        text = UIPasteboard.general.string
        #else
        text = NSPasteboard.general.string(forType: .string)
        #endif

        guard let text, !text.isEmpty else {
            logger.info("Paste: clipboard is empty")
            return
        }

        // Convert text to keyboard macro steps
        var steps: [HIDService.MacroStep] = []
        let interKeyDelay: UInt16 = 20

        for char in text {
            guard let info = KeyMapping.hidInfo(for: char) else {
                continue // Skip unsupported characters
            }

            // Key press step
            steps.append(HIDService.MacroStep(
                modifier: info.modifier,
                keys: [info.keycode],
                delay: interKeyDelay
            ))

            // Key release step
            steps.append(HIDService.MacroStep(
                modifier: 0,
                keys: [],
                delay: interKeyDelay
            ))
        }

        guard !steps.isEmpty else {
            logger.info("Paste: no supported characters in clipboard text")
            return
        }

        isPasting = true
        hidService.sendKeyboardMacro(steps: steps, isPaste: true)

        // Auto-clear isPasting after a conservative timeout based on step count
        // The device should send back a KeyboardMacroState message, but as a fallback:
        let stepCount = steps.count
        let generation = connectionGeneration
        Task {
            try? await Task.sleep(for: .milliseconds(Int(interKeyDelay) * stepCount + 500))
            guard generation == connectionGeneration else { return }
            isPasting = false
        }
    }

    /// Cancel an in-progress paste operation.
    func cancelPaste() {
        hidService?.sendCancelKeyboardMacro()
        isPasting = false
    }

    // MARK: - Signaling

    private func startSignaling(device: KVMDevice) async {
        let generation = connectionGeneration
        guard !Task.isCancelled else { return }
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(35)) } catch { return }
            guard self?.connectionGeneration == generation else { return }
            self?.connectionFailed("Connection timed out")
        }
        state = .signaling

        do {
            let cookieHeader = await authService.cookieHeader(for: device.baseURL)

            await signalingClient.setCallbacks(
                onDeviceMetadata: { [weak self] version in
                    Task { @MainActor in
                        guard self?.connectionGeneration == generation else { return }
                        self?.logger.info("Connected to JetKVM v\(version)")
                        guard self?.signalingStarted == false else { return }
                        self?.signalingStarted = true
                        await self?.startWebRTC()
                    }
                },
                onAnswer: { [weak self] sdp, type in
                    Task { @MainActor in
                        guard self?.connectionGeneration == generation else { return }
                        do {
                            try await self?.webrtcClient.setRemoteAnswer(sdp: sdp, type: type)
                        } catch {
                            guard self?.connectionGeneration == generation else { return }
                            self?.connectionFailed("Failed to set remote SDP")
                        }
                    }
                },
                onICECandidate: { [weak self] candidate, sdpMid, sdpMLineIndex in
                    Task { @MainActor in
                        guard self?.connectionGeneration == generation else { return }
                        let iceCandidate = RTCIceCandidate(sdp: candidate, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
                        try? await self?.webrtcClient.addICECandidate(iceCandidate)
                    }
                },
                onDisconnect: { [weak self] in
                    Task { @MainActor in
                        guard self?.connectionGeneration == generation else { return }
                        self?.connectionFailed("Signaling connection lost")
                    }
                }
            )

            guard !Task.isCancelled, generation == connectionGeneration else { return }
            if let cloudID = device.cloudDeviceID {
                guard let session = cloudSession else { throw CloudError.expiredSession }
                try await signalingClient.connectCloud(deviceID: cloudID, session: session)
            } else {
                try await signalingClient.connect(to: device, cookieHeader: cookieHeader)
            }
        } catch {
            guard generation == connectionGeneration, !Task.isCancelled else { return }
            connectionFailed("Signaling failed")
        }
    }

    private func startWebRTC() async {
        let generation = connectionGeneration
        state = .connecting

        // Set up WebRTC callbacks
        webrtcClient.onSessionReplaced = { [weak self] in
            guard let self, self.connectionGeneration == generation else { return }
            self.disconnect()
            self.state = .error("Another remote session connected. Automatic reconnect is disabled; click Retry to take control again.")
        }
        webrtcClient.onVideoTrack = { [weak self] track in
            guard self?.connectionGeneration == generation else { return }
            self?.videoTrack = track
            self?.logger.info("Video track received")
        }

        webrtcClient.onConnectionStateChange = { [weak self] newState in
            guard self?.connectionGeneration == generation else { return }
            switch newState {
            case .connected:
                self?.timeoutTask?.cancel()
                self?.retryPolicy.reset()
                self?.state = .connected
                self?.logger.info("WebRTC connected!")
            case .disconnected, .failed:
                self?.connectionFailed("WebRTC connection lost")
            default:
                break
            }
        }

        webrtcClient.onDataChannelOpen = { [weak self] in
            guard self?.connectionGeneration == generation else { return }
            self?.setupInputServices()
        }

        webrtcClient.onLocalICECandidate = { [weak self] candidate in
            Task { @MainActor in
                guard self?.connectionGeneration == generation else { return }
                try? await self?.signalingClient.sendICECandidate([
                    "candidate": candidate.sdp,
                    "sdpMid": candidate.sdpMid ?? "",
                    "sdpMLineIndex": candidate.sdpMLineIndex
                ])
            }
        }

        // Create peer connection and generate offer
        webrtcClient.createPeerConnection(iceServers: cloudICEServers)

        do {
            let offer = try await webrtcClient.createOffer()
            guard generation == connectionGeneration, !Task.isCancelled else { return }
            let encodedSDP = webrtcClient.encodeSDP(offer)
            try await signalingClient.sendOffer(encodedSDP: encodedSDP)
        } catch {
            guard generation == connectionGeneration else { return }
            connectionFailed("WebRTC setup failed")
        }
    }

    private func connectionFailed(_ message: String) {
        guard let device else { return }
        let delay = retryPolicy.nextDelay()
        let budget = retryPolicy
        disconnect()
        retryPolicy = budget
        guard let delay else {
            state = .error(message + ". Automatic recovery stopped; click Retry.")
            return
        }
        state = .error(message + ". Retrying in \(delay)s (\(budget.attempts)/3)…")
        let generation = connectionGeneration
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, self.connectionGeneration == generation else { return }
            self.connect(to: device, recovery: true)
        }
    }

    private func setupInputServices() {
        let hid = HIDService(webrtcClient: webrtcClient)
        hid.sendHandshake()
        self.hidService = hid

        jsonRPC = JSONRPCClient(webrtcClient: webrtcClient)

        keyboardManager.attach(to: hid)
        mouseManager.attach(to: hid)

        // Start keyboard capture now that input services are ready
        keyboardManager.startCapturing()

        logger.info("Input services ready")
    }

    // MARK: - Input Capture

    func suspendInput() {
        keyboardManager.stopCapturing()
        mouseManager.detach()
    }

    func resumeInput() {
        guard state.isActive, let hidService else { return }
        mouseManager.attach(to: hidService)
        keyboardManager.startCapturing()
    }

    func startKeyboardCapture() {
        keyboardManager.startCapturing()
    }

    func stopKeyboardCapture() {
        keyboardManager.stopCapturing()
    }
}
