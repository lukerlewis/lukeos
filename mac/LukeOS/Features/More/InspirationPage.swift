import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What's saved to Inspiration, kept in one place so the grid and an open item agree.
@MainActor @Observable
final class InspirationModel {
    static let shared = InspirationModel()

    var items: [InspirationItem] = []
    var tags: [TagCount] = []
    var loaded = false
    var saving = 0

    func load() async {
        if !loaded, let c = await Repo.cached("list_inspiration", as: [InspirationItem].self) { items = c }
        if let f = try? await Repo.fetch("list_inspiration", as: [InspirationItem].self) { items = f }
        if let t = try? await Repo.fetch("list_inspiration_tags", as: [TagCount].self) { tags = t }
        loaded = true
    }

    /// A pasted or typed link is saved as a link; anything else as a quote.
    func add(text raw: String, project: String? = nil) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let isLink = !text.contains(where: \.isWhitespace) && (text.hasPrefix("http://") || text.hasPrefix("https://") || text.hasPrefix("www."))
        var input: Input = isLink ? ["url": .string(text.hasPrefix("www.") ? "https://\(text)" : text)] : ["text": .string(text)]
        if let project { input["projectId"] = .string(project) }
        saving += 1
        Task {
            await Repo.change("add_inspiration", input)
            saving -= 1
            Toasts.shared.show("Saved to Inspiration")
            await load()
        }
    }

    /// Pictures and files dropped, pasted or picked: each is sent to `api/inspiration/upload` (4 MB at most).
    func upload(_ files: [(data: Data, name: String, type: String)], project: String? = nil) {
        guard !files.isEmpty else { return }
        saving += files.count
        Task {
            var failed = 0
            for f in files {
                var file = f
                if f.type.hasPrefix("image/"), f.type != "image/gif", f.data.count > 1_500_000, let small = Self.shrunk(f.data) {
                    file = (small, (f.name as NSString).deletingPathExtension + ".jpg", "image/jpeg")
                }
                if file.data.count > 4_000_000 { failed += 1; saving -= 1; continue }
                if SharedConfig.isDemo {
                    _ = try? await LukeAPI.shared.upload("api/inspiration/upload", data: file.data, contentType: file.type)
                } else {
                    var req = LukeAPI.shared.request("api/inspiration/upload")
                    req.httpMethod = "POST"
                    req.setValue(file.type, forHTTPHeaderField: "content-type")
                    req.setValue(file.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "File", forHTTPHeaderField: "x-file-name")
                    if let project { req.setValue(project, forHTTPHeaderField: "x-project-id") }
                    req.httpBody = file.data
                    req.timeoutInterval = LukeAPI.longTimeout
                    if (try? await LukeAPI.shared.send(req)) == nil { failed += 1 }
                }
                saving -= 1
            }
            Toasts.shared.show(failed == 0 ? "Saved to Inspiration" : failed == files.count ? "Couldn't save that." : "Couldn't save \(failed) of them.")
            await load()
        }
    }

    func delete(_ item: InspirationItem) {
        withAnimation(Motion.snappy) { items.removeAll { $0.id == item.id } }
        Task { await Repo.change("delete_inspiration", ["id": .string(item.id)]) }
        Toasts.shared.show("Moved to Trash") {
            Task {
                await Repo.change("restore_from_trash", ["type": "inspiration", "id": .string(item.id)])
                await InspirationModel.shared.load()
            }
        }
    }

    func update(_ id: String, _ changes: Input) {
        Task {
            await Repo.change("update_inspiration", changes.merging(["id": .string(id)]) { $1 })
            await load()
        }
    }

    /// A big picture as a JPEG no longer than 2400 px on its long side.
    nonisolated static func shrunk(_ data: Data, to side: CGFloat = 2400) -> Data? {
        guard let rep = NSBitmapImageRep(data: data) else { return nil }
        let w = CGFloat(rep.pixelsWide), h = CGFloat(rep.pixelsHigh)
        let scale = min(1, side / max(w, h, 1))
        let size = NSSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        guard let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        rep.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return out.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    /// Reads files from disk for uploading.
    nonisolated static func files(at urls: [URL]) -> [(data: Data, name: String, type: String)] {
        urls.compactMap { url in
            guard url.isFileURL, let data = try? Data(contentsOf: url) else { return nil }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            return (data, url.lastPathComponent, type)
        }
    }

    /// Saves whatever is on the clipboard: files, a picture, a link or text. Returns false when there was nothing to save.
    @discardableResult
    func paste(project: String? = nil) -> Bool {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            upload(Self.files(at: urls), project: project)
            return true
        }
        if let png = pb.data(forType: .png) {
            upload([(png, "Pasted.png", "image/png")], project: project)
            return true
        }
        if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            upload([(png, "Pasted.png", "image/png")], project: project)
            return true
        }
        if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add(text: s, project: project)
            return true
        }
        return false
    }
}

