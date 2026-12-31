// Ce que montre la fenêtre : le champ, la liste ou la grille, et le rappel des touches.
import SwiftUI
import UniformTypeIdentifiers

struct PaletteView: View {
    @ObservedObject var model: PaletteModel
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            Footer(model: model)
        }
        .ignoresSafeArea()
        .onAppear { typing = true }
        .onChange(of: model.session) { typing = true }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if model.mode == .root {
                Image(systemName: model.mode.symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 24)
            } else {
                Button(action: model.goBack) {
                    Image(systemName: model.mode.symbol).font(.system(size: 17, weight: .medium)).frame(width: 24, height: 28)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Revenir")
            }
            if let removal = model.removal {
                Text(removal.app.trashed == nil ? "Désinstaller \(removal.app.title)" : "Nettoyer les restes de \(removal.app.title)").font(.system(size: 20)).frame(maxWidth: .infinity, alignment: .leading)
            } else if model.mode == .speed {
                Text(model.mode.title).font(.system(size: 20)).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(model.mode.placeholder, text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 20)).focused($typing)
                    .autocorrectionDisabled()
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 58)
    }

    @ViewBuilder private var content: some View {
        switch model.mode {
        case .root: RootList(model: model)
        case .clipboard: ClipboardView(model: model)
        case .emoji:
            CellGrid(model: model, sections: model.emojis, columns: PaletteModel.emojiColumns, empty: "Aucun emoji") { emoji in
                Text(emoji.emoji).font(.system(size: 32)).padding(6).fixedSize().accessibilityLabel(emoji.label)
            }
        case .lucide:
            CellGrid(model: model, sections: model.icons, columns: PaletteModel.lucideColumns, empty: "Aucune icône") { icon in
                Image(nsImage: icon.image).resizable().frame(width: 26, height: 26).accessibilityLabel(icon.name)
            }
        case .translate: TranslationView(item: model.translated)
        case .speed: SpeedView(state: model.speed)
        case .uninstall:
            if let removal = model.removal { RemovalView(model: model, removal: removal) } else { RootList(model: model) }
        }
    }
}

// MARK: - Listes

private struct SectionTitle: View {
    let title: String

    var body: some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
    }
}

/// Le fond de l'élément choisi.
private struct Highlight: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content.background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(on ? 0.1 : 0)))
            .contentShape(Rectangle())
    }
}

/// Les sections d'une liste, avec l'indice de leur premier élément.
private func indexed<T>(_ sections: [PaletteModel.Section<T>]) -> [(start: Int, section: PaletteModel.Section<T>)] {
    var start = 0
    return sections.map { section in
        defer { start += section.items.count }
        return (start, section)
    }
}

private struct Results<Content: View>: View {
    @ObservedObject var model: PaletteModel
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) { content }.padding(.horizontal, 8).padding(.bottom, 8)
            }
            .scrollIndicators(.never)
            .onAppear { if model.selection > 0 { proxy.scrollTo(model.selection, anchor: .center) } }
            // Le premier élément laisse voir le titre de sa section.
            .onChange(of: model.selection) { _, index in proxy.scrollTo(index, anchor: index == 0 ? .bottom : nil) }
            .id("\(model.session) \(model.query) \(model.filter?.rawValue ?? "")")
        }
    }
}

private struct Empty: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 14)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RootList: View {
    @ObservedObject var model: PaletteModel

    var body: some View {
        if model.roots.isEmpty {
            Empty(text: "Aucun résultat")
        } else {
            Results(model: model) {
                ForEach(indexed(model.roots), id: \.start) { start, section in
                    SectionTitle(title: section.title)
                    ForEach(Array(section.items.enumerated()), id: \.element.id) { offset, item in
                        row(item, index: start + offset).id(start + offset)
                    }
                }
            }
        }
    }

    private func row(_ item: RootItem, index: Int) -> some View {
        HStack(spacing: 12) {
            RootIcon(target: item.target).frame(width: 26, height: 26)
            Text(item.title).font(.system(size: 14)).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            Spacer(minLength: 12)
            Text(item.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
        }
        .padding(.horizontal, 10).frame(height: 38)
        .modifier(Highlight(on: index == model.selection))
        .onTapGesture { model.select(index); model.run(.paste) }
        .accessibilityAddTraits(index == model.selection ? [.isButton, .isSelected] : .isButton)
    }
}

private struct RootIcon: View {
    let target: RootItem.Target

    var body: some View {
        switch target {
        case .app(let url): Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        case .setting: Image(nsImage: Self.settings).resizable()
        case .mode(let mode): badge(mode.symbol)
        case .tool(let tool): badge(tool.symbol)
        // L'icône du type, pas celle du fichier : la lire demanderait l'accès à Documents ou au Bureau.
        case .file(_, let type): Image(nsImage: NSWorkspace.shared.icon(for: type ?? .data)).resizable()
        case .result: badge("equal")
        case .finder: Image(nsImage: Self.finder).resizable()
        }
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 23, height: 23)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.gradient))
    }

    private static let finder = NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
    private static let settings = NSWorkspace.shared.icon(forFile: "/System/Applications/System Settings.app")
}

