import AVFoundation
import HermesDeckCore
import SwiftUI

struct QRScannerSheet: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss

    @State private var showManual = false
    @State private var manualURL = ""
    @State private var manualSecret = ""
    @State private var usePairCode = true
    @State private var busy = false
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                if showManual {
                    manualForm
                } else {
                    scannerContent
                }
            }
            .navigationTitle(showManual ? "Connexion manuelle" : "Appairer avec le Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if connection.isPaired {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Fermer") { dismiss() }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(showManual ? "Scanner QR" : "Manuel") {
                        withAnimation(.snappy) {
                            showManual.toggle()
                            errorMsg = nil
                        }
                    }
                }
            }
        }
    }

    private var scannerContent: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text("Scannez le QR code dans HermesDeck macOS")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Réglages → Compagnon iPhone (VPN) → Générer QR d'appairage. Activez d'abord WireGuard sur l'iPhone.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)

            ZStack {
                CameraQRPreview(isPaused: busy) { code in
                    handleScannedString(code)
                }
                .frame(height: 290)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(theme.accent.opacity(0.65), lineWidth: 2)
                }

                if busy {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(.ultraThinMaterial)
                    ProgressView("Appairage en cours…")
                        .padding()
                }
            }
            .padding(.horizontal, 24)

            if let errorMsg {
                Text(errorMsg)
                    .font(.footnote)
                    .foregroundStyle(IOSTheme.statusError)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .iosGlassPill(tint: IOSTheme.statusError)
            }

            Spacer()

            Button {
                withAnimation(.snappy) { showManual = true }
            } label: {
                Label("Saisir l'adresse manuellement", systemImage: "keyboard")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .iosGlassCard(cornerRadius: 14)
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
    }

    private var manualForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Tunnel VPN WireGuard", systemImage: "lock.shield")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.accent)
                    Text("Utilisez l'adresse affichée dans HermesDeck macOS → Réglages → Compagnon iPhone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .iosGlassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text("URL du Mac")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("http://<vpn-ip>:8742", text: $manualURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))

                    Picker("Méthode", selection: $usePairCode) {
                        Text("Code QR (60 s)").tag(true)
                        Text("Jeton Bearer").tag(false)
                    }
                    .pickerStyle(.segmented)

                    Text(usePairCode ? "Code d'appairage à usage unique" : "Jeton persistant (companion-token)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    SecureField(usePairCode ? "32 caractères hex" : "64 caractères hex", text: $manualSecret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(16)
                .iosGlassCard()

                if let errorMsg {
                    Text(errorMsg)
                        .font(.footnote)
                        .foregroundStyle(IOSTheme.statusError)
                }

                Button {
                    submitManual()
                } label: {
                    HStack {
                        if busy { ProgressView().tint(.white) }
                        Text(busy ? "Connexion…" : "Connecter")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.white)
                }
                .disabled(busy || manualURL.isEmpty || manualSecret.isEmpty)
            }
            .padding(20)
        }
    }

    private func handleScannedString(_ raw: String) {
        guard !busy else { return }
        guard let data = raw.data(using: .utf8),
              let payload = try? JSONDecoder().decode(PairingPayload.self, from: data) else {
            errorMsg = "QR code non reconnu (attendu : HermesDeck macOS)"
            IOSHaptics.error()
            return
        }
        busy = true
        errorMsg = nil
        Task {
            do {
                try await connection.pair(with: payload)
                busy = false
                dismiss()
            } catch {
                busy = false
                errorMsg = error.localizedDescription
                IOSHaptics.error()
            }
        }
    }

    private func submitManual() {
        busy = true
        errorMsg = nil
        Task {
            do {
                try await connection.pairManual(url: manualURL, tokenOrCode: manualSecret, isPairCode: usePairCode)
                busy = false
                dismiss()
            } catch {
                busy = false
                errorMsg = error.localizedDescription
                IOSHaptics.error()
            }
        }
    }
}

// MARK: - AVFoundation QR Preview

private struct CameraQRPreview: UIViewControllerRepresentable {
    var isPaused: Bool
    var onDetect: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let vc = QRScannerViewController()
        vc.onDetect = onDetect
        vc.isPaused = isPaused
        return vc
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {
        uiViewController.isPaused = isPaused
    }
}

private final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onDetect: ((String) -> Void)?
    var isPaused = false
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didEmit = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            let label = UILabel()
            label.text = "Caméra indisponible — utilisez le mode Manuel"
            label.textColor = .white
            label.textAlignment = .center
            label.numberOfLines = 0
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
                label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            ])
            return
        }

        session.addInput(input)
        let metadataOutput = AVCaptureMetadataOutput()
        if session.canAddOutput(metadataOutput) {
            session.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
            metadataOutput.metadataObjectTypes = [.qr]
        }

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer

        let captureSession = session
        DispatchQueue.global(qos: .userInitiated).async {
            captureSession.startRunning()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let captureSession = session
        DispatchQueue.global(qos: .userInitiated).async {
            if captureSession.isRunning { captureSession.stopRunning() }
        }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let detected = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue
        guard let str = detected else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.didEmit, !self.isPaused else { return }
            self.didEmit = true
            IOSHaptics.medium()
            self.onDetect?(str)
            try? await Task.sleep(for: .milliseconds(3000))
            self.didEmit = false
        }
    }
}
