import SwiftUI

/// Content: Luke's packages (ideas he's making into posts and videos), fresh ideas from Claude, and Radar.
struct ContentPage: View {
    enum Tab: String, CaseIterable { case packages = "Packages", ideas = "Ideas", radar = "Radar" }

    @Environment(AppModel.self) private var app
    @AppStorage("contentTab") private var tab: Tab = .packages
    @State private var home: ContentHome?
    @State private var query = ""
    @State private var naming = false
    @State private var newName = ""
    @State private var askClaude = true
    @State private var reading: String?
    @State private var category: String?

    private var packages: [PackageSummary] {
        (home?.packages ?? []).filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || ($0.source ?? "").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        Group {
            switch tab {
            case .packages: PageScroll { packagesList }
            case .ideas: PageScroll(width: 1180) { ideasGrid }
            case .radar: radar
            }
        }
        .navigationTitle("Content")
        .searchable(text: $query, placement: .toolbar, prompt: "Search packages")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { t in
                        Text(t == .ideas && !(home?.ideas.isEmpty ?? true) ? "Ideas \(home!.ideas.count)" : t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { newName = ""; askClaude = true; naming = true } label: { Label("New Package", systemImage: "plus") }
                    .help("New package")
            }
        }
        .sheet(isPresented: $naming) { newSheet }
        .loads { await load() }
    }

    // MARK: Packages