// MARK: - Traduction et débit

private struct TranslationView: View {
    let item: Translated?

    var body: some View {
        if let item {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(Translator.name(item.from))
                    Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                    Text(Translator.name(item.to))
                }
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Le champ n'a qu'une ligne : un texte plus long se relit ici.
                        if item.text.count > 60 || item.text.contains("\n") {
                            Text(item.text).font(.system(size: 13)).foregroundStyle(.secondary)
                            Divider()
                        }
                        switch item.state {
                        case .waiting: ProgressView().controlSize(.small)
                        case .done(let text): Text(text).font(.system(size: 18)).textSelection(.enabled)
                        case .failed(let text): Text(text).font(.system(size: 14)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.bottom, 14)
                }
            }
        } else {
            Empty(text: "La traduction se fait sur ton Mac, sans Internet")
        }
    }
}

private struct SpeedView: View {
    let state: SpeedState

    var body: some View {
        switch state {
        case .running:
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("Mesure en cours, environ 15 secondes…").font(.system(size: 14)).foregroundStyle(.secondary)
            }
        case .failed: Empty(text: "La mesure a échoué. Vérifie que le Mac est connecté à Internet.")
        case .done(let speed):
            HStack(spacing: 0) {
                value("Descendant", "arrow.down", Speed.rate(speed.down), "Mbit/s")
                value("Montant", "arrow.up", Speed.rate(speed.up), "Mbit/s")
                value("Latence", "timer", "\(Int(speed.latency.rounded()))", "ms")
            }
            .padding(.horizontal, 20)
        }
    }

    private func value(_ title: String, _ symbol: String, _ number: String, _ unit: String) -> some View {
        VStack(spacing: 8) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(number).font(.system(size: 44, weight: .medium)).monospacedDigit()
                Text(unit).font(.system(size: 14)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Désinstallation

private struct RemovalView: View {
    @ObservedObject var model: PaletteModel
    let removal: Removal

    var body: some View {
        switch removal.state {
        case .searching: waiting("Recherche des fichiers de \(removal.app.title)…")
        case .working: waiting("Mise à la corbeille…")
        case .stopped(let text): Empty(text: text)
        case .done(let text) where removal.items.isEmpty: Empty(text: text)
        case .done(let text):
            VStack(spacing: 0) {
                Text(text).font(.system(size: 14)).multilineTextAlignment(.center).padding(14)
                Divider()
                list
            }
        case .ready: list
        }
    }

    private func waiting(_ text: String) -> some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(text).font(.system(size: 14)).foregroundStyle(.secondary)
        }
    }

    private var list: some View {
        Results(model: model) {
            if removal.state == .ready {
                SectionTitle(title: "App")
                row(0, icon: { Image(nsImage: NSWorkspace.shared.icon(forFile: (removal.app.trashed ?? removal.app.url).path)).resizable().frame(width: 22, height: 22) },
                    title: removal.app.title, detail: removal.app.trashed == nil ? removal.app.url.path : "Déjà à la corbeille", size: removal.appSize)
            }
            ForEach(["Ses fichiers", "Peut-être à elle, à vérifier", "Effacé pour de bon, sans passer par la corbeille"], id: \.self) { title in
                let part = Array(removal.items.enumerated()).filter { section($0.element) == title }
                if !part.isEmpty {
                    SectionTitle(title: title)
                    ForEach(part, id: \.element.id) { index, item in
                        let on = removal.checked.contains(item.id)
                        row(index + 1, icon: {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 16))
                                .foregroundStyle(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                                .opacity(removal.state == .ready ? 1 : 0)
                        }, title: item.place, detail: item.detail, size: item.size)
                            .accessibilityValue(on ? "coché" : "décoché")
                    }
                }
            }
        }
    }

    private func section(_ item: Leftover) -> String {
        if !item.keys.isEmpty { return "Effacé pour de bon, sans passer par la corbeille" }
        return item.sure ? "Ses fichiers" : "Peut-être à elle, à vérifier"
    }

    private func row(_ index: Int, @ViewBuilder icon: () -> some View, title: String, detail: String, size: Int64?) -> some View {
        HStack(spacing: 10) {
            icon().frame(width: 24)
            Text(title).font(.system(size: 13)).frame(width: 130, alignment: .leading)
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(size.map(fileSize) ?? "").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).frame(height: 32)
        .modifier(Highlight(on: index == model.selection))
        .onTapGesture { model.select(index); model.toggleLeftover() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(index == model.selection ? [.isButton, .isSelected] : .isButton)
        .id(index)
    }
}

