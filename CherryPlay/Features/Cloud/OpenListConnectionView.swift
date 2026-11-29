import SwiftUI

/// 单份OpenList连接的草稿、主动测试与保存，不创建作品或改动媒体。
struct OpenListConnectionView: View {
    var targetWork: Work? = nil
    var browserMode: OpenListBrowserView.Mode = .associate
    var onAssociated: ((Work) -> Void)? = nil
    var onImportFinished: (() -> Void)? = nil
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.setPlaybackInputActive) private var setPlaybackInputActive
    @State private var connection = OpenListConnection()
    @State private var savedConnection: OpenListConnection?
    @State private var loaded = false
    @State private var testing = false
    @State private var task: Task<Void, Never>?
    @State private var status: String?
    @State private var error: String?
    @FocusState private var focusedField: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                field("OpenList 地址", key: "address") {
                    TextField("https://服务器地址/", text: $connection.address)
                        .keyboardType(.URL).textContentType(.URL)
                }
                field("用户名 · 可选", key: "username") {
                    TextField("用户名", text: $connection.username).textContentType(.username)
                }
                field("密码 · 可选", key: "password") {
                    SecureField("密码", text: $connection.password).textContentType(.password)
                }
                field("起始文件夹", key: "rootPath") {
                    TextField("/", text: $connection.rootPath)
                }
                VStack(alignment: .leading, spacing: 8) {
                    note("填写 OpenList 站点地址，不需要添加 /dav/。文件夹路径从账号可访问的根目录开始。")
                    if connection.address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http://") {
                        note("HTTP 请仅用于可信局域网或已连接的加密私人组网。")
                    }
                }
                Button(action: test) {
                    Text(testing ? "取消测试" : "测试连接")
                        .font(.system(size: 16)).foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.palette.accent, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).disabled(!loaded).accessibilityIdentifier("openlist.test")
                if let savedConnection {
                    NavigationLink { [savedConnection, targetWork, browserMode, onAssociated, onImportFinished] in
                        OpenListBrowserView(connection: savedConnection, targetWork: targetWork, mode: browserMode, onAssociated: onAssociated, onImportFinished: onImportFinished)
                    } label: {
                        Text("浏览文件夹").font(.system(size: 16))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(theme.palette.accent.opacity(0.10), in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(testing || connection != savedConnection)
                        .accessibilityIdentifier("openlist.browse")
                    if connection != savedConnection { note("保存修改后可浏览文件夹。") }
                }
                if testing {
                    ProgressView("正在连接…").font(.system(size: 13))
                }
                if let status { note(status).accessibilityIdentifier("openlist.status") }
                if let error { note(error).accessibilityIdentifier("openlist.error") }
            }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("OpenList 配置").font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                }.accessibilityLabel("返回").accessibilityIdentifier("openlist.back")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: save) {
                    PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                }.disabled(testing || !loaded).accessibilityLabel("保存连接").accessibilityIdentifier("openlist.save")
            }
        }
        .task {
            guard !loaded else { return }
            do { if let saved = try OpenListConnectionStore.load() { connection = saved; savedConnection = saved; try OpenListConnectionStore.save(saved) } }
            catch { self.error = error.localizedDescription }
            loaded = true
        }
        .onChange(of: connection) { _, _ in status = nil; error = nil }
        .onChange(of: focusedField) { _, field in setPlaybackInputActive(field != nil) }
        .onDisappear { task?.cancel(); setPlaybackInputActive(false) }
    }

    private func field<Content: View>(_ label: String, key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).frame(minHeight: 16)
            content().font(.system(size: 16)).textFieldStyle(.plain)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focusedField, equals: key).submitLabel(.done).onSubmit { focusedField = nil }
                .disabled(testing || !loaded)
                .padding(.horizontal, 20).frame(minHeight: 52)
                .background {
                    if theme == .day { RoundedRectangle(cornerRadius: 14).fill(.white) }
                    else { HomeSettingsCardSurface(radius: 14) }
                }.accessibilityIdentifier("openlist." + key)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        focusedField = nil
        do {
            var saved = connection
            saved.address = try connection.endpoint().absoluteString
            try OpenListConnectionStore.save(saved)
            savedConnection = saved
            connection = saved
            error = nil
            status = "连接配置已保存在本机。"
        } catch { status = nil; self.error = error.localizedDescription }
    }

    private func test() {
        if testing { task?.cancel(); return }
        focusedField = nil; status = nil; error = nil; testing = true
        let draft = connection
        task = Task {
            defer { testing = false }
            do {
                try await OpenListClient(connection: draft).test()
                try Task.checkCancellation()
                status = "连接成功，文件夹可读取。"
            } catch is CancellationError { status = "已取消测试。" }
            catch let error as URLError where error.code == .cancelled { status = "已取消测试。" }
            catch let error as OpenListError { self.error = error.localizedDescription }
            catch let error as URLError {
                switch error.code {
                case .timedOut: self.error = "连接超时，请检查地址和服务器是否已启动。"
                case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost:
                    self.error = "无法连接服务器。局域网连接请确认手机和 Mac 在同一个 Wi-Fi，并允许本 App 访问本地网络。"
                case .appTransportSecurityRequiresSecureConnection:
                    self.error = "系统未允许此 HTTP 地址，请使用有效 HTTPS 地址；局域网可使用 Mac 的 .local 名称。"
                case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
                    self.error = "服务器的 HTTPS 证书无法验证，请检查服务端证书。"
                default: self.error = "网络连接失败，请检查地址和服务器后重试。"
                }
            } catch { self.error = "未能完成连接测试，请稍后重试。" }
        }
    }
}