    @ViewBuilder private var packagesList: some View {
        if home == nil {
            DelayedSpinner()
        } else if packages.isEmpty {
            EmptyNote(text: query.isEmpty ? "No packages yet." : "No packages match.", symbol: "film.stack")
        } else {
            Card {
                ForEach(Array(packages.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { Hairline() }
                    HoverRow { app.push(.package(p.id)) } content: {
                        PackageRow(pkg: p).padding(.horizontal, Space.inset).padding(.vertical, Space.row)
                    }
                    .contextMenu {
                        Button("Open", systemImage: "arrow.up.right.square") { app.push(.package(p.id)) }
                        Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/content/\(p.id)").absoluteString) }
                        Divider()
                        Button("Delete", systemImage: "trash", role: .destructive) { delete(p) }
                    }
                }
            }
        }
    }

    private var newSheet: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("New package").textStyle(.heading, medium: true, color: .ink)
            TextField("What's the idea?", text: $newName).fieldBox().onSubmit { Task { await create() } }
            Toggle("Ask Claude for thumbnails, titles and outlines", isOn: $askClaude)
                .toggleStyle(.checkbox).font(.geist(.control))
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { naming = false }.keyboardShortcut(.cancelAction)
                Button("Add") { Task { await create() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .controlSize(.large)
        }
        .padding(Space.xxl)
        .frame(width: 440)
    }

    // MARK: Ideas

    @ViewBuilder private var ideasGrid: some View {
        HStack {
            Spacer()
            if home?.asks.contains(where: { $0.about == "ideas" }) == true {
                WaitingLine()
            } else {
                AskButton(title: "More ideas") { Task { await ask("ideas") } }
            }
        }
        if let ideas = home?.ideas {
            if ideas.isEmpty {
                EmptyNote(text: "No fresh ideas right now.", symbol: "sparkles")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Space.l)], alignment: .leading, spacing: Space.l) {
                    ForEach(ideas) { p in
                        Card(padding: Space.m) {
                            VStack(alignment: .leading, spacing: Space.m) {
                                Button { app.push(.package(p.id)) } label: {
                                    VStack(alignment: .leading, spacing: Space.m) {
                                        ThumbTile(text: p.thumbnail?.text ?? p.title, tone: p.thumbnail?.tone ?? "dark", fontSize: 26)
                                        Text(p.title).textStyle(.heading, medium: true, color: .ink).multilineTextAlignment(.leading)
                                    }
                                }
                                .buttonStyle(.plain)
                                if p.source != nil || p.why != nil {
                                    Text([p.source, p.why].compactMap { $0 }.joined(separator: " · ")).textStyle(.meta, color: .mutedText)
                                }
                                Spacer(minLength: 0)
                                HStack(spacing: Space.s) {
                                    Button { Task { await save(p) } } label: { Label("Save", systemImage: "bookmark").frame(maxWidth: .infinity) }
                                        .buttonStyle(.borderedProminent).tint(Color.ink)
                                    Button { Task { await turnDown(p) } } label: { Text("Not for me").frame(maxWidth: .infinity) }
                                        .buttonStyle(.bordered)
                                }
                                .controlSize(.large)
                            }
                        }
                    }
                }
            }
        } else {
            DelayedSpinner()
        }
    }

    // MARK: Radar

    private var stories: [RadarStory] { (home?.radar ?? []).filter { category == nil || $0.category == category } }
    private var categories: [String] { Array(Set((home?.radar ?? []).map(\.category))).sorted() }

    private var radar: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Space.s) {
                    ChipToggle(label: "All", on: category == nil) { category = nil }
                    ForEach(categories, id: \.self) { c in ChipToggle(label: c, on: category == c) { category = c } }
                    Spacer()
                }
                .padding(Space.m)
                Hairline()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let radar = home?.radar, radar.isEmpty { EmptyNote(text: "Nothing on Radar yet.", symbol: "dot.radiowaves.left.and.right") }
                        ForEach(stories) { s in
                            HoverRow(selected: reading == s.id) { reading = s.id } content: {
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    HStack {
                                        Text(s.category).textStyle(.meta, color: .mutedText)
                                        Spacer()
                                        Text(Stamp.relative(s.storyAt)).textStyle(.meta, color: .mutedText)
                                    }
                                    Text(s.headline).textStyle(.control, medium: true, color: .ink).multilineTextAlignment(.leading)
                                    if s.packageId != nil { Tag("Packaged", symbol: "film.stack") }
                                }
                                .padding(.horizontal, Space.inset).padding(.vertical, Space.row)
                            }
                            Hairline()
                        }
                        Group {
                            if home?.asks.contains(where: { $0.about == "radar" }) == true {
                                WaitingLine()
                            } else {
                                AskButton(title: "More stories") { Task { await ask("radar") } }
                            }
                        }
                        .padding(Space.inset)
                    }
                }
            }
            .frame(width: 360)
            Divider()
            Group {
                if let s = home?.radar.first(where: { $0.id == reading }) ?? stories.first {
                    StoryView(story: s, onPackage: { await package(s) }, onDismiss: { await dismiss(s) })
                        .id(s.id)
                } else {
                    EmptyNote(text: "Pick a story.", symbol: "dot.radiowaves.left.and.right").frame(maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.page)
    }

    // MARK: Changes

    private func load() async {
        if home == nil, let c = await Repo.cached("get_content", as: ContentHome.self) { home = c }
        if let f = try? await Repo.fetch("get_content", as: ContentHome.self) { home = f }
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        naming = false
        guard let p = try? await Repo.create("create_package", ["title": .string(name), "stage": "saved"], as: ContentPackage.self) else {
            Toasts.shared.show("Couldn't add it. Are you online?")
            return
        }
        if askClaude { await Repo.change("ask_claude_for_content", ["about": "package", "id": .string(p.id)]) }
        app.push(.package(p.id))
        await load()
    }

    private func delete(_ p: PackageSummary) {
        withAnimation(Motion.snappy) { home?.packages.removeAll { $0.id == p.id } }
        Task { await Repo.change("delete_package", ["id": .string(p.id)]) }
        Toasts.shared.show("Package deleted") {
            Task { await Repo.change("delete_package", ["id": .string(p.id), "undo": true]); await load() }
        }
    }

    private func ask(_ about: String) async {
        await Repo.change("ask_claude_for_content", ["about": .string(about)])
        await load()
    }

    private func save(_ p: PackageSummary) async {
        withAnimation(Motion.snappy) { home?.ideas.removeAll { $0.id == p.id } }
        await Repo.change("update_package", ["id": .string(p.id), "stage": "saved"])
        Toasts.shared.show("Saved to Packages")
        await load()
    }

    private func turnDown(_ p: PackageSummary) async {
        withAnimation(Motion.snappy) { home?.ideas.removeAll { $0.id == p.id } }
        await Repo.change("turn_down_idea", ["id": .string(p.id)])
        Toasts.shared.show("Turned down") {
            Task { await Repo.change("turn_down_idea", ["id": .string(p.id), "undo": true]); await load() }
        }
    }

    private func package(_ s: RadarStory) async {
        if let id = s.packageId { app.push(.package(id)); return }
        guard let p = try? await Repo.create("package_radar_story", ["id": .string(s.id)], as: ContentPackage.self) else { return }
        app.push(.package(p.id))
        await load()
    }

    private func dismiss(_ s: RadarStory) async {
        withAnimation(Motion.snappy) { home?.radar.removeAll { $0.id == s.id } }
        reading = nil
        await Repo.change("dismiss_radar_story", ["id": .string(s.id)])
        Toasts.shared.show("Taken off Radar") {
            Task { await Repo.change("dismiss_radar_story", ["id": .string(s.id), "undo": true]); await load() }
        }
    }
}

