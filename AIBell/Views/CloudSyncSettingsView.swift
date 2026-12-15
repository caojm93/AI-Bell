import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct CloudSyncSettingsView: View {
    @Environment(\.appLanguage) private var appLanguage
    let sync: CloudSyncController
    let maxPanelHeight: CGFloat?
    let goBack: @MainActor () -> Void

    private enum Service { case hosted, cloudflare, custom }
    @State private var selection: Service?
    private var manager: PrivateCloudManager { sync.privateCloud }
    private var service: Service {
        if manager.busy || !manager.accounts.isEmpty || manager.failed { return .cloudflare }
        if let selection { return selection }
        if manager.instance != nil && (manager.instance?.address == sync.serviceAddress || manager.instance?.ready == false) {
            return .cloudflare
        }
        return sync.serviceAddress == CloudSyncClient.defaultServer ? .hosted : .custom
    }
    private var address: String {
        switch service {
        case .hosted: CloudSyncClient.defaultServer
        case .cloudflare: manager.instance?.address ?? ""
        case .custom: serviceAddress ?? (sync.serviceAddress == CloudSyncClient.defaultServer ? "" : sync.serviceAddress)
        }
    }

    private enum LoginField { case address, account, password, confirmation }
    @FocusState private var loginFocus: LoginField?

    @State private var registering = false
    @State private var account = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var serviceAddress: String?
    @State private var deviceName = Host.current().localizedName ?? "Mac"
    @State private var selectedRole: CloudSyncRole?
    private var role: CloudSyncRole { selectedRole ?? sync.preferredRole }
    private var roleBinding: Binding<CloudSyncRole> { Binding(get: { role }, set: { selectedRole = $0 }) }
    @State private var contentHeight: CGFloat = 410

    var body: some View {
        let _ = appLanguage
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button(action: goBack) { BackButtonLabel() }
                    .buttonStyle(UsageButtonStyle(.icon))
                    .accessibilityLabel(L10n.tr("Back"))
                Text(L10n.tr("Cloud Sync"))
                    .font(.title3.weight(.semibold))
            }
            .padding(.horizontal, 18)

            ScrollView {
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let connection = sync.connection {
                            connected(connection).disabled(manager.busy || sync.isChangingRole)
                            if manager.instance != nil || manager.busy || manager.failed {
                                UsageDivider()
                                PrivateCloudView(sync: sync, role: roleBinding, deviceName: $deviceName)
                            }
                        } else {
                            UsageSegments(label: L10n.tr("Cloud Sync"), selection: Binding(get: { service }, set: { value in
                                manager.reset()
                                selection = value
                                password = ""
                                confirmation = ""
                                account = value == .cloudflare ? "owner" : ""
                                registering = false
                            }), options: [.hosted, .cloudflare, .custom], symbol: {
                                switch $0 {
                                case .hosted: "cloud.fill"
                                case .cloudflare: "cloud.sun.fill"
                                case .custom: "server.rack"
                                }
                            }) { option in
                                switch option {
                                case .hosted: cloudText("Official", "官方云")
                                case .cloudflare: cloudText("Cloudflare", "自建 Cloudflare")
                                case .custom: cloudText("Existing", "已有服务器")
                                }
                            }
                            .disabled(manager.busy || sync.isAuthenticating)
                            if service == .cloudflare {
                                PrivateCloudView(sync: sync, role: roleBinding, deviceName: $deviceName)
                                if manager.instance?.ready == true && !manager.busy {
                                    accountForm.onAppear { account = "owner"; registering = false }
                                }
                            } else {
                                if service == .custom {
                                    TextField(L10n.tr("Sync service address"), text: Binding(
                                        get: { address }, set: { serviceAddress = $0 }
                                    ))
                                    .focused($loginFocus, equals: .address)
                                    .usageField(isFocused: loginFocus == .address)
                                    .disabled(sync.isAuthenticating)
                                }
                                accountForm
                            }
                        }
                        if let error = sync.roleError ?? sync.errorMessage {
                            Text(error)
                                .font(.callout)
                                .foregroundStyle(UsagePalette.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .usageCard(cornerRadius: 16)

                    if sync.connection != nil || !address.isEmpty {
                        phoneGuide
                            .padding(14)
                            .usageCard(cornerRadius: 16)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 14)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: {
                    contentHeight = $0
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(contentHeight, (maxPanelHeight ?? 680) - 54))
        }
        .padding(.top, 14)
        .frame(width: MenuBarPanelRoute.settings.width)
        .usagePanelStyle()
    }

    private var accountForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.tr("Sign in on your Mac and phone with the same AI Bell account."))
                .font(.headline)

            if service != .cloudflare {
                UsageSegments(label: L10n.tr("Cloud sync account"), selection: $registering, options: [false, true], large: true) {
                    L10n.tr($0 ? "Create Account" : "Sign In")
                }
            }

            TextField(L10n.tr("Account name"), text: $account)
                .textContentType(.username)
                .focused($loginFocus, equals: .account)
                .usageField(isFocused: loginFocus == .account)
            HStack {
                SecureField(L10n.tr("Password"), text: $password)
                    .textContentType(registering ? .newPassword : .password)
                    .focused($loginFocus, equals: .password)
                    .usageField(isFocused: loginFocus == .password)
                if registering {
                    SecureField(L10n.tr("Confirm password"), text: $confirmation)
                        .textContentType(.newPassword)
                        .focused($loginFocus, equals: .confirmation)
                        .usageField(isFocused: loginFocus == .confirmation)
                }
            }
            if registering {
                Text(L10n.tr("Use 3–32 letters or digits. You can also use _ and - after the first character. Use at least 12 characters for your password."))
                    .font(.caption)
                    .foregroundStyle(UsagePalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if !confirmation.isEmpty && password != confirmation {
                    Text(L10n.tr("The passwords do not match."))
                        .font(.caption)
                        .foregroundStyle(UsagePalette.warning)
                }
            }

            SyncOptions(role: roleBinding, deviceName: $deviceName)
            HStack(spacing: 10) {
                Spacer()
                if sync.isAuthenticating { ProgressView().controlSize(.small) }
                Button(action: submit) {
                    Label(submitTitle, systemImage: "arrow.right.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(minHeight: 32)
                        .padding(.horizontal, 4)
                }
                    .buttonStyle(UsageButtonStyle(.primary))
                    .disabled(!canSubmit)
            }
        }
        .disabled(sync.isAuthenticating)
        .onKeyPress(keys: [.tab], phases: .down) { key in
            guard key.modifiers.subtracting([.shift, .capsLock]).isEmpty else { return .ignored }
            switch (loginFocus, key.modifiers.contains(.shift)) {
            case (.account, false): loginFocus = .password
            case (.password, true): loginFocus = .account
            case (.password, false) where registering: loginFocus = .confirmation
            case (.confirmation, true): loginFocus = .password
            default: return .ignored
            }
            return .handled
        }
        .onSubmit(submit)
        .onChange(of: registering) { _, _ in confirmation = "" }
    }

    private var submitTitle: String {
        if role.sharesUsage {
            return L10n.tr(registering ? "Create Account and Enable Sync" : "Sign In and Enable Sync")
        }
        return registering ? cloudText("Create account and view usage", "注册并查看用量")
                           : cloudText("Sign in and view usage", "登录并查看用量")
    }

    private var canSubmit: Bool {
        !address.isEmpty && !manager.busy && !sync.isAuthenticating && !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !password.isEmpty && (!registering || password == confirmation)
    }

    private func submit() {
        guard canSubmit else { return }
        let enteredPassword = password
        let creatingAccount = registering
        Task {
            await sync.authenticate(
                server: address, account: account, password: enteredPassword,
                role: role, name: deviceName, registering: creatingAccount
            )
            if sync.connection != nil {
                password = ""
                confirmation = ""
                registering = false
                selectedRole = nil
            }
        }
    }

    private func connected(_ connection: CloudSyncConnection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: sync.errorMessage == nil ? "checkmark.icloud.fill" : "exclamationmark.icloud")
                    .font(.title2)
                    .foregroundStyle(sync.errorMessage == nil ? UsagePalette.accent : UsagePalette.warning)
                VStack(alignment: .leading, spacing: 3) {
                    Text(connection.account)
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text(connection.role.title)
                        if let lastSyncAt = sync.lastSyncAt {
                            Text("·")
                            Text(L10n.tr("Last sync"))
                            Text(lastSyncAt, style: .relative)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(UsagePalette.muted)
                }
                Spacer()
                if sync.isSyncing { ProgressView().controlSize(.small) }
                Button(connection.role.sharesUsage ? L10n.tr("Sync now") : cloudText("Refresh", "刷新用量"), action: sync.requestSync)
                    .buttonStyle(UsageButtonStyle(.secondary))
                    .disabled(sync.isSyncing || sync.isSigningOut)
            }
            Text(connection.origin.absoluteString)
                .font(.caption)
                .foregroundStyle(UsagePalette.muted)
                .textSelection(.enabled)
            UsageDivider()
            HStack {
                Text(L10n.tr("Sync mode"))
                UsageSegments(label: L10n.tr("Sync mode"), selection: Binding(
                    get: { connection.role },
                    set: { next in Task { await sync.changeRole(to: next) } }
                ), options: CloudSyncRole.allCases, title: { $0.title })
                if sync.isChangingRole { ProgressView().controlSize(.small) }
            }
            .disabled(sync.isSigningOut)
            Text(connection.role.detail)
                .font(.caption).foregroundStyle(UsagePalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            UsageDivider()
            HStack {
                Toggle(L10n.tr("Mac notifications"), isOn: Binding(
                    get: { sync.nativeNotifications },
                    set: { enabled in Task { await sync.setNativeNotifications(enabled) } }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                Spacer()
                Button(L10n.tr("Sign Out")) { Task { await sync.signOut() } }
                    .buttonStyle(UsageButtonStyle(.secondary))
                    .disabled(sync.isSigningOut)
            }
        }
    }

    private var phoneGuide: some View {
        let server = sync.connection?.origin.absoluteString ?? address
        let origin = (try? CloudSyncClient.origin(from: server)).flatMap {
            $0.scheme?.lowercased() == "https" ? $0 : nil
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L10n.tr("Check your quota on your phone"), systemImage: "iphone")
                    .font(.headline)
                Spacer()
                if let origin {
                    Link(destination: origin) {
                        Label(L10n.tr("Open in browser"), systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(UsageButtonStyle(.compact))
                    .help(origin.absoluteString)
                }
            }
            if let origin {
                HStack(spacing: 16) {
                    MobileQRCode(origin: origin)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.tr("Scan the code and use the same account as on this Mac."))
                        Text(L10n.tr("Android · Download the app, sign in, then add the AI Bell widget to your home screen."))
                        Text(L10n.tr("iPhone · In Safari, tap Share → Add to Home Screen. Open the new icon, sign in and turn on notifications."))
                    }
                    .font(.callout)
                    .foregroundStyle(UsagePalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text(L10n.tr("Use an HTTPS address to open this page on your phone."))
                    .font(.callout)
                    .foregroundStyle(UsagePalette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SyncOptions: View {
    @Binding var role: CloudSyncRole
    @Binding var deviceName: String
    @FocusState private var editingDevice: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            UsageDivider()
            Text(L10n.tr("Advanced")).font(.callout.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text(L10n.tr("Device name"))
                    TextField(L10n.tr("Device name"), text: $deviceName)
                        .focused($editingDevice)
                        .usageField(isFocused: editingDevice)
                }
                GridRow {
                    Text(L10n.tr("Sync mode"))
                    UsageSegments(label: L10n.tr("Sync mode"), selection: $role,
                                  options: CloudSyncRole.allCases, title: { $0.title })
                }
            }
            Text(role.detail)
                .font(.caption)
                .foregroundStyle(UsagePalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

private struct MobileQRCode: View {
    private static let context = CIContext()
    let origin: URL

    var body: some View {
        if let image = Self.image(for: origin) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 108, height: 108)
                .padding(12)
                .background(.white, in: .rect(cornerRadius: 12))
        }
    }

    private static func image(for origin: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(origin.absoluteString.utf8)
        guard let output = filter.outputImage else { return nil }
        // Scale whole QR modules before SwiftUI rasterizes the code on non-Retina displays.
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        return context.createCGImage(scaled, from: scaled.extent)
    }
}