/// Inspiration: a wall of pictures, links, quotes and files. Search, filter by kind, project and tag; drop or paste to save.
struct InspirationPage: View {
    @Environment(AppModel.self) private var app
    @State private var model = InspirationModel.shared
    @State private var kind = "all"
    @State private var tag: String?
    @State private var projects: Set<String> = []
    @State private var query = ""
    @State private var adding = false
    @State private var width: CGFloat = 900
    @State private var dropping = false

    static let kinds: [(id: String, label: String)] = [
        ("all", "All"), ("image", "Pictures"), ("link", "Links"), ("video", "Videos"), ("text", "Quotes"), ("file", "Files"),
    ]

    private var shown: [InspirationItem] {
        model.items.filter { i in
            (kind == "all" || i.kind == kind)
                && (tag == nil || (i.tags ?? []).contains(tag!))
                && (projects.isEmpty || i.project.map { projects.contains($0.id) } == true)
                && (query.isEmpty || [i.title, i.body, i.note, i.summary, i.site].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(query)
                    || (i.tags ?? []).contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                let counts = ProjectChips.count(model.items, project: \.project)
                if !counts.isEmpty || !model.tags.isEmpty {
                    VStack(alignment: .leading, spacing: Space.s) {
                        ProjectChips(total: model.items.count, counts: counts, picked: $projects)
                        if !model.tags.isEmpty {
                            FlowRow(spacing: Space.s) {
                                ForEach(model.tags.prefix(30), id: \.tag) { t in
                                    ChipToggle(label: "#\(t.tag)", count: t.count, on: tag == t.tag) { tag = tag == t.tag ? nil : t.tag }
                                }
                            }
                        }
                    }
                }
                if !model.loaded && model.items.isEmpty {
                    DelayedSpinner()
                } else if model.items.isEmpty {
                    EmptyNote(text: "Nothing saved yet.", symbol: "lightbulb")
                } else if shown.isEmpty {
                    EmptyNote(text: "Nothing matches.")
                } else {
                    masonry
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.section * 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .background(Color.page)
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: Radius.card)
                    .strokeBorder(Color.ink, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                    .background(Color.ink.opacity(0.04), in: .rect(cornerRadius: Radius.card))
                    .padding(Space.m)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .image, .url, .plainText], isTargeted: $dropping) { providers in
            drop(providers)
            return true
        }
        .focusable()
        .focusEffectDisabled()
        .onPasteCommand(of: [.fileURL, .image, .png, .tiff, .url, .plainText]) { _ in model.paste() }
        .navigationTitle("Inspiration")
        .navigationSubtitle(model.saving > 0 ? "Saving…" : "")
        .searchable(text: $query, placement: .toolbar, prompt: "Search")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Kind", selection: $kind) {
                    ForEach(Self.kinds, id: \.id) { Text($0.label).tag($0.id) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Link or quote…", systemImage: "link") { adding = true }
                    Button("Pictures or files…", systemImage: "photo") { pickFiles() }
                    Button("Paste", systemImage: "doc.on.clipboard") { if !model.paste() { Toasts.shared.show("Nothing to paste.") } }
                } label: {
                    Label("Add", systemImage: "plus")
                } primaryAction: {
                    adding = true
                }
                .help("Add to Inspiration")
            }
        }
        .sheet(isPresented: $adding) { AddInspirationSheet() }
        .loads { await model.load() }
    }

    // MARK: Masonry

    private var masonry: some View {
        let count = max(2, min(6, Int((width - Space.page * 2) / 230)))
        let columns = split(shown, into: count)
        return HStack(alignment: .top, spacing: Space.l) {
            ForEach(columns.indices, id: \.self) { c in
                LazyVStack(spacing: Space.l) {
                    ForEach(columns[c]) { item in
                        InspirationCard(item: item)
                            .onTapGesture { app.push(.inspiration(item.id)) }
                            .contextMenu { InspirationMenu(item: item) }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// Fills the shortest column first, so the wall stays level.
    private func split(_ list: [InspirationItem], into count: Int) -> [[InspirationItem]] {
        var cols = Array(repeating: [InspirationItem](), count: count)
        var heights = Array(repeating: CGFloat(0), count: count)
        for i in list {
            let h: CGFloat = i.thumb != nil || i.image != nil ? min(max(i.ratio, 0.3), 2.2) + 0.25
                : i.kind == "text" ? 0.35 + CGFloat(min(i.body?.count ?? 0, 400)) / 260 : 0.5
            let c = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            cols[c].append(i)
            heights[c] += h + 0.08
        }
        return cols
    }

    // MARK: Adding

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .pdf, .movie, .data]
        guard panel.runModal() == .OK else { return }
        model.upload(InspirationModel.files(at: panel.urls))
    }

    private func drop(_ providers: [NSItemProvider]) {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    let files = InspirationModel.files(at: [url])
                    Task { @MainActor in InspirationModel.shared.upload(files) }
                }
            } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                p.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in InspirationModel.shared.upload([(data, "Dropped.png", "image/png")]) }
                }
            } else if p.canLoadObject(ofClass: URL.self) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in InspirationModel.shared.add(text: url.absoluteString) }
                }
            } else if p.canLoadObject(ofClass: String.self) {
                _ = p.loadObject(ofClass: String.self) { s, _ in
                    guard let s else { return }
                    Task { @MainActor in InspirationModel.shared.add(text: s) }
                }
            }
        }
    }
}

