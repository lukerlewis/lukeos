import SwiftUI

/// Content: Luke's packages (ideas he's making into posts and videos), fresh ideas from Claude, and Radar.
struct ContentScreen: View {
    enum Tab: String, CaseIterable { case packages = "Packages", ideas = "Ideas", radar = "Radar" }

    @State private var tab: Tab = .packages
    @State private var home: ContentHome?
    @State private var query = ""
    @State private var naming = false
    @State private var newName = ""
    @State private var reading: RadarStory?
    @State private var openPackage: String?

    private var packages: [PackageSummary] {
        (home?.packages ?? []).filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || ($0.source ?? "").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            Section {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { t in
                        Text(t == .ideas && !(home?.ideas.isEmpty ?? true) ? "Ideas \(home!.ideas.count)" : t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .controlRow()
            }
            switch tab {
            case .packages: packagesList
            case .ideas: ideasList
            case .radar: radarList
            }
        }
        .listStyle(.insetGrouped)
        .pageBackground()
        .navigationTitle("Content")
        .searchable(text: $query, prompt: "Search packages")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { newName = ""; naming = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("New package")
            }
        }
        .alert("New package", isPresented: $naming) {
            TextField("What's the idea?", text: $newName)
            Button("Add") { Task { await create() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Claude will suggest thumbnails, titles and outlines.") }
        .navigationDestination(item: $openPackage) { PackageScreen(packageId: $0) }
        .fullScreenCover(item: $reading) { story in
            StorySheet(story: story, onPackage: { await package(story) }, onDismiss: { await dismiss(story) })
        }
        .task { await load() }
        .refreshable { await load() }
    }

    // MARK: Packages

    @ViewBuilder private var packagesList: some View {
        Section {
            if home != nil, packages.isEmpty {
                EmptyNote(text: query.isEmpty ? "No packages yet." : "No packages match.", symbol: "film.stack").listRowBackground(Color.clear)
            }
            ForEach(packages) { p in
                NavigationLink(value: MoreRoute.package(p.id)) { PackageRowView(pkg: p) }
                    .cardRow()
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            home?.packages.removeAll { $0.id == p.id }
                            Task { await Repo.change("delete_package", ["id": .string(p.id)]) }
                            Toasts.shared.show("Package deleted") {
                                Task { await Repo.change("delete_package", ["id": .string(p.id), "undo": true]); await load() }
                            }
                        }
                    }
            }
        }
    }

    // MARK: Ideas

    @ViewBuilder private var ideasList: some View {
        Section {
            if home?.asks.contains(where: { $0.about == "ideas" }) == true {
                WaitingLine()
            } else {
                Button { Task { await ask("ideas") } } label: { Label("More ideas", systemImage: "sparkles") }
                    .textStyle(.control, color: .text)
            }
        }
        .cardRow()
        if let ideas = home?.ideas {
            if ideas.isEmpty { Section { EmptyNote(text: "No fresh ideas right now.", symbol: "sparkles").listRowBackground(Color.clear) } }
            ForEach(ideas) { p in
                Section {
                    VStack(alignment: .leading, spacing: Space.m) {
                        Button { openPackage = p.id } label: {
                            VStack(alignment: .leading, spacing: Space.m) {
                                ThumbTile(text: p.thumbnail?.text ?? p.title, tone: p.thumbnail?.tone ?? "dark", fontSize: 30)
                                Text(p.title).textStyle(.heading, medium: true, color: .ink).multilineTextAlignment(.leading)
                            }
                        }
                        .buttonStyle(.plain)
                        if p.source != nil || p.why != nil {
                            Text([p.source, p.why].compactMap { $0 }.joined(separator: " · ")).textStyle(.meta, color: .mutedText)
                        }
                        HStack(spacing: Space.s) {
                            Button { Task { await save(p) } } label: { Label("Save", systemImage: "bookmark").frame(maxWidth: .infinity) }
                                .buttonStyle(.borderedProminent).tint(Color.ink)
                            Button { Task { await turnDown(p) } } label: { Text("Not for me").frame(maxWidth: .infinity) }
                                .buttonStyle(.bordered).tint(Color.subtleText)
                        }
                        .controlSize(.large)
                        .font(.geist(.control, medium: true))
                    }
                    .padding(.vertical, Space.s)
                }
            }
        }
    }

    // MARK: Radar

    @ViewBuilder private var radarList: some View {
        Section {
            if home?.asks.contains(where: { $0.about == "radar" }) == true {
                WaitingLine()
            } else {
                Button { Task { await ask("radar") } } label: { Label("More stories", systemImage: "sparkles") }
                    .textStyle(.control, color: .text)
            }
        }
        .cardRow()
        Section {
            if let radar = home?.radar, radar.isEmpty { EmptyNote(text: "Nothing on Radar yet.", symbol: "dot.radiowaves.left.and.right").listRowBackground(Color.clear) }
            ForEach(home?.radar ?? []) { s in
                Button { reading = s } label: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack {
                            Text(s.category).textStyle(.meta, color: .mutedText)
                            Spacer()
                            Text(Stamp.relative(s.storyAt)).textStyle(.meta, color: .mutedText)
                        }
                        Text(s.headline).textStyle(.control, medium: true, color: .ink).multilineTextAlignment(.leading)
                        if s.packageId != nil { Tag(text: "Packaged") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .cardRow()
            }
        }
    }

    // MARK: Changes

    private func load() async {
        if home == nil, let c = await Repo.cached("get_content", as: ContentHome.self) { home = c }
        if let f = try? await Repo.fetch("get_content", as: ContentHome.self) { home = f }
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let p = try? await Repo.create("create_package", ["title": .string(name), "stage": "saved"], as: ContentPackage.self) else { return }
        await Repo.change("ask_claude_for_content", ["about": "package", "id": .string(p.id)])
        openPackage = p.id
        await load()
    }

    private func ask(_ about: String) async {
        await Repo.change("ask_claude_for_content", ["about": .string(about)])
        await load()
    }

    private func save(_ p: PackageSummary) async {
        withAnimation(.snappy) { home?.ideas.removeAll { $0.id == p.id } }
        await Repo.change("update_package", ["id": .string(p.id), "stage": "saved"])
        Toasts.shared.show("Saved to Packages")
        await load()
    }

    private func turnDown(_ p: PackageSummary) async {
        withAnimation(.snappy) { home?.ideas.removeAll { $0.id == p.id } }
        await Repo.change("turn_down_idea", ["id": .string(p.id)])
        Toasts.shared.show("Turned down") {
            Task { await Repo.change("turn_down_idea", ["id": .string(p.id), "undo": true]); await load() }
        }
    }

    private func package(_ s: RadarStory) async {
        if let id = s.packageId { reading = nil; openPackage = id; return }
        guard let p = try? await Repo.create("package_radar_story", ["id": .string(s.id)], as: ContentPackage.self) else { return }
        reading = nil
        openPackage = p.id
        await load()
    }

    private func dismiss(_ s: RadarStory) async {
        reading = nil
        home?.radar.removeAll { $0.id == s.id }
        await Repo.change("dismiss_radar_story", ["id": .string(s.id)])
        Toasts.shared.show("Taken off Radar") {
            Task { await Repo.change("dismiss_radar_story", ["id": .string(s.id), "undo": true]); await load() }
        }
    }
}

struct PackageRowView: View {
    var pkg: PackageSummary
    var body: some View {
        HStack(spacing: Space.m) {
            ThumbTile(text: pkg.thumbnail?.text ?? "", tone: pkg.thumbnail?.tone ?? "light", fontSize: 7, radius: 6)
                .frame(width: 64)
                .opacity(pkg.thumbnail == nil ? 0.6 : 1)
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.line) {
                    if pkg.isNew { UnreadDot() }
                    Text(pkg.title).textStyle(.control, medium: true, color: .ink).lineLimit(2)
                    ClaudeMark(madeBy: pkg.madeBy)
                }
                HStack(spacing: Space.s) {
                    ProgressDots(progress: pkg.progress)
                    Text(pkg.waiting > 0 ? "Claude's on it" : pkg.progress.next).textStyle(.meta, color: .mutedText)
                    Spacer(minLength: 0)
                    Text(Stamp.relative(pkg.updatedAt)).textStyle(.meta, color: .mutedText)
                }
            }
        }
    }
}

