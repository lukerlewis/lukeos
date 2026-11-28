import SwiftUI

/// One package, as on the web: Packaging (thumbnails, titles, outlines), Draft, and Formats.
struct PackagePage: View {
    var packageId: String

    enum Step: String, CaseIterable { case packaging = "Packaging", draft = "Draft", formats = "Formats" }

    @Environment(AppModel.self) private var app
    @State private var pkg: ContentPackage?
    @State private var failed = false
    @State private var step: Step = .packaging
    @State private var picked = false
    @State private var title = ""
    @State private var draftId: String?
    @State private var draftText = ""
    @State private var saving: Task<Void, Never>?
    @State private var openFormat: FormatRef?
    @State private var newTitle = ""

    private var draft: PackageDraft? { pkg?.drafts.first { $0.id == draftId } ?? pkg?.drafts.first }

    var body: some View {
        Group {
            if let pkg {
                switch step {
                case .packaging: PageScroll(width: 1180) { ideaBanner(pkg); packaging(pkg) }
                case .draft: drafting(pkg)
                case .formats: PageScroll(width: 1180) { formats(pkg) }
                }
            } else if failed {
                EmptyNote(text: "Couldn't open this package.", symbol: "exclamationmark.triangle")
            } else {
                DelayedSpinner()
            }
        }
        .background(Color.page)
        .navigationTitle(pkg?.title ?? "Package")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Step", selection: $step) {
                    ForEach(Step.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: step) { _, _ in flush() }
            }
            if let pkg {
                ToolbarItem(placement: .primaryAction) { stageMenu(pkg) }
            }
        }
        .sheet(item: $openFormat) { ref in
            if let pkg { FormatSheet(pkg: pkg, formatKey: ref.key, onChange: { apply($0) }) }
        }
        .loads { await load() }
        .task { await Repo.change("mark_package_seen", ["id": .string(packageId)]) }
        .onDisappear { flush() }
    }

    // MARK: Header bits

    @ViewBuilder private func ideaBanner(_ p: ContentPackage) -> some View {
        if p.stage == "idea" {
            HStack(spacing: Space.m) {
                Image(systemName: "sparkles").foregroundStyle(Color.icon)
                Text("A fresh idea from Claude.").textStyle(.control, color: .text)
                Spacer()
                Button("Not for me") {
                    Task {
                        await Repo.change("turn_down_idea", ["id": .string(packageId)])
                        Toasts.shared.show("Turned down")
                        app.path.removeLast()
                    }
                }
                Button { Task { await setStage("saved"); Toasts.shared.show("Saved to Packages") } } label: { Label("Save", systemImage: "bookmark") }
                    .buttonStyle(.borderedProminent).tint(Color.ink)
            }
            .controlSize(.large)
            .padding(Space.m)
            .background(Color.muted, in: RoundedRectangle(cornerRadius: Radius.container))
        }
    }

    private func stageMenu(_ p: ContentPackage) -> some View {
        Menu {
            Picker("Stage", selection: Binding(get: { p.stage }, set: { s in Task { await setStage(s) } })) {
                if p.stage == "idea" { Text("Fresh idea").tag("idea") }
                Text("In progress").tag("saved")
                Text("Ready to post").tag("ready")
                Text("Posted").tag("posted")
            }
            .pickerStyle(.inline)
            Divider()
            Button("Copy Link", systemImage: "link") { Pasteboard.copy(LukeAPI.shared.fileURL("/content/\(packageId)").absoluteString) }
            Button("Delete", systemImage: "trash", role: .destructive) {
                Task {
                    await Repo.change("delete_package", ["id": .string(packageId)])
                    Toasts.shared.show("Package deleted") {
                        Task { await Repo.change("delete_package", ["id": .string(packageId), "undo": true]) }
                    }
                    app.path.removeLast()
                }
            }
        } label: {
            Label(PackageStage.label(p.stage), systemImage: "flag")
        }
        .help("Stage")
    }

    // MARK: Packaging

    @ViewBuilder private func packaging(_ p: ContentPackage) -> some View {
        HStack(alignment: .top, spacing: Space.xxl) {
            VStack(alignment: .leading, spacing: Space.xxl) {
                VStack(alignment: .leading, spacing: Space.m) {
                    ThumbTile(text: p.hero?.text ?? title, tone: p.hero?.tone ?? "dark", fontSize: 44, radius: Radius.container)
                    TextField("Name", text: $title, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.geist(.section, medium: true))
                        .tracking(LukeType.section.tracking)
                        .foregroundStyle(Color.ink)
                        .onChange(of: title) { _, new in
                            guard new != pkg?.title else { return }
                            schedule { await saveTitle() }
                        }
                    if p.source != nil || p.why != nil {
                        Text([p.source, p.why].compactMap { $0 }.joined(separator: " · ")).textStyle(.preview, color: .mutedText)
                    }
                }

                VStack(alignment: .leading, spacing: Space.m) {
                    header("Thumbnails", p, "thumbnails", "More")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: Space.s)], spacing: Space.s) {
                        ForEach(p.thumbnails) { t in
                            ThumbCell(thumb: t, picked: t.id == p.hero?.id,
                                      onPick: { Task { await run("update_package", ["thumbnailId": .string(t.id)]) } },
                                      onLock: { Task { await lock("thumbnails", t.id, !t.locked) } },
                                      onRemove: { Task { await run("delete_package_idea", ["kind": "thumbnails", "ideaId": .string(t.id)]) } })
                        }
                    }
                }

                VStack(alignment: .leading, spacing: Space.m) {
                    header("Titles", p, "titles", "More")
                    Card {
                        ForEach(Array(p.titles.enumerated()), id: \.element.id) { i, t in
                            if i > 0 { Hairline() }
                            HStack(spacing: Space.m) {
                                HoverRow(selected: t.text == p.title) { Task { await run("update_package", ["titleId": .string(t.id)]) } } content: {
                                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                                        Image(systemName: t.text == p.title ? "largecircle.fill.circle" : "circle")
                                            .foregroundStyle(t.text == p.title ? Color.ink : Color.icon)
                                        Text(t.text).textStyle(.control, color: .text)
                                        if t.isNew == true { UnreadDot() }
                                    }
                                    .padding(.horizontal, Space.inset).padding(.vertical, Space.row)
                                }
                                LockToggle(locked: t.locked) { Task { await lock("titles", t.id, !t.locked) } }
                                    .padding(.trailing, Space.m)
                            }
                            .contextMenu {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    Task { await run("delete_package_idea", ["kind": "titles", "ideaId": .string(t.id)]) }
                                }
                            }
                        }
                        Hairline()
                        HStack(spacing: Space.m) {
                            Image(systemName: "plus").foregroundStyle(Color.icon)
                            TextField("Add your own title", text: $newTitle)
                                .textFieldStyle(.plain).font(.geist(.control))
                                .onSubmit { Task { await addTitle() } }
                        }
                        .padding(.horizontal, Space.inset).frame(minHeight: Size.rowMin)
                    }
                }

                if let notes = p.notes, !notes.isEmpty {
                    VStack(alignment: .leading, spacing: Space.m) {
                        SectionTitle(text: "Notes")
                        Card(padding: Space.inset) { MarkdownView(text: notes) }
                    }
                }
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: Space.m) {
                header("Outlines", p, "outlines", "More")
                ForEach(p.outlines) { o in outlineCard(p, o) }
                if p.outlines.isEmpty { EmptyNote(text: "No outlines yet.", symbol: "list.bullet.rectangle") }
                AskBox(placeholder: "Steer the next ones, like \u{201C}more beginner friendly\u{201D}") { await ask("package", text: $0) }
                AskThreadView(asks: p.asks.filter { ["package", "thumbnails", "titles", "outlines"].contains($0.about) }) { cancel($0) }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func header(_ name: String, _ p: ContentPackage, _ about: String, _ more: String) -> some View {
        HStack {
            Text(name).textStyle(.heading, medium: true, color: .ink)
            Spacer()
            if p.waiting([about, "package"]) {
                WaitingLine(text: "Claude's on it")
            } else {
                let locked = lockedCount(p, about)
                Button { Task { await ask(about) } } label: {
                    Label(locked > 0 ? "\(more) · \(locked) locked stay" : more, systemImage: "sparkles")
                }
                .buttonStyle(.borderless)
                .font(.geist(.preview))
                .help("Claude swaps the unlocked ones at the next check-in")
            }
        }
    }

    private func lockedCount(_ p: ContentPackage, _ about: String) -> Int {
        switch about {
        case "thumbnails": p.thumbnails.filter(\.locked).count
        case "titles": p.titles.filter(\.locked).count
        default: p.outlines.filter(\.locked).count
        }
    }

    private func outlineCard(_ p: ContentPackage, _ o: PackageOutline) -> some View {
        let existing = p.drafts.first { $0.outlineId == o.id }
        return Card(padding: Space.inset) {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(alignment: .top, spacing: Space.s) {
                    Tag(o.angle)
                    Text(o.pitch).textStyle(.heading, medium: true, color: .ink)
                    if o.isNew == true { UnreadDot() }
                    Spacer(minLength: 0)
                    LockToggle(locked: o.locked, label: true) { Task { await lock("outlines", o.id, !o.locked) } }
                }
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(Array(o.beats.enumerated()), id: \.offset) { i, beat in
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            Text("\(i + 1)").textStyle(.meta, color: .mutedText).monospacedDigit().frame(width: 14, alignment: .leading)
                            Text(beat).textStyle(.preview, color: .text)
                        }
                    }
                }
                HStack(spacing: Space.xs) {
                    ForEach(o.fits, id: \.self) { Tag($0) }
                    Spacer()
                    if let existing {
                        Button("Open draft") { draftId = existing.id; draftText = existing.body; step = .draft }
                            .buttonStyle(.borderedProminent).tint(Color.ink)
                    } else {
                        Button("Start a draft") { Task { await startDraft(from: o) } }
                    }
                }
                .controlSize(.large)
            }
        }
        .overlay { if o.locked { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.ink, lineWidth: 1.5) } }
        .contextMenu {
            Button("Remove", systemImage: "trash", role: .destructive) {
                Task { await run("delete_package_idea", ["kind": "outlines", "ideaId": .string(o.id)]) }
            }
        }
    }

    // MARK: Draft

    @ViewBuilder private func drafting(_ p: ContentPackage) -> some View {
        if let draft {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: Space.m) {
                    HStack(spacing: Space.s) {
                        ForEach(p.drafts) { d in
                            ChipToggle(label: d.name, on: d.id == draft.id) { switchDraft(d.id) }
                                .contextMenu {
                                    Button("Delete Draft", systemImage: "trash", role: .destructive) {
                                        Task { await run("delete_draft", ["draftId": .string(d.id)]); draftId = nil; if let f = pkg?.drafts.first { draftText = f.body } }
                                    }
                                }
                        }
                        Button { Task { await blankDraft() } } label: { Image(systemName: "plus") }
                            .buttonStyle(.borderless).help("New draft")
                        Spacer()
                        Text("\(draftText.split { $0.isWhitespace }.count) words").textStyle(.meta, color: .mutedText).monospacedDigit()
                    }
                    if let o = p.outlines.first(where: { $0.id == draft.outlineId }) {
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                ForEach(Array(o.beats.enumerated()), id: \.offset) { i, b in Text("\(i + 1). \(b)").textStyle(.preview, color: .text) }
                            }
                            .padding(.top, Space.xs)
                        } label: {
                            Text("\(o.angle) · \(o.pitch)").textStyle(.preview, color: .mutedText)
                        }
                        .padding(Space.m)
                        .background(Color.muted, in: RoundedRectangle(cornerRadius: Radius.container))
                    }
                    MarkdownEditor(text: $draftText)
                        .frame(maxHeight: .infinity)
                        .onChange(of: draftText) { _, new in
                            guard new != pkg?.drafts.first(where: { $0.id == draftId })?.body else { return }
                            schedule { await saveDraft() }
                        }
                }
                .frame(maxWidth: Size.readingWidth)
                .padding(.horizontal, Space.page)
                .padding(.top, Space.xl)
                .frame(maxWidth: .infinity)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: Space.m) {
                        Text("Ask Claude").textStyle(.heading, medium: true, color: .ink)
                        if p.waiting(["draft"], target: draft.id) {
                            WaitingLine()
                        } else {
                            FlowRow {
                                ForEach(["Write it for me", "Tighten it", "Plainer words", "Stronger opening"], id: \.self) { q in
                                    AskButton(title: q) { Task { flush(); await ask("draft", text: q, target: draft.id) } }
                                }
                            }
                        }
                        AskBox(placeholder: "Ask Claude to change this draft") { await ask("draft", text: $0, target: draft.id) }
                        AskThreadView(asks: p.asks.filter { $0.about == "draft" && ($0.target == draft.id || $0.target == nil) }) { cancel($0) }
                        Spacer(minLength: Space.xl)
                        Button { flush(); step = .formats } label: { Label("Next: formats", systemImage: "arrow.right").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(Color.ink).controlSize(.large)
                    }
                    .padding(Space.xl)
                }
                .frame(width: 340)
            }
        } else {
            PageScroll {
                EmptyNote(text: p.outlines.isEmpty ? "No draft yet." : "Start a draft from an outline.", symbol: "square.and.pencil")
                HStack(spacing: Space.s) {
                    Spacer()
                    Button("Blank draft") { Task { await blankDraft() } }
                    if !p.outlines.isEmpty { Button("Pick an outline") { step = .packaging } }
                    if p.waiting(["draft"]) {
                        WaitingLine()
                    } else {
                        AskButton(title: "Ask Claude for a draft") { Task { await ask("draft", text: "Write a draft") } }
                    }
                    Spacer()
                }
                .controlSize(.large)
            }
        }
    }

    // MARK: Formats

    @ViewBuilder private func formats(_ p: ContentPackage) -> some View {
        let shown = p.formats.filter(\.shown)
        HStack(spacing: Space.s) {
            ForEach(p.formats) { f in
                ChipToggle(label: f.name, on: f.shown) {
                    let keys = p.formats.filter { $0.key == f.key ? !f.shown : $0.shown }.map { JSON.string($0.key) }
                    Task { await run("update_package", ["shownFormats": .array(keys)]) }
                }
            }
            Spacer()
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Space.l)], alignment: .leading, spacing: Space.l) {
            ForEach(shown) { f in
                Button { openFormat = FormatRef(key: f.key) } label: {
                    Card(padding: Space.inset) {
                        VStack(alignment: .leading, spacing: Space.s) {
                            HStack {
                                Text(f.name).textStyle(.heading, medium: true, color: .ink)
                                Spacer()
                                if let day = f.postOn { Text(Day.short(day)).textStyle(.meta, color: .mutedText) }
                                Tag(f.status == "ready" ? "Ready" : f.text.isEmpty ? "Empty" : "Draft", symbol: f.status == "ready" ? "checkmark" : nil)
                            }
                            Text(f.text.isEmpty ? "Not written yet." : f.text)
                                .textStyle(.preview, color: f.text.isEmpty ? .mutedText : .text)
                                .lineLimit(8)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                            if p.waiting(["format"], target: f.key) { WaitingLine(text: "Claude's on it") }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        HStack(spacing: Space.s) {
            Text(p.drafts.isEmpty ? "Write a draft first, then make each format from it." : "Every format starts from the draft.")
                .textStyle(.preview, color: .text)
            Spacer()
            Button { step = .draft } label: { Label("Draft", systemImage: "chevron.left") }
            let empty = shown.filter { $0.text.isEmpty && !p.waiting(["format"], target: $0.key) }
            if !p.drafts.isEmpty, !empty.isEmpty {
                AskButton(title: "Write the empty ones") {
                    Task {
                        for f in empty { await Repo.change("ask_claude_for_content", ["about": "format", "id": .string(packageId), "target": .string(f.key)]) }
                        await load()
                    }
                }
            }
            Button { Task { await setStage(p.stage == "ready" ? "saved" : "ready") } } label: {
                Label(p.stage == "ready" ? "Ready to post" : "Mark ready", systemImage: p.stage == "ready" ? "checkmark" : "paperplane")
            }
            .buttonStyle(.borderedProminent).tint(Color.ink)
        }
        .controlSize(.large)
        .padding(Space.m)
        .background(Color.muted, in: RoundedRectangle(cornerRadius: Radius.container))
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
        if let d = p.drafts.first(where: { $0.id == draftId }) ?? p.drafts.first, draftId != d.id || saving == nil {
            draftId = d.id
            if draftText != d.body { draftText = d.body }
        }
    }

    /// Runs a change that answers the whole package.
    private func run(_ name: String, _ input: Input) async {
        var input = input
        input["id"] = .string(packageId)
        if let data = await Repo.change(name, input), let p = try? JSONDecoder().decode(ContentPackage.self, from: data) {
            withAnimation(Motion.snappy) { apply(p) }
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

    private func flush() {
        guard saving != nil else { return }
        saving?.cancel()
        saving = nil
        Task { await saveDraft(); await saveTitle() }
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

    private func switchDraft(_ id: String) {
        flush()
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
        let before = Set(pkg?.drafts.map(\.id) ?? [])
        await run("save_draft", ["name": "Draft"])
        if let d = pkg?.drafts.first(where: { !before.contains($0.id) }) { draftId = d.id; draftText = d.body }
        step = .draft
    }

    private func lock(_ kind: String, _ ideaId: String, _ locked: Bool) async {
        await run("update_package_idea", ["kind": .string(kind), "ideaId": .string(ideaId), "locked": .bool(locked)])
    }

    private func addTitle() async {
        let t = newTitle.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        newTitle = ""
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

    private func cancel(_ a: ContentAsk) {
        Task { await Repo.change("cancel_content_ask", ["askId": .string(a.id)]); await load() }
    }
}

struct FormatRef: Identifiable { var key: String; var id: String { key } }

/// A thumbnail idea in the grid: click to use it, with its lock in the corner (shown on hover unless locked).
private struct ThumbCell: View {
    var thumb: PackageThumbnail
    var picked: Bool
    var onPick: () -> Void
    var onLock: () -> Void
    var onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onPick) {
            ThumbTile(text: thumb.text, tone: thumb.tone, fontSize: 13, radius: Radius.tile)
        }
        .buttonStyle(.plain)
        .padding(3)
        .overlay { if picked { RoundedRectangle(cornerRadius: Radius.tile + 3).strokeBorder(Color.ink, lineWidth: 2) } }
        .overlay(alignment: .topTrailing) {
            if thumb.locked || hovering { LockToggle(locked: thumb.locked, action: onLock).padding(6) }
        }
        .overlay(alignment: .topLeading) { if thumb.isNew == true { UnreadDot().padding(8) } }
        .onHover { hovering = $0 }
        .contextMenu { Button("Remove", systemImage: "trash", role: .destructive, action: onRemove) }
        .help("Use this thumbnail")
    }
}

/// One format, edited in a sheet: its text, status, post day, and asks to Claude.
struct FormatSheet: View {
    var pkg: ContentPackage
    var formatKey: String
    var onChange: (ContentPackage) -> Void

    @Environment(\.dismiss) private var close
    @State private var key = ""
    @State private var text = ""
    @State private var status = "draft"
    @State private var postOn: String?
    @State private var saving: Task<Void, Never>?
    @State private var current: ContentPackage?

    private var p: ContentPackage { current ?? pkg }
    private var shown: [PackageFormat] { p.formats.filter(\.shown) }
    private var format: PackageFormat? { p.formats.first { $0.key == key } }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack {
                    Text(format?.name ?? "").textStyle(.section, medium: true, color: .ink)
                    Spacer()
                    Button { step(-1) } label: { Image(systemName: "chevron.up") }.help("Previous format").disabled(index <= 0)
                    Button { step(1) } label: { Image(systemName: "chevron.down") }.help("Next format").disabled(index >= shown.count - 1)
                    Button { Pasteboard.copy(text); Toasts.shared.show("Copied") } label: { Image(systemName: "doc.on.doc") }
                        .help("Copy").disabled(text.isEmpty)
                }
                .buttonStyle(.borderless)
                HStack(spacing: Space.l) {
                    Picker("Status", selection: Binding(get: { status }, set: { v in status = v; Task { await send(["status": .string(v)]) } })) {
                        Text("Draft").tag("draft")
                        Text("Ready").tag("ready")
                    }
                    .pickerStyle(.segmented).fixedSize()
                    DatePicker("Posts", selection: Binding(get: { postOn.map(Day.toLocal) ?? .now }, set: { d in
                        postOn = Day.fromLocal(d)
                        Task { await send(["postOn": .string(Day.fromLocal(d))]) }
                    }), displayedComponents: .date)
                    .fixedSize()
                    if postOn != nil {
                        Button("Clear") { postOn = nil; Task { await send(["postOn": nil]) } }.buttonStyle(.borderless)
                    }
                    Spacer()
                    Text("\(text.count) characters").textStyle(.meta, color: .mutedText).monospacedDigit()
                }
                .font(.geist(.control))
                TextEditor(text: $text)
                    .font(.geist(.body))
                    .scrollContentBackground(.hidden)
                    .padding(Space.s)
                    .background(Color.card, in: RoundedRectangle(cornerRadius: Radius.field))
                    .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.stroke))
                    .onChange(of: text) { _, new in
                        guard new != format?.text else { return }
                        saving?.cancel()
                        let k = key
                        saving = Task {
                            try? await Task.sleep(for: .milliseconds(800))
                            guard !Task.isCancelled else { return }
                            await send(["text": .string(new)], key: k)
                            saving = nil
                        }
                    }
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text("Ask Claude").textStyle(.heading, medium: true, color: .ink)
                    if p.asks.contains(where: { $0.isOpen && $0.about == "format" && $0.target == key }) {
                        WaitingLine()
                    } else {
                        FlowRow {
                            ForEach(text.trimmingCharacters(in: .whitespaces).isEmpty ? ["Write it from the draft"] : ["Shorter", "Punchier opening", "End with a question", "Plainer words"], id: \.self) { q in
                                AskButton(title: q) { Task { await ask(q) } }
                            }
                        }
                    }
                    AskBox(placeholder: "Ask Claude to change it") { await ask($0) }
                    AskThreadView(asks: p.asks.filter { $0.about == "format" && $0.target == key }) { a in
                        Task { await Repo.change("cancel_content_ask", ["askId": .string(a.id)]); await reload() }
                    }
                }
                .padding(Space.xl)
            }
            .frame(width: 300)
        }
        .frame(width: 900, height: 600)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { flush(); close() } }
        }
        .onAppear { key = formatKey; show() }
        .onDisappear { flush() }
    }

    private var index: Int { shown.firstIndex { $0.key == key } ?? 0 }

    private func step(_ by: Int) {
        flush()
        let i = index + by
        guard shown.indices.contains(i) else { return }
        key = shown[i].key
        show()
    }

    private func show() {
        text = format?.text ?? ""
        status = format?.status ?? "draft"
        postOn = format?.postOn
    }

    private func flush() {
        guard saving != nil else { return }
        saving?.cancel()
        saving = nil
        let t = text, k = key
        Task { await send(["text": .string(t)], key: k) }
    }

    private func send(_ change: Input, key k: String? = nil) async {
        var input = change
        input["id"] = .string(pkg.id)
        input["format"] = .string(k ?? key)
        if let data = await Repo.change("update_format", input), let fresh = try? JSONDecoder().decode(ContentPackage.self, from: data) {
            current = fresh
            onChange(fresh)
        }
    }

    private func ask(_ q: String) async {
        guard !q.isEmpty else { return }
        await Repo.change("ask_claude_for_content", ["about": "format", "id": .string(pkg.id), "target": .string(key), "text": .string(q)])
        await reload()
    }

    private func reload() async {
        if let fresh = try? await Repo.fetch("get_package", ["id": .string(pkg.id)], as: ContentPackage.self) {
            current = fresh
            onChange(fresh)
        }
    }
}