/// What a saved thing can do, from its right-click menu.
struct InspirationMenu: View {
    var item: InspirationItem
    @Environment(AppModel.self) private var app
    @State private var store = TaskStore.shared

    var body: some View {
        Button("Open", systemImage: "arrow.up.right.square") { app.push(.inspiration(item.id)) }
        if let url = item.url {
            Button("Open Link", systemImage: "safari") { openInBrowser(url) }
            Button("Copy Link", systemImage: "link") { Pasteboard.copy(url) }
        }
        if item.kind == "text", let body = item.body {
            Button("Copy Text", systemImage: "doc.on.doc") { Pasteboard.copy(body) }
        }
        Picker(selection: Binding(get: { item.project?.id ?? "" }, set: { InspirationModel.shared.update(item.id, ["projectId": $0.isEmpty ? .null : .string($0)]) })) {
            Text("No project").tag("")
            ForEach(store.projects) { p in Text(p.name).tag(p.id) }
        } label: {
            Label("Project", systemImage: "folder")
        }
        .pickerStyle(.menu)
        AskClaudeButton(kind: "inspiration", id: item.id, title: item.title ?? item.body ?? item.url ?? "Inspiration")
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { InspirationModel.shared.delete(item) }
    }
}

/// One tile on the wall: the picture, the quote, or the link's title and site.
struct InspirationCard: View {
    var item: InspirationItem
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let thumb = item.thumb ?? item.image {
                Color.muted
                    .aspectRatio(1 / min(max(item.ratio, 0.3), 2.2), contentMode: .fit)
                    .overlay { RemoteImage(path: thumb, contentMode: .fill) }
                    .clipped()
                    .overlay {
                        if item.kind == "video" {
                            Image(systemName: "play.fill").font(.system(size: 16)).foregroundStyle(.white)
                                .frame(width: 40, height: 40).background(.black.opacity(0.55), in: .circle)
                        }
                    }
                if let t = item.title, !t.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t).textStyle(.preview, medium: true, color: .ink).lineLimit(2)
                        if let site = item.site { Text(site).textStyle(.tag, color: .mutedText).lineLimit(1) }
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if item.kind == "text", let body = item.body {
                VStack(alignment: .leading, spacing: Space.s) {
                    Image(systemName: "quote.opening").font(.icon(.row)).foregroundStyle(Color.disabled)
                    Text(body).textStyle(.control, color: .text).lineSpacing(4).lineLimit(14)
                        .multilineTextAlignment(.leading)
                    if let source = item.site ?? item.title, !source.isEmpty {
                        Text(source).textStyle(.tag, color: .mutedText).lineLimit(1)
                    }
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: Space.s) {
                    Image(systemName: item.kind == "link" ? "link" : item.kind == "video" ? "play.rectangle" : "doc")
                        .font(.icon(.bar)).foregroundStyle(Color.icon)
                    Text(item.title ?? item.url ?? "Untitled").textStyle(.preview, medium: true, color: .ink).lineLimit(3)
                        .multilineTextAlignment(.leading)
                    if let site = item.site { Text(site).textStyle(.tag, color: .mutedText).lineLimit(1) }
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(hovering && item.image == nil && item.thumb == nil ? Color.raised : Color.card)
        .clipShape(.rect(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(hovering ? Color.strokeStrong : Color.hairline, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            if item.madeBy?.isClaude == true {
                ClaudeMark(madeBy: item.madeBy).padding(Space.s)
            }
        }
        .contentShape(.rect(cornerRadius: Radius.card))
        .onHover { hovering = $0 }
    }
}

/// Paste a link or write a quote.
struct AddInspirationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Add to Inspiration").textStyle(.heading, medium: true, color: .ink)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.geist(.body))
                    .foregroundStyle(Color.text)
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                if text.isEmpty {
                    Text("Paste a link or write a quote").font(.geist(.body)).foregroundStyle(Color.disabled)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .padding(Space.s)
            .frame(height: 130)
            .background(Color.card, in: .rect(cornerRadius: Radius.field))
            .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.strokeStrong, lineWidth: 1))
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    InspirationModel.shared.add(text: text)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(Space.xl)
        .frame(width: 480)
        .background(Color.page)
        .onAppear { focused = true }
    }
}

