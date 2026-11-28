import SwiftUI

/// One package: Packaging (thumbnails, titles, outlines), Draft, and Formats.
struct PackageScreen: View {
    var packageId: String

    enum Step: String, CaseIterable { case packaging = "Packaging", draft = "Draft", formats = "Formats" }

    @Environment(\.dismiss) private var close
    @State private var pkg: ContentPackage?
    @State private var failed = false
    @State private var step: Step = .packaging
    @State private var picked = false
    @State private var title = ""
    @State private var draftId: String?
    @State private var draftText = ""
    @State private var saving: Task<Void, Never>?
    @State private var askText = ""
    @State private var openFormat: String?
    @State private var addingTitle = false
    @State private var newTitle = ""

    private var draft: PackageDraft? { pkg?.drafts.first { $0.id == draftId } ?? pkg?.drafts.first }

    var body: some View {
        List {
            if let pkg {
                if pkg.stage == "idea" { ideaBanner(pkg) }
                Section {
                    Picker("", selection: $step) {
                        ForEach(Step.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .controlRow()
                }
                switch step {
                case .packaging: packaging(pkg)
                case .draft: drafting(pkg)
                case .formats: formats(pkg)
                }
            } else if failed {
                EmptyNote(text: "Couldn't open this package.", symbol: "exclamationmark.triangle").listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .pageBackground()
        .navigationTitle(pkg.map { PackageStage.label($0.stage) } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let pkg {
                ToolbarItem(placement: .topBarTrailing) { stageMenu(pkg) }
            }
        }
        .alert("Add a title", isPresented: $addingTitle) {
            TextField("Title", text: $newTitle)
            Button("Add") { Task { await addTitle() } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: Binding(get: { openFormat.map { FormatRef(key: $0) } }, set: { openFormat = $0?.key })) { ref in
            if let pkg { FormatSheet(pkg: pkg, formatKey: ref.key, onChange: { self.pkg = $0 }) }
        }
        .task {
            await load()
            await Repo.change("mark_package_seen", ["id": .string(packageId)])
        }
        .refreshable { await load() }
        .onDisappear { saving?.cancel(); flushDraft() }
    }

    // MARK: Fresh idea

    private func ideaBanner(_ p: ContentPackage) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Space.m) {
                if p.source != nil || p.why != nil {
                    Text([p.source, p.why].compactMap { $0 }.joined(separator: " · ")).textStyle(.meta, color: .mutedText)
                }
                HStack(spacing: Space.s) {
                    Button { Task { await setStage("saved"); Toasts.shared.show("Saved to Packages") } } label: {
                        Label("Save", systemImage: "bookmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(Color.ink)
                    Button {
                        Task {
                            await Repo.change("turn_down_idea", ["id": .string(packageId)])
                            Toasts.shared.show("Turned down")
                            close()
                        }
                    } label: { Text("Not for me").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).tint(Color.subtleText)
                }
                .controlSize(.large)
                .font(.geist(.control, medium: true))
            }
            .padding(.vertical, Space.xs)
        }
    }

    private func stageMenu(_ p: ContentPackage) -> some View {
        Menu {
            Picker("Stage", selection: Binding(get: { p.stage }, set: { s in Task { await setStage(s) } })) {
                Text("In progress").tag("saved")
                Text("Ready to post").tag("ready")
                Text("Posted").tag("posted")
                if p.stage == "idea" { Text("Fresh idea").tag("idea") }
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) {
                Task {
                    await Repo.change("delete_package", ["id": .string(packageId)])
                    Toasts.shared.show("Package deleted") {
                        Task { await Repo.change("delete_package", ["id": .string(packageId), "undo": true]) }
                    }
                    close()
                }
            }
        } label: { Image(systemName: "ellipsis") }
            .accessibilityLabel("Package options")
    }

    // MARK: Packaging

    @ViewBuilder private func packaging(_ p: ContentPackage) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Space.m) {
                ThumbTile(text: p.hero?.text ?? title, tone: p.hero?.tone ?? "dark", fontSize: 30)
                TextField("Name", text: $title, axis: .vertical)
                    .font(.geist(.heading, medium: true))
                    .foregroundStyle(Color.ink)
                    .onSubmit { Task { await saveTitle() } }
                    .onChange(of: title) { _, new in
                        guard new != p.title else { return }
                        schedule { await saveTitle() }
                    }
            }
            .padding(.vertical, Space.xs)
        }

        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.m) {
                    ForEach(p.thumbnails) { t in
                        Button { Task { await run("update_package", ["thumbnailId": .string(t.id)]) } } label: {
                            ThumbTile(text: t.text, tone: t.tone, fontSize: 15, radius: 8)
                                .frame(width: 168)
                                .overlay {
                                    if t.id == p.hero?.id { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.ink, lineWidth: 2.5).padding(-4) }
                                }
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .topTrailing) {
                            LockToggle(locked: t.locked) { Task { await lock("thumbnails", t.id, !t.locked) } }
                        }
                        .overlay(alignment: .topLeading) { if t.isNew == true { UnreadDot().padding(Space.s) } }
                        .padding(4)
                    }
                }
                .padding(.horizontal, Space.inset)
            }
            .listRowInsets(EdgeInsets())
            .padding(.vertical, Space.s)
            more(p, "thumbnails", "More thumbnails")
        } header: { SectionTitle(text: "Thumbnails") }

        Section {
            ForEach(p.titles) { t in
                HStack(spacing: Space.m) {
                    Button { Task { await run("update_package", ["titleId": .string(t.id)]) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                            Image(systemName: t.text == p.title ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(t.text == p.title ? Color.ink : Color.icon)
                            Text(t.text).textStyle(.control, color: .text).multilineTextAlignment(.leading)
                            if t.isNew == true { UnreadDot() }
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                    LockToggle(locked: t.locked) { Task { await lock("titles", t.id, !t.locked) } }
                }
                .cardRow()
            }
            Button { newTitle = ""; addingTitle = true } label: {
                Label { Text("Add your own").textStyle(.control, color: .subtleText) } icon: { Image(systemName: "plus").foregroundStyle(Color.icon) }
            }
            .cardRow()
            more(p, "titles", "More titles")
        } header: { SectionTitle(text: "Titles") }

        if !p.notes.isNilOrEmpty {
            Section {
                MarkdownView(text: p.notes ?? "")
            } header: { SectionTitle(text: "Notes") }
        }

        ForEach(p.outlines) { o in
            Section {
                VStack(alignment: .leading, spacing: Space.m) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.line) {
                                Text(o.angle).textStyle(.meta, medium: true, color: .mutedText)
                                if o.isNew == true { UnreadDot() }
                            }
                            Text(o.pitch).textStyle(.heading, medium: true, color: .ink)
                        }
                        Spacer(minLength: 0)
                        LockToggle(locked: o.locked, label: true) { Task { await lock("outlines", o.id, !o.locked) } }
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        ForEach(Array(o.beats.enumerated()), id: \.offset) { i, beat in
                            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                                Text("\(i + 1)").textStyle(.meta, color: .mutedText).monospacedDigit().frame(width: 16, alignment: .leading)
                                Text(beat).textStyle(.preview, color: .text)
                            }
                        }
                    }
                    if !o.fits.isEmpty {
                        HStack(spacing: Space.xs) { ForEach(o.fits, id: \.self) { Tag(text: $0) } }
                    }
                    let existing = p.drafts.first { $0.outlineId == o.id }
                    Button {
                        Task {
                            if let existing { draftId = existing.id; draftText = existing.body; step = .draft; return }
                            await startDraft(from: o)
                        }
                    } label: {
                        Label(existing == nil ? "Start a draft" : "Open draft", systemImage: existing == nil ? "square.and.pencil" : "arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(Color.ink)
                    .controlSize(.large)
                    .font(.geist(.control, medium: true))
                }
                .padding(.vertical, Space.s)
            } header: { if o.id == p.outlines.first?.id { SectionTitle(text: "Outlines") } }
        }
        Section { more(p, "outlines", "More outlines") }

        askSection(p, abouts: ["package", "thumbnails", "titles", "outlines"], about: "package", placeholder: "Ask Claude about the packaging")
    }

    /// "More …" asks Claude to swap the unlocked ones; while it's waiting, says so.
    @ViewBuilder private func more(_ p: ContentPackage, _ about: String, _ label: String) -> some View {
        Group {
            if p.waiting([about, "package"]) {
                WaitingLine()
            } else {
                Button { Task { await ask(about) } } label: {
                    Label { Text(label).textStyle(.control, color: .text) } icon: { Image(systemName: "sparkles").foregroundStyle(Color.icon) }
                }
            }
        }
        .cardRow()
    }

    // MARK: Draft

    @ViewBuilder private func drafting(_ p: ContentPackage) -> some View {
        if let draft {
            if p.drafts.count > 1 {
                Section {
                    let pick = Binding(get: { draft.id }, set: { switchDraft($0) })
                    if p.drafts.count <= 3 {
                        Picker("Draft", selection: pick) { ForEach(p.drafts) { Text($0.name).tag($0.id) } }
                            .pickerStyle(.segmented)
                            .controlRow()
                    } else {
                        Picker("Draft", selection: pick) { ForEach(p.drafts) { Text($0.name).tag($0.id) } }
                            .font(.geist(.control))
                            .cardRow()
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack {
                        Text(draft.name).textStyle(.meta, medium: true, color: .mutedText)
                        Spacer()
                        Text("Edited \(Stamp.relative(draft.updatedAt).lowercased())").textStyle(.meta, color: .mutedText)
                    }
                    MarkdownEditor(text: $draftText, placeholder: "Write the draft")
                        .frame(minHeight: 320)
                        .onChange(of: draftText) { _, new in
                            guard new != draft.body else { return }
                            schedule { await saveDraft() }
                        }
                }
                .padding(.vertical, Space.xs)
            }
            Section {
                if p.waiting(["draft"], target: draft.id) {
                    WaitingLine()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Space.s) {
                            ForEach(["Write it for me", "Tighten it", "Plainer words", "Stronger opening"], id: \.self) { q in
                                Button { Task { await ask("draft", text: q, target: draft.id) } } label: { Label(q, systemImage: "sparkles") }
                                    .buttonStyle(.bordered).tint(Color.subtleText)
                                    .font(.geist(.meta, medium: true))
                            }
                        }
                    }
                }
            }
            .cardRow()
            askSection(p, abouts: ["draft"], about: "draft", target: draft.id, placeholder: "Ask Claude to change this draft")
            Section {
                Button { flushDraft(); step = .formats } label: {
                    Label("Next: formats", systemImage: "arrow.right").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(Color.ink)
                .controlSize(.large)
                .font(.geist(.control, medium: true))
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } else {
            Section {
                EmptyNote(text: p.outlines.isEmpty ? "No draft yet." : "Start a draft from an outline.", symbol: "square.and.pencil")
                    .listRowBackground(Color.clear)
            }
            Section {
                Button { Task { await blankDraft() } } label: {
                    Label { Text("Blank draft").textStyle(.control, color: .text) } icon: { Image(systemName: "plus").foregroundStyle(Color.icon) }
                }
                if p.waiting(["draft"]) {
                    WaitingLine()
                } else {
                    Button { Task { await ask("draft", text: "Write a draft") } } label: {
                        Label { Text("Ask Claude for a draft").textStyle(.control, color: .text) } icon: { Image(systemName: "sparkles").foregroundStyle(Color.icon) }
                    }
                }
            }
            .cardRow()
        }
    }

    // MARK: Formats

    @ViewBuilder private func formats(_ p: ContentPackage) -> some View {
        let shown = p.formats.filter(\.shown)
        Section {
            ForEach(shown) { f in
                Button { openFormat = f.key } label: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack {
                            Text(f.name).textStyle(.control, medium: true, color: .ink)
                            Spacer()
                            if let day = f.postOn { Text(Day.short(day)).textStyle(.meta, color: .mutedText) }
                            Tag(text: f.status == "ready" ? "Ready" : f.text.isEmpty ? "Empty" : "Draft")
                        }
                        if p.waiting(["format"], target: f.key) {
                            WaitingLine(text: "Claude's on it")
                        } else if !f.text.isEmpty {
                            Text(f.text).textStyle(.preview, color: .text).lineLimit(3).multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .cardRow()
            }
            Menu {
                ForEach(p.formats) { f in
                    Toggle(f.name, isOn: Binding(get: { f.shown }, set: { on in
                        let keys = p.formats.filter { $0.key == f.key ? on : $0.shown }.map { JSON.string($0.key) }
                        Task { await run("update_package", ["shownFormats": .array(keys)]) }
                    }))
                }
            } label: {
                Label { Text("Choose formats").textStyle(.control, color: .text) } icon: { Image(systemName: "slider.horizontal.3").foregroundStyle(Color.icon) }
            }
            .cardRow()
        }
        Section {
            let empty = shown.filter { $0.text.isEmpty && !p.waiting(["format"], target: $0.key) }
            if !p.drafts.isEmpty, !empty.isEmpty {
                Button {
                    Task { for f in empty { await Repo.change("ask_claude_for_content", ["about": "format", "id": .string(packageId), "target": .string(f.key)]) }; await load() }
                } label: {
                    Label { Text("Write the empty ones").textStyle(.control, color: .text) } icon: { Image(systemName: "sparkles").foregroundStyle(Color.icon) }
                }
            } else if p.drafts.isEmpty {
                Text("Write a draft first, then make each format from it.").textStyle(.preview, color: .mutedText)
            }
        }
        .cardRow()
        Section {
            Button { Task { await setStage(p.stage == "ready" ? "saved" : "ready") } } label: {
                Label(p.stage == "ready" ? "Ready to post" : "Mark ready", systemImage: p.stage == "ready" ? "checkmark" : "paperplane")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(Color.ink)
            .controlSize(.large)
            .font(.geist(.control, medium: true))
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    // MARK: Asking

    @ViewBuilder private func askSection(_ p: ContentPackage, abouts: Set<String>, about: String, target: String? = nil, placeholder: String) -> some View {
        let asks = p.asks.filter { abouts.contains($0.about) && (target == nil || $0.target == target) }
        Section {
            HStack(spacing: Space.s) {
                TextField(placeholder, text: $askText, axis: .vertical)
                    .font(.geist(.control))
                    .lineLimit(1...4)
                Button {
                    let text = askText.trimmingCharacters(in: .whitespacesAndNewlines)
                    askText = ""
                    Task { await ask(about, text: text, target: target) }
                } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 28)).foregroundStyle(askText.isEmpty ? Color.disabled : Color.ink) }
                    .buttonStyle(.plain)
                    .disabled(askText.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Ask Claude")
            }
            if !asks.isEmpty {
                AskThreadView(asks: asks) { a in
                    Task { await Repo.change("cancel_content_ask", ["askId": .string(a.id)]); await load() }
                }
                .padding(.vertical, Space.s)
            }
        } header: { SectionTitle(text: "Ask Claude") }
    }

    // MARK: Changes

    private func load() async {
        let input: Input = ["id": .string(packageId)]
        if pkg == nil, let c = await Repo.cached("get_package", input, as: ContentPackage.self) { apply(c) }
        do { apply(try await Repo.fetch("get_package", input, as: ContentPackage.self)) } catch { if pkg == nil { failed = true } }
    }

    private func apply(_ p: ContentPackage) {
        let first = pkg == nil
        pkg = p
        if first {
            title = p.title
            if !picked { step = p.drafts.isEmpty ? .packaging : .draft; picked = true }
        } else if p.title != title, saving == nil {
            title = p.title
        }
        if let d = p.drafts.first(where: { $0.id == draftId }) ?? p.drafts.first {
            if draftId != d.id || saving == nil { draftId = d.id; draftText = d.body }
        }
    }

    /// Runs a change that answers the whole package.
    private func run(_ name: String, _ input: Input) async {
        var input = input
        input["id"] = .string(packageId)
        if let data = await Repo.change(name, input), let p = try? JSONDecoder().decode(ContentPackage.self, from: data) {
            withAnimation(.snappy) { apply(p) }
        } else {
            await load()
        }
    }

    private func schedule(_ work: @escaping @MainActor () async -> Void) {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            await work()
            saving = nil
        }
    }

    private func saveTitle() async {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != pkg?.title else { return }
        pkg?.title = t
        await Repo.change("update_package", ["id": .string(packageId), "title": .string(t)])
    }

    private func saveDraft() async {
        guard let id = draftId, draftText != pkg?.drafts.first(where: { $0.id == id })?.body else { return }
        if let i = pkg?.drafts.firstIndex(where: { $0.id == id }) { pkg?.drafts[i].body = draftText }
        await Repo.change("save_draft", ["id": .string(packageId), "draftId": .string(id), "body": .string(draftText)])
    }

    private func flushDraft() {
        guard saving != nil else { return }
        saving?.cancel()
        saving = nil
        Task { await saveDraft(); await saveTitle() }
    }

    private func switchDraft(_ id: String) {
        flushDraft()
        draftId = id
        draftText = pkg?.drafts.first { $0.id == id }?.body ?? ""
    }

    private func startDraft(from o: PackageOutline) async {
        let before = Set(pkg?.drafts.map(\.id) ?? [])
        await run("save_draft", ["outlineId": .string(o.id)])
        if let d = pkg?.drafts.first(where: { !before.contains($0.id) }) { draftId = d.id; draftText = d.body }
        step = .draft
    }

    private func blankDraft() async {
        await run("save_draft", ["name": "Draft"])
        if let d = pkg?.drafts.last { draftId = d.id; draftText = d.body }
    }

    private func lock(_ kind: String, _ ideaId: String, _ locked: Bool) async {
        await run("update_package_idea", ["kind": .string(kind), "ideaId": .string(ideaId), "locked": .bool(locked)])
    }

    private func addTitle() async {
        let t = newTitle.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        await run("add_package_ideas", ["titles": [["text": .string(t)]]])
    }

    private func setStage(_ s: String) async {
        await run("update_package", ["stage": .string(s)])
    }

    private func ask(_ about: String, text: String = "", target: String? = nil) async {
        var input: Input = ["about": .string(about), "id": .string(packageId)]
        if !text.isEmpty { input["text"] = .string(text) }
        if let target { input["target"] = .string(target) }
        await Repo.change("ask_claude_for_content", input)
        await load()
    }
}

private struct FormatRef: Identifiable { var key: String; var id: String { key } }

/// One format, edited in a sheet: its text, status, post day, and asks to Claude.
struct FormatSheet: View {
    var pkg: ContentPackage
    var formatKey: String
    var onChange: (ContentPackage) -> Void

    @Environment(\.dismiss) private var close
    @State private var text = ""
    @State private var status = "draft"
    @State private var postOn: String?
    @State private var askText = ""
    @State private var saving: Task<Void, Never>?
    @State private var current: ContentPackage?

    private var p: ContentPackage { current ?? pkg }
    private var format: PackageFormat? { p.formats.first { $0.key == formatKey } }
    private var asks: [ContentAsk] { p.asks.filter { $0.about == "format" && $0.target == formatKey } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Status", selection: Binding(get: { status }, set: { status = $0; Task { await send(["status": .string($0)]) } })) {
                        Text("Draft").tag("draft")
                        Text("Ready").tag("ready")
                    }
                    .font(.geist(.control))
                    DatePicker(
                        "Posts",
                        selection: Binding(get: { postOn.map(Day.toLocal) ?? .now }, set: { d in
                            postOn = Day.fromLocal(d)
                            Task { await send(["postOn": .string(Day.fromLocal(d))]) }
                        }),
                        displayedComponents: .date
                    )
                    .font(.geist(.control))
                    if postOn != nil {
                        Button("No post day") { postOn = nil; Task { await send(["postOn": nil]) } }
                            .textStyle(.control, color: .subtleText)
                    }
                }
                .cardRow()
                Section {
                    TextField("Not written yet", text: $text, axis: .vertical)
                        .font(.geist(.body))
                        .foregroundStyle(Color.text)
                        .lineLimit(8...)
                        .onChange(of: text) { _, new in
                            guard new != format?.text else { return }
                            saving?.cancel()
                            saving = Task {
                                try? await Task.sleep(for: .milliseconds(800))
                                guard !Task.isCancelled else { return }
                                await send(["text": .string(new)])
                                saving = nil
                            }
                        }
                } footer: {
                    Text("\(text.count) characters").textStyle(.meta, color: .mutedText)
                }
                Section {
                    if p.asks.contains(where: { $0.isOpen && $0.about == "format" && $0.target == formatKey }) {
                        WaitingLine()
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Space.s) {
                                ForEach(text.trimmingCharacters(in: .whitespaces).isEmpty ? ["Write it from the draft"] : ["Shorter", "Punchier opening", "End with a question", "Plainer words"], id: \.self) { q in
                                    Button { Task { await ask(q) } } label: { Label(q, systemImage: "sparkles") }
                                        .buttonStyle(.bordered).tint(Color.subtleText)
                                        .font(.geist(.meta, medium: true))
                                }
                            }
                        }
                    }
                    if !asks.isEmpty {
                        AskThreadView(asks: asks) { a in
                            Task { await Repo.change("cancel_content_ask", ["askId": .string(a.id)]); await reload() }
                        }
                        .padding(.vertical, Space.s)
                    }
                }
                .cardRow()
            }
            .listStyle(.insetGrouped)
            .pageBackground()
            .navigationTitle(format?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { UIPasteboard.general.string = text; Toasts.shared.show("Copied") } label: { Image(systemName: "doc.on.doc") }
                        .accessibilityLabel("Copy")
                        .disabled(text.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { flush(); close() } label: { Image(systemName: "checkmark") }.accessibilityLabel("Done")
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: Space.s) {
                    TextField("Ask Claude to change it", text: $askText, axis: .vertical)
                        .font(.geist(.control))
                        .lineLimit(1...4)
                        .padding(.horizontal, Space.m)
                        .frame(minHeight: Size.tap)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
                    Button {
                        let q = askText.trimmingCharacters(in: .whitespacesAndNewlines)
                        askText = ""
                        Task { await ask(q) }
                    } label: { Image(systemName: "arrow.up").font(.geist(.control, medium: true)).frame(width: Size.tap, height: Size.tap) }
                        .buttonStyle(.glassProminent).tint(Color.ink)
                        .disabled(askText.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel("Ask Claude")
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.s)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            text = format?.text ?? ""
            status = format?.status ?? "draft"
            postOn = format?.postOn
        }
        .onDisappear { flush() }
    }

    private func flush() {
        guard saving != nil else { return }
        saving?.cancel()
        saving = nil
        let t = text
        Task { await send(["text": .string(t)]) }
    }

    private func send(_ change: Input) async {
        var input = change
        input["id"] = .string(pkg.id)
        input["format"] = .string(formatKey)
        if let data = await Repo.change("update_format", input), let fresh = try? JSONDecoder().decode(ContentPackage.self, from: data) {
            current = fresh
            onChange(fresh)
        }
    }

    private func ask(_ q: String) async {
        guard !q.isEmpty else { return }
        await Repo.change("ask_claude_for_content", ["about": "format", "id": .string(pkg.id), "target": .string(formatKey), "text": .string(q)])
        await reload()
    }

    private func reload() async {
        if let fresh = try? await Repo.fetch("get_package", ["id": .string(pkg.id)], as: ContentPackage.self) {
            current = fresh
            onChange(fresh)
        }
    }
}

private extension Optional where Wrapped == String {
    var isNilOrEmpty: Bool { self?.isEmpty ?? true }
}
