import SwiftUI

/// 统一管理首页模块；保存后生效，取消保留原顺序、开关和已有编辑内容。
struct HomeModuleSettingsView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(HomeModulePreferences.key) private var saved = ""
    @AppStorage(HomeModulePreferences.hiddenKey) private var savedHidden = ""
    @AppStorage(HomeHeaderPreferences.enabledKey) private var savedHeaderEnabled = true
    @AppStorage(HomeGreetingPreferences.key) private var savedGreeting = ""
    @AppStorage(HomeGreetingPreferences.landscapeKey) private var legacyGreeting = ""
    @State private var draft = HomeModulePreferences.selectableModules
    @State private var headerEnabled = true
    @State private var hidden: Set<HomeModulePreferences.Module> = []
    @State private var loaded = false
    @State private var editing: HomeModulePreferences.Module?
    @ScaledMetric(relativeTo: .body) private var tileHeight = 80.0
    @State private var error: String?
    @State private var tileFrames: [HomeModulePreferences.Module: CGRect] = [:]
    @State private var dragging: HomeModulePreferences.Module?
    @State private var dragCenter = CGPoint.zero
    @State private var dragStartCenter: CGPoint?
    @GestureState private var dragGestureActive = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeading("首页内容")
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        ForEach(visibleModules) { module in
                            ZStack {
                                moduleTile(module)
                                    .scaleEffect(dragging == module ? 1.03 : 1)
                                    .shadow(color: theme.palette.primaryText.opacity(dragging == module ? 0.16 : 0), radius: 12, y: 6)
                                    .offset(dragOffset(for: module))
                                    .transaction { transaction in
                                        if dragging == module { transaction.animation = nil }
                                    }
                            }
                            .zIndex(dragging == module ? 1 : 0)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: HomeModuleTileFrames.self,
                                                           value: [module: geometry.frame(in: .named("home.module.board"))])
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: tileHeight * 3 + 16, alignment: .topLeading)
                    .overlay {
                        if visibleModules.isEmpty {
                            Text("从下方加入首页内容")
                                .font(.system(size: 13))
                                .foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                    .coordinateSpace(name: "home.module.board")
                    .onPreferenceChange(HomeModuleTileFrames.self) { tileFrames = $0 }
                    .padding(8)
                    .background { sectionBackdrop }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("home.modules.contentBoard")
                }
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeading("可选模块")
                    // 以全部标签测量固定占位，显隐变化不拉伸间距或移动下方按钮。
                    LazyVGrid(columns: tagColumns, alignment: .leading, spacing: 0) {
                        ForEach(HomeModulePreferences.selectableModules) { module in
                            availableModuleButton(module)
                        }
                    }
                    .hidden()
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
                    .overlay(alignment: .topLeading) {
                        LazyVGrid(columns: tagColumns, alignment: .leading, spacing: 0) {
                            ForEach(availableModules) { module in
                                availableModuleButton(module)
                            }
                        }
                    }
                    // 点击槽上下各多6px；抵消首尾空白，让可见标签距外框均为8px。
                    .padding(.vertical, -6)
                    .padding(8)
                    .background { sectionBackdrop }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("home.modules.availableBoard")
                }
                Button {
                    draft = HomeModulePreferences.selectableModules
                    headerEnabled = true
                    hidden = [.greeting]
                } label: {
                    Text("恢复默认")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.palette.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.modules.reset")
                .accessibilityHint("恢复默认顺序与模块显隐，点勾号后保存")
            }
            .padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
            .playbackContentPadding()
        }
        .scrollDisabled(dragging != nil)
        .onChange(of: dragGestureActive) { _, active in
            if !active { finishDragging() }
        }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .font(.system(size: 16, weight: .regular))
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("首页模块").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: {
                    toolbarSymbol("xmark")
                }
                .accessibilityLabel("取消")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { save() } label: {
                    toolbarSymbol("checkmark")
                }
                .accessibilityLabel("保存")
                .accessibilityIdentifier("home.modules.save")
            }
        }
        .onAppear {
            guard !loaded else { return }
            draft = HomeModulePreferences.read(saved)
            hidden = HomeModulePreferences.hidden(savedHidden)
            headerEnabled = HomeModulePreferences.headerEnabled(savedHeaderEnabled, legacyHidden: savedHidden)
            hidden.remove(.header)
            let greeting = HomeGreetingPreferences.readForHome(savedGreeting, legacy: legacyGreeting)
            if !greeting.enabled { hidden.insert(.greeting) }
            loaded = true
        }
        .navigationDestination(item: $editing) { module in
            if module == .header {
                HomeHeaderSettingsView()
            } else if module == .greeting {
                HomeGreetingSettingsView(initialEnabled: !hidden.contains(.greeting)) { enabled in
                    editorSaved(.greeting, enabled: enabled)
                }
            }
        }
        .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func toolbarSymbol(_ symbol: String) -> some View {
        PageActionSymbol(symbol: symbol, nightColor: .primary).frame(width: 44, height: 44)
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
    }

    private var tagColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    }

    private var visibleModules: [HomeModulePreferences.Module] { [.header] + draft.filter { !hidden.contains($0) } }
    private var availableModules: [HomeModulePreferences.Module] { draft.filter { hidden.contains($0) } }

    private var sectionBackdrop: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(theme.palette.accent.opacity(0.045))
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title).font(.system(size: 13))
        .foregroundStyle(theme.palette.secondaryText)
        .frame(height: 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.modules.heading." + title)
        .accessibilityAddTraits(.isHeader)
    }

    private func availableModuleButton(_ module: HomeModulePreferences.Module) -> some View {
        Button {
            draft.removeAll { $0 == module }
            draft.append(module)
            hidden.remove(module)
        } label: {
            Text(moduleTitle(module))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(theme.palette.accent.opacity(theme == .day ? 0.16 : 0.18),
                            in: RoundedRectangle(cornerRadius: 8))
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("加入" + moduleTitle(module))
        .accessibilityIdentifier("home.modules.add." + module.rawValue)
    }

    private func moduleTile(_ module: HomeModulePreferences.Module) -> some View {
        Text(stackedTitle(moduleTitle(module)))
            .font(.system(size: 17, weight: .bold, design: .rounded))
            .lineSpacing(2)
            .multilineTextAlignment(.leading)
            .foregroundStyle(theme.palette.primaryText.opacity(0.78))
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .frame(height: tileHeight)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .background { HomeSettingsCardSurface(radius: 8) }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: moduleSilhouette(module))
                .font(.system(size: 52, weight: .regular))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(theme.palette.accent.opacity(theme == .day ? 0.05 : 0.035))
                .frame(width: 56, height: 56)
                .offset(x: 6, y: 8)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            Button {
                if module == .header { headerEnabled.toggle() }
                else { hidden.insert(module) }
            } label: {
                Group {
                    if module == .header {
                        Circle().strokeBorder(lineWidth: 1.2)
                            .overlay {
                                if headerEnabled { Circle().fill().padding(3) }
                            }
                            .frame(width: 16, height: 16)
                    } else {
                        SettingsSymbol(symbol: "xmark", size: 10, weight: .regular)
                    }
                }
                    .frame(width: 20, height: 20)
                    .background(theme.palette.primaryText.opacity(0.06), in: Circle())
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(module == .header && headerEnabled ? theme.palette.accent : theme.palette.secondaryText)
            .accessibilityLabel(module == .header ? "显示首页题头" : "移除" + moduleTitle(module))
            .accessibilityValue(module == .header ? (headerEnabled ? "已开启" : "已关闭") : "")
            .accessibilityIdentifier(module == .header ? "home.modules.headerEnabled" : "home.modules.toggle." + module.rawValue)
        }
        .overlay(alignment: .bottomTrailing) {
            if module == .header || module == .greeting {
                Button {
                    editing = module
                } label: {
                    SettingsSymbol(symbol: "pencil", size: 10, weight: .regular)
                        .frame(width: 20, height: 20)
                        .background(theme.palette.primaryText.opacity(0.06), in: Circle())
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.palette.secondaryText)
                .accessibilityLabel("管理" + moduleTitle(module))
            }
        }
        .highPriorityGesture(reorderGesture(for: module), including: module == .header ? .none : .all)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "上移") { move(module, by: -1) }
        .accessibilityAction(named: "下移") { move(module, by: 1) }
    }

    private func moduleSilhouette(_ module: HomeModulePreferences.Module) -> String {
        switch module {
        case .header: "house.fill"
        case .greeting: "person.fill"
        case .continuing: "play.fill"
        case .duty: "calendar"
        case .invitation: "heart.fill"
        case .newcomer: "sparkles"
        case .ranking: "crown.fill"
        case .reunion: "clock.arrow.circlepath"
        case .later: "bookmark.fill"
        }
    }

    // 仅缩短本管理页的名称，首页模块标题与持久化标识保持原有值。
    private func moduleTitle(_ module: HomeModulePreferences.Module) -> String {
        module == .ranking ? "我的指名" : module.title
    }

    private func stackedTitle(_ title: String) -> String {
        let characters = Array(title)
        return stride(from: 0, to: characters.count, by: 2)
            .map { String(characters[$0..<min($0 + 2, characters.count)]) }
            .joined(separator: "\n")
    }

    private func dragOffset(for module: HomeModulePreferences.Module) -> CGSize {
        guard dragging == module, let frame = tileFrames[module] else { return .zero }
        return CGSize(width: dragCenter.x - frame.midX, height: dragCenter.y - frame.midY)
    }

    // 页内手势只调整草稿，不创建系统拖放会话或“复制”加号。
    private func reorderGesture(for module: HomeModulePreferences.Module) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("home.module.board"))
            .updating($dragGestureActive) { _, active, _ in active = true }
            .onChanged { movement in
                guard module != .header else { return }
                if dragging == nil {
                    guard let frame = tileFrames[module] else { return }
                    dragging = module
                    dragCenter = CGPoint(x: frame.midX, y: frame.midY)
                }
                guard let source = dragging, let origin = tileFrames[source] else { return }
                // 手指与方块中心保留最初的偏移，交换位置后仍跟随同一个触点。
                if dragStartCenter == nil {
                    dragStartCenter = CGPoint(x: origin.midX, y: origin.midY)
                }
                guard let start = dragStartCenter else { return }
                dragCenter = CGPoint(x: start.x + movement.translation.width, y: start.y + movement.translation.height)
                guard let target = visibleModules.first(where: { $0 != .header && $0 != source && tileFrames[$0]?.contains(dragCenter) == true }),
                      let from = draft.firstIndex(of: source), let to = draft.firstIndex(of: target) else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    draft.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
                }
            }
            .onEnded { _ in finishDragging() }
    }

    private func finishDragging() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { dragging = nil }
        dragStartCenter = nil
    }

    private func move(_ module: HomeModulePreferences.Module, by offset: Int) {
        guard module != .header else { return }
        let visible = visibleModules.filter { $0 != .header }
        guard let index = visible.firstIndex(of: module), visible.indices.contains(index + offset),
              let from = draft.firstIndex(of: module), let to = draft.firstIndex(of: visible[index + offset]) else { return }
        draft.swapAt(from, to)
    }

    private func editorSaved(_ module: HomeModulePreferences.Module, enabled: Bool) {
        if enabled { hidden.remove(module) } else { hidden.insert(module) }
        // 子页保存只同步自己的显隐，不提交管理页其余未保存的顺序和开关。
        var persisted = HomeModulePreferences.hidden(savedHidden)
        if enabled { persisted.remove(module) } else { persisted.insert(module) }
        do { savedHidden = try HomeModulePreferences.encodedHidden(persisted) }
        catch { self.error = error.localizedDescription }
    }

    private func save() {
        do {
            // 全部编码成功后再写入；仅改变问候开关，不丢弃人物、文案或图片。
            let order = try HomeModulePreferences.encoded(draft)
            let visibility = try HomeModulePreferences.encodedHidden(hidden)
            var greeting = HomeGreetingPreferences.readForHome(savedGreeting, legacy: legacyGreeting)
            greeting.enabled = !hidden.contains(.greeting)
            let greetingValue = try greeting.encoded()
            saved = order; savedHidden = visibility
            savedHeaderEnabled = headerEnabled
            savedGreeting = greetingValue
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

/// 只记录固定网格槽位；拖动中的视觉偏移不参与命中区域计算。
private struct HomeModuleTileFrames: PreferenceKey {
    static let defaultValue: [HomeModulePreferences.Module: CGRect] = [:]
    static func reduce(value: inout [HomeModulePreferences.Module: CGRect], nextValue: () -> [HomeModulePreferences.Module: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