// MARK: One item

/// One saved thing, large, with its title, source, Claude's description, tags, project and Luke's note.
struct InspirationItemPage: View {
    var itemId: String
    @Environment(AppModel.self) private var app
    @State private var item: InspirationItem?
    @State private var title = ""
    @State private var note = ""
    @State private var newTag = ""
    @State private var store = TaskStore.shared
    @State private var noteSave: Task<Void, Never>?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            Group {
                if let item {
                    if item.image != nil {
                        HStack(alignment: .top, spacing: Space.section) {
                            picture(item).frame(maxWidth: .infinity)
                            details(item).frame(width: 320)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: Space.xxl) {
                            if item.kind == "text", let body = item.body {
                                Text(body).textStyle(.section, color: .ink).lineSpacing(6).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            details(item)
                        }
                        .frame(maxWidth: 620, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                } else if loaded {
                    EmptyNote(text: "It's gone.", symbol: "lightbulb")
                } else {
                    DelayedSpinner()
                }
            }
            .frame(maxWidth: 1100)
            .padding(.horizontal, Space.page)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.section * 2)
            .frame(maxWidth: .infinity)
        }
        .background(Color.page)
        .navigationTitle(item?.title?.isEmpty == false ? item!.title! : "Inspiration")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let url = item?.url {
                    Button { openInBrowser(url) } label: { Label("Open link", systemImage: "safari") }.help("Open link")
                }
                if let item {
                    Menu {
                        if let url = item.url { Button("Copy Link", systemImage: "link") { Pasteboard.copy(url) } }
                        if let body = item.body, item.kind == "text" { Button("Copy Text", systemImage: "doc.on.doc") { Pasteboard.copy(body) } }
                        AskClaudeButton(kind: "inspiration", id: item.id, title: item.title ?? item.body ?? "Inspiration")
                        Divider()
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            InspirationModel.shared.delete(item)
                            if !app.path.isEmpty { app.path.removeLast() }
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                }
            }
        }
        .loads { await load() }
        .onDisappear { saveNote() }
    }

    private func picture(_ item: InspirationItem) -> some View {
        RemoteImage(path: item.image)
            .clipShape(.rect(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.hairline, lineWidth: 1))
            .frame(maxHeight: 760, alignment: .top)
    }

    private func details(_ item: InspirationItem) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if item.kind != "text" {
                TextField("Untitled", text: $title, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.geist(.section, medium: true))
                    .tracking(LukeType.section.tracking)
                    .foregroundStyle(Color.ink)
                    .onSubmit { saveTitle() }
            }
            if let url = item.url {
                Button { openInBrowser(url) } label: {
                    Label(item.site ?? URL(string: url)?.host() ?? url, systemImage: "arrow.up.right.square")
                        .font(.geist(.preview, medium: true))
                        .foregroundStyle(Color.subtleText)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
            }
            if let s = item.summary, !s.isEmpty {
                HStack(alignment: .top, spacing: Space.line) {
                    Image(systemName: "sparkle").font(.icon(.meta)).foregroundStyle(Color.mutedText).padding(.top, 2)
                    Text(s).textStyle(.preview, color: .mutedText).lineSpacing(3).textSelection(.enabled)
                }
            }

            Card {
                row("Project") {
                    Picker("Project", selection: Binding(get: { item.project?.id ?? "" }, set: { setProject($0) })) {
                        Text("No project").tag("")
                        ForEach(store.projects) { p in Text(p.name).tag(p.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Hairline()
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Tags").textStyle(.meta, color: .mutedText)
                    FlowRow(spacing: Space.xs) {
                        ForEach(item.tags ?? [], id: \.self) { t in
                            Button { removeTag(t) } label: {
                                HStack(spacing: 3) {
                                    Text("#\(t)")
                                    Image(systemName: "xmark").font(.system(size: 8, weight: .semibold)).foregroundStyle(Color.icon)
                                }
                                .font(.geist(.tag, medium: true))
                                .foregroundStyle(Color.subtleText)
                                .padding(.horizontal, 7)
                                .frame(height: Size.chip)
                                .background(Color.raised, in: .rect(cornerRadius: Radius.tag))
                                .overlay(RoundedRectangle(cornerRadius: Radius.tag).strokeBorder(Color.stroke, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .help("Remove tag")
                        }
                        TextField("Add a tag", text: $newTag)
                            .textFieldStyle(.plain)
                            .font(.geist(.preview))
                            .frame(width: 90, height: Size.chip)
                            .onSubmit { addTag() }
                    }
                }
                .padding(.horizontal, Space.inset)
                .padding(.vertical, Space.m)
                if let made = item.createdAt {
                    Hairline()
                    row("Saved") {
                        HStack(spacing: Space.xs) {
                            ClaudeMark(madeBy: item.madeBy)
                            Text(Stamp.relative(made)).textStyle(.preview, color: .text)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: Space.s) {
                Text("Note").textStyle(.meta, color: .mutedText)
                TextEditor(text: $note)
                    .font(.geist(.body))
                    .foregroundStyle(Color.text)
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(Space.s)
                    .frame(height: 120)
                    .background(Color.card, in: .rect(cornerRadius: Radius.field))
                    .overlay(RoundedRectangle(cornerRadius: Radius.field).strokeBorder(Color.stroke, lineWidth: 1))
                    .onChange(of: note) { _, _ in
                        noteSave?.cancel()
                        noteSave = Task {
                            try? await Task.sleep(for: .milliseconds(800))
                            if !Task.isCancelled { saveNote() }
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        HStack {
            Text(label).textStyle(.meta, color: .mutedText)
            Spacer()
            value()
        }
        .padding(.horizontal, Space.inset)
        .frame(minHeight: Size.rowMin)
    }

    private func load() async {
        let input: Input = ["id": .string(itemId)]
        if item == nil {
            let known = InspirationModel.shared.items.first { $0.id == itemId }
            let cached = await Repo.cached("get_inspiration", input, as: InspirationItem.self)
            if let first = cached ?? known { apply(first) }
        }
        if let f = try? await Repo.fetch("get_inspiration", input, as: InspirationItem.self) { apply(f) }
        loaded = true
    }

    private func apply(_ i: InspirationItem) {
        let first = item == nil
        item = i
        if first {
            title = i.title ?? ""
            note = i.note ?? ""
        }
    }

    private func saveTitle() {
        guard let item, title != (item.title ?? "") else { return }
        self.item?.title = title
        InspirationModel.shared.update(itemId, ["title": .string(title)])
    }

    private func saveNote() {
        guard let item, note != (item.note ?? "") else { return }
        self.item?.note = note
        Task { await Repo.change("update_inspiration", ["id": .string(itemId), "note": .string(note)]) }
    }

    private func setProject(_ id: String) {
        item?.project = store.projects.first { $0.id == id }?.ref
        InspirationModel.shared.update(itemId, ["projectId": id.isEmpty ? .null : .string(id)])
    }

    private func addTag() {
        let t = newTag.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "#"))).lowercased()
        newTag = ""
        guard !t.isEmpty, !(item?.tags ?? []).contains(t) else { return }
        item?.tags = (item?.tags ?? []) + [t]
        InspirationModel.shared.update(itemId, ["addTags": [.string(t)]])
    }

    private func removeTag(_ t: String) {
        item?.tags?.removeAll { $0 == t }
        InspirationModel.shared.update(itemId, ["removeTags": [.string(t)]])
    }
}