/// A Radar story, read full screen.
struct StorySheet: View {
    var story: RadarStory
    var onPackage: () async -> Void
    var onDismiss: () async -> Void
    @Environment(\.dismiss) private var close
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text("\(story.category) · \(Stamp.relative(story.storyAt))").textStyle(.meta, color: .mutedText)
                    Text(story.headline).textStyle(.section, medium: true, color: .ink)
                    ForEach(story.summary.components(separatedBy: "\n\n"), id: \.self) { p in
                        Text(p).textStyle(.body, color: .text)
                    }
                    if !story.why.isEmpty {
                        (Text("Why it matters: ").font(.geist(.preview, medium: true)).foregroundStyle(Color.ink) + Text(story.why).font(.geist(.preview)).foregroundStyle(Color.text))
                            .padding(Space.m)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.muted, in: RoundedRectangle(cornerRadius: Radius.container))
                    }
                    VStack(spacing: 0) {
                        ForEach(story.links, id: \.url) { l in
                            Divider()
                            Button { if let u = URL(string: l.url) { openURL(u) } } label: {
                                HStack {
                                    Text(l.title).textStyle(.preview, color: .text).multilineTextAlignment(.leading)
                                    Spacer()
                                    if let site = l.site { Text(site).textStyle(.meta, color: .mutedText) }
                                    Image(systemName: "arrow.up.right").foregroundStyle(Color.icon)
                                }
                                .frame(minHeight: Size.tap)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, 120)
            }
            .pageBackground()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { close() } label: { Image(systemName: "chevron.down") }.accessibilityLabel("Close")
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: Space.s) {
                    Button { Task { await onPackage() } } label: {
                        Label(story.packageId == nil ? "Package this" : "Open its package", systemImage: "sparkles").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(Color.ink)
                    if story.packageId == nil {
                        Button { Task { await onDismiss() } } label: { Text("Not for me").frame(maxWidth: .infinity) }
                            .buttonStyle(.glass)
                    }
                }
                .controlSize(.large)
                .font(.geist(.control, medium: true))
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.s)
            }
        }
    }
}