private func fileSize(_ bytes: Int64) -> String {
    bytes == 0 ? "vide" : bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "fr_FR")))
}

// MARK: - Grilles

private struct CellGrid<Item, Cell: View>: View {
    @ObservedObject var model: PaletteModel
    let sections: [PaletteModel.Section<Item>]
    let columns: Int
    let empty: String
    @ViewBuilder let cell: (Item) -> Cell

    var body: some View {
        if sections.isEmpty {
            Empty(text: empty)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(indexed(sections), id: \.start) { start, section in
                            SectionTitle(title: section.title)
                            ForEach(Grid.rows([section.items.count], columns: columns), id: \.lowerBound) { row in
                                line(section.items, row: row, start: start).id(start + row.lowerBound)
                            }
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 8)
                }
                .scrollIndicators(.never)
                .onChange(of: model.selection) { _, index in
                    guard let row = rowStart(index) else { return }
                    proxy.scrollTo(row, anchor: row == 0 ? .bottom : nil)
                }
                .id("\(model.session) \(model.query)")
            }
        }
    }

    private func rowStart(_ index: Int) -> Int? {
        Grid.rows(sections.map(\.items.count), columns: columns).first { $0.contains(index) }?.lowerBound
    }

    private func line(_ items: [Item], row: Range<Int>, start: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(0 ..< columns, id: \.self) { column in
                let offset = row.lowerBound + column
                if offset < row.upperBound {
                    cell(items[offset]).frame(maxWidth: .infinity).frame(height: 60)
                        .modifier(Highlight(on: start + offset == model.selection))
                        .onTapGesture { model.select(start + offset); model.run(.paste) }
                        .accessibilityAddTraits(start + offset == model.selection ? [.isButton, .isSelected] : .isButton)
                } else {
                    Color.clear.frame(maxWidth: .infinity).frame(height: 60)
                }
            }
        }
    }
}

// MARK: - Presse-papiers

private struct ClipboardView: View {
    @ObservedObject var model: PaletteModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                chip("Tout", nil)
                ForEach(ClipKind.allCases, id: \.self) { chip($0.title, $0) }
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Divider()
            if model.clips.isEmpty {
                Empty(text: model.query.isEmpty && model.filter == nil ? model.emptyHistory() : "Aucune copie trouvée")
            } else {
                HStack(spacing: 0) {
                    list.frame(width: 300)
                    Divider()
                    if let clip = model.selectedClip { ClipPreview(clip: clip, store: model.store).id(clip.id) }
                }
            }
        }
    }

    private func chip(_ title: String, _ kind: ClipKind?) -> some View {
        Button { model.setFilter(kind) } label: {
            Text(title).font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .foregroundStyle(model.filter == kind ? .primary : .secondary)
                .background(Capsule().fill(.primary.opacity(model.filter == kind ? 0.12 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.filter == kind ? .isSelected : [])
    }

    private var list: some View {
        Results(model: model) {
            ForEach(indexed(model.clips), id: \.start) { start, section in
                SectionTitle(title: section.title)
                ForEach(Array(section.items.enumerated()), id: \.element.id) { offset, clip in
                    row(clip, index: start + offset).id(start + offset)
                }
            }
        }
    }

    private func row(_ clip: Clip, index: Int) -> some View {
        HStack(spacing: 10) {
            ClipIcon(clip: clip, store: model.store).frame(width: 22, height: 22)
            Text(clip.title).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).frame(height: 34)
        .modifier(Highlight(on: index == model.selection))
        .onTapGesture(count: 2) { model.select(index); model.run(.paste) }
        .simultaneousGesture(TapGesture().onEnded { model.select(index) })
        .accessibilityAddTraits(index == model.selection ? [.isButton, .isSelected] : .isButton)
    }
}

private struct ClipIcon: View {
    let clip: Clip
    let store: ClipStore

    var body: some View {
        if clip.kind == .color, let color = ClipColor.parse(clip.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            Circle().fill(Color(nsColor: color)).overlay(Circle().strokeBorder(.primary.opacity(0.2))).padding(2)
        } else if clip.kind == .image, let url = store.imageURL(clip), let image = Thumbnails.image(url, side: 64) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else if clip.kind == .file, let file = clip.files.first {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable()
        } else {
            Image(systemName: clip.kind.symbol).font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }
}

private struct ClipPreview: View {
    let clip: Clip
    let store: ClipStore

    var body: some View {
        VStack(spacing: 0) {
            preview.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            VStack(spacing: 5) {
                ForEach(details, id: \.0) { name, value in
                    HStack {
                        Text(name).foregroundStyle(.secondary)
                        Spacer()
                        Text(value).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            .font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 10)
        }
    }

    @ViewBuilder private var preview: some View {
        if clip.kind == .image, let url = store.imageURL(clip), let image = Thumbnails.image(url, side: 1_000) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).padding(16)
        } else if clip.kind == .color, let color = ClipColor.parse(clip.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            VStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: color)).frame(width: 110, height: 110)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.15)))
                Text(clip.text).font(.system(size: 13, design: .monospaced))
            }
        } else {
            ScrollView {
                Text(String(clip.text.prefix(5_000))).font(.system(size: 12.5, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }
    }

    private var details: [(String, String)] {
        var rows: [(String, String)] = []
        if let app = clip.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
            rows.append(("Copié depuis", Launcher.localizedName(url) ?? url.deletingPathExtension().lastPathComponent))
        }
        rows.append(("Le", clip.used.formatted(.dateTime.day().month(.wide).hour().minute().locale(Locale(identifier: "fr_FR")))))
        switch clip.kind {
        case .image: rows.append(("Poids", Int64(clip.bytes).formatted(.byteCount(style: .file).locale(Locale(identifier: "fr_FR")))))
        case .file: rows.append(("Fichiers", "\(clip.files.count)"))
        default: rows.append(("Caractères", "\(clip.text.count)"))
        }
        return rows
    }
}

