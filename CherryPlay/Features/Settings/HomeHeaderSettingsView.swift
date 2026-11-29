import SwiftUI

/// 草稿先在原样题头中预览，保存后才更新首页。
struct HomeHeaderSettingsView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.setPlaybackInputActive) private var setPlaybackInputActive
    @AppStorage(HomeHeaderPreferences.titleKey) private var savedTitle = "Cherry"
    @AppStorage(HomeHeaderPreferences.greetingKey) private var savedGreeting = "欢迎回来。"
    @AppStorage(HomeHeaderPreferences.invitationKey) private var savedInvitation = "今天...想见谁呢？"
    @State private var title = "Cherry"
    @State private var greeting = "欢迎回来。"
    @State private var invitation = "今天...想见谁呢？"
    @State private var loaded = false
    @FocusState private var focusedField: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HomeWelcomeBanner(title: title, greeting: greeting, invitation: invitation, usesSettingsFontTrial: true)
                    .coordinateSpace(name: "homeScroll")
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(8)
                    .background {
                        RoundedRectangle(cornerRadius: 24)
                            .fill(theme.palette.accent.opacity(0.045))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("首页题头预览")
                    .accessibilityValue("\(title)，\(greeting)，\(invitation)")
                    .accessibilityIdentifier("home.header.preview")
                VStack(alignment: .leading, spacing: 24) {
                    editor("大标题", text: $title, key: HomeHeaderPreferences.titleKey)
                    editor("第一句欢迎词", text: $greeting, key: HomeHeaderPreferences.greetingKey)
                    editor("第二句欢迎词", text: $invitation, key: HomeHeaderPreferences.invitationKey)
                }
                Button {
                    focusedField = nil
                    title = "Cherry"; greeting = "欢迎回来。"; invitation = "今天...想见谁呢？"
                } label: {
                    Text("恢复默认")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.palette.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.header.reset")
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 20)
            .frame(maxWidth: 640).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: focusedField) { _, field in setPlaybackInputActive(field != nil) }
        .onDisappear { setPlaybackInputActive(false) }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .font(.system(size: 16, weight: .regular))
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("首页题头").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .cancellationAction) { cancelButton }
            ToolbarItem(placement: .topBarTrailing) { saveButton }
        }
        .onAppear {
            guard !loaded else { return }
            title = savedTitle; greeting = savedGreeting; invitation = savedInvitation; loaded = true
        }
    }

    private var cancelButton: some View {
        Button { dismiss() } label: { toolbarIcon("xmark") }
            .accessibilityLabel("取消")
            .accessibilityIdentifier("home.header.cancel")
    }

    private var saveButton: some View {
        Button {
            savedTitle = HomeHeaderPreferences.normalized(title, for: HomeHeaderPreferences.titleKey)
            savedGreeting = HomeHeaderPreferences.normalized(greeting, for: HomeHeaderPreferences.greetingKey)
            savedInvitation = HomeHeaderPreferences.normalized(invitation, for: HomeHeaderPreferences.invitationKey)
            dismiss()
        } label: { toolbarIcon("checkmark") }
            .accessibilityLabel("保存")
            .accessibilityIdentifier("home.header.save")
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        PageActionSymbol(symbol: symbol, nightColor: .primary)
            .frame(width: 44, height: 44)
    }

    private func caption(_ text: String, identifier: String) -> some View {
        Text(text).font(.system(size: 13, weight: .regular))
            .foregroundStyle(theme.palette.secondaryText)
            .frame(height: 16, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(identifier)
    }

    private func editor(_ label: String, text: Binding<String>, key: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            caption(label, identifier: "home.header.caption." + key)
            TextField(HomeHeaderPreferences.defaults[key] ?? "", text: text)
                .textFieldStyle(.plain)
                .focused($focusedField, equals: key)
                .submitLabel(.done)
                .onSubmit { focusedField = nil }
                .padding(.horizontal, 20)
                .frame(minHeight: 52)
                .background {
                    if theme == .day {
                        RoundedRectangle(cornerRadius: 14).fill(.white)
                    } else {
                        HomeSettingsCardSurface(radius: 14)
                    }
                }
                .accessibilityIdentifier("home.header.field." + key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onChange(of: text.wrappedValue) {
                    let limited = String(text.wrappedValue.prefix(HomeHeaderPreferences.limits[key] ?? 100))
                    if limited != text.wrappedValue { text.wrappedValue = limited }
                }
        }
    }
}