struct PackageRow: View {
    var pkg: PackageSummary
    var body: some View {
        HStack(spacing: Space.m) {
            ThumbTile(text: pkg.thumbnail?.text ?? "", tone: pkg.thumbnail?.tone ?? "light", fontSize: 7, radius: 5)
                .frame(width: 72)
                .opacity(pkg.thumbnail == nil ? 0.6 : 1)
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.line) {
                    if pkg.isNew { UnreadDot() }
                    Text(pkg.title).textStyle(.control, medium: true, color: .ink).lineLimit(1)
                    ClaudeMark(madeBy: pkg.madeBy)
                }
                if let source = pkg.source { Text(source).textStyle(.meta, color: .mutedText).lineLimit(1) }
            }
            Spacer(minLength: Space.l)
            ProgressDots(progress: pkg.progress)
            Text(pkg.waiting > 0 ? "Claude's on it" : pkg.progress.next)
                .textStyle(.meta, color: .mutedText)
                .frame(width: 130, alignment: .leading)
            Text(Stamp.relative(pkg.updatedAt)).textStyle(.meta, color: .mutedText).frame(width: 70, alignment: .trailing)
        }
    }
}

/// A Radar story, read in the right-hand pane.
struct StoryView: View {
    var story: RadarStory
    var onPackage: () async -> Void
    var onDismiss: () async -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("\(story.category) · \(Stamp.relative(story.storyAt))").textStyle(.meta, color: .mutedText)
                Text(story.headline).textStyle(.section, medium: true, color: .ink).textSelection(.enabled)
                ForEach(story.summary.components(separatedBy: "\n\n"), id: \.self) { p in
                    Text(p).textStyle(.body, color: .text).lineSpacing(3).textSelection(.enabled)
                }
                if !story.why.isEmpty {
                    (Text("Why it matters: ").font(.geist(.preview, medium: true)).foregroundStyle(Color.ink) + Text(story.why).font(.geist(.preview)).foregroundStyle(Color.text))
                        .padding(Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.muted, in: RoundedRectangle(cornerRadius: Radius.container))
                }
                VStack(spacing: 0) {
                    ForEach(story.links, id: \.url) { l in
                        Hairline()
                        HoverRow { openInBrowser(l.url) } content: {
                            HStack {
                                Text(l.title).textStyle(.preview, color: .text).multilineTextAlignment(.leading)
                                Spacer()
                                if let site = l.site { Text(site).textStyle(.meta, color: .mutedText) }
                                Image(systemName: "arrow.up.right").font(.icon(.meta)).foregroundStyle(Color.icon)
                            }
                            .frame(minHeight: Size.rowMin)
                        }
                    }
                }
                HStack(spacing: Space.s) {
                    Button { Task { await onPackage() } } label: {
                        Label(story.packageId == nil ? "Package this" : "Open its package", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent).tint(Color.ink)
                    if story.packageId == nil {
                        Button("Not for me") { Task { await onDismiss() } }
                    }
                }
                .controlSize(.large)
            }
            .frame(maxWidth: Size.readingWidth, alignment: .leading)
            .padding(Space.page)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