/// Les images réduites, pour ne pas décoder une capture d'écran entière à chaque ligne.
private enum Thumbnails {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 150
        return cache
    }()

    static func image(_ url: URL, side: Int) -> NSImage? {
        let key = "\(side) \(url.lastPathComponent)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
              ] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: small, size: NSSize(width: small.width / 2, height: small.height / 2))
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - Pied

private struct Footer: View {
    @ObservedObject var model: PaletteModel

    var body: some View {
        HStack(spacing: 14) {
            Text(caption).lineLimit(1).foregroundStyle(.secondary)
            Spacer()
            ForEach(hints, id: \.key) { hint in
                HStack(spacing: 6) {
                    Text(hint.label)
                    Text(hint.key).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.primary.opacity(0.08)))
                }
                .fixedSize()
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 16).frame(height: 38)
    }

    private var caption: String {
        switch model.mode {
        case .root, .clipboard, .translate, .speed: ""
        case .emoji: model.selectedEmoji?.label ?? ""
        case .lucide: model.selectedIcon?.name ?? ""
        case .uninstall: model.removal.map { $0.state == .ready ? footer($0) : "" } ?? ""
        }
    }

    private func footer(_ removal: Removal) -> String {
        let count = removal.chosen.count + (removal.app.trashed == nil ? 1 : 0)
        return "\(count) élément\(count > 1 ? "s" : ""), \(fileSize(removal.bytes))"
    }

    private var hints: [(label: String, key: String)] {
        switch model.mode {
        case .root:
            guard let item = model.selectedRoot else { return [] }
            let pin = (model.isPinned(item) ? "Retirer des favoris" : "Épingler", "⌘P")
            return switch item.target {
            case .result: [("Coller", "↩"), ("Copier", "⌘↩")]
            case .file: [("Ouvrir", "↩"), ("Montrer dans le Finder", "⌘↩")]
            case .app: [("Ouvrir", "↩"), ("Montrer dans le Finder", "⌘↩"), pin]
            case .setting: [("Ouvrir", "↩"), pin]
            case .mode, .tool, .finder: [("Ouvrir", "↩")]
            }
        case .clipboard:
            return [("Coller", "↩"), ("Texte brut", "⇧↩"), ("Copier", "⌘↩"), (model.selectedClip?.pinned == true ? "Retirer" : "Favori", "⌘P"),
             ("Supprimer", "⌘⌫"), ("Filtrer", "⇥")]
        case .emoji: return [("Coller", "↩"), ("Copier", "⌘↩")]
        case .translate: return [("Coller", "↩"), ("Copier", "⌘↩"), ("Inverser", "⇥"), ("Google Traduction", "⇧↩")]
        case .speed: return model.speed == .running ? [("Revenir", "esc")] : [("Recommencer", "↩"), ("Copier", "⌘↩")]
        case .uninstall:
            let back = (model.removal?.app.trashed == nil ? "Revenir" : "Fermer", "esc")
            return switch model.removal?.state {
            case nil: [("Voir ses fichiers", "↩")]
            case .ready: [("Cocher", "↩"), ("Montrer", "⌘↩"), ("Mettre à la corbeille", "⌘⌫")]
            case .done where model.removal?.items.isEmpty == false: [("Montrer", "⌘↩"), back]
            case .searching, .stopped, .done: [back]
            case .working: []
            }
        case .lucide: return [("Coller le composant", "↩"), ("Coller le nom", "⇧↩"), ("Copier le SVG", "⌘↩")]
        }
    }
}
