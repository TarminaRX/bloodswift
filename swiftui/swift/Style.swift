import SwiftUI

/// Mirrors `Mod` in `style.blood`.
struct Mod: Equatable {
    let name: String
    let text: String
    let args: [Double]
}

extension Mod: Decodable {
    private enum Key: CodingKey { case name, text, args }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        name = try c.decode(String.self, forKey: .name)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        args = try c.decodeIfPresent([Double].self, forKey: .args) ?? []
    }
}

extension Node {
    func mod(_ name: String) -> Mod? { mods.last { $0.name == name } }

    var role: ButtonRole? { mod("destructive") != nil ? .destructive : mod("cancel") != nil ? .cancel : nil }

    var spacing: CGFloat? { mod("spacing").map { CGFloat($0.args[0]) } }

    /// The alignment asked for, else centred.
    var alignment: Alignment {
        switch mod("align")?.text {
        case "leading": .leading
        case "trailing": .trailing
        case "top": .top
        case "bottom": .bottom
        default: .center
        }
    }

    /// Columns line up their leading edges unless asked otherwise.
    var stackAlignment: HorizontalAlignment { mod("align") == nil ? .leading : alignment.horizontal }
}

extension Mod {
    @MainActor func apply(to view: AnyView, alignment: Alignment) -> AnyView {
        let n = CGFloat(args.first ?? 0)
        return switch name {
        case "font": AnyView(view.font(font))
        case "fontSize": AnyView(view.modifier(Scaled(n)))
        case "weight": AnyView(view.fontWeight(weight))
        case "foreground": AnyView(view.foregroundStyle(color))
        case "background": AnyView(view.background(color))
        case "padding": AnyView(view.padding(n))
        case "width": AnyView(view.frame(width: n, alignment: alignment))
        case "height": AnyView(view.frame(height: n, alignment: alignment))
        case "maxWidth": AnyView(view.frame(maxWidth: n, alignment: alignment))
        case "fill": AnyView(view.frame(maxWidth: .infinity, alignment: alignment))
        case "corner": AnyView(view.clipShape(RoundedRectangle(cornerRadius: n)))
        case "disabled": AnyView(view.disabled(n != 0))
        case "label": text.isEmpty ? AnyView(view.accessibilityHidden(true)) : AnyView(view.accessibilityLabel(text))
        case "prominent": AnyView(view.buttonStyle(.borderedProminent))
        case "segmented": AnyView(view.pickerStyle(.segmented))
        case "shortcut": shortcut(view)
        #if os(iOS)
        case "keyboard": AnyView(view.keyboardType(keyboard).autocorrectionDisabled(text == "email" || text == "url"))
        case "capitalize": AnyView(view.textInputAutocapitalization(capitalization))
        #endif
        // "spacing", "align", the button roles, "offset" and "animated" are read by the views themselves.
        default: view
        }
    }

    /// "cmd+shift+z": modifiers, then one key.
    @MainActor private func shortcut(_ view: AnyView) -> AnyView {
        var parts = text.lowercased().split(separator: "+").map(String.init)
        guard let name = parts.popLast() else { return view }
        let key: KeyEquivalent
        switch name {
        case "return": key = .return
        case "escape": key = .escape
        case "delete": key = .delete
        case "space": key = .space
        case "tab": key = .tab
        case "up": key = .upArrow
        case "down": key = .downArrow
        case "left": key = .leftArrow
        case "right": key = .rightArrow
        default:
            guard name.count == 1 else { return view }
            key = KeyEquivalent(Character(name))
        }
        var modifiers: EventModifiers = []
        if parts.contains("cmd") { modifiers.insert(.command) }
        if parts.contains("shift") { modifiers.insert(.shift) }
        if parts.contains("opt") { modifiers.insert(.option) }
        if parts.contains("ctrl") { modifiers.insert(.control) }
        return AnyView(view.keyboardShortcut(key, modifiers: modifiers))
    }

    #if os(iOS)
    private var keyboard: UIKeyboardType {
        switch text {
        case "number": .numberPad
        case "decimal": .decimalPad
        case "email": .emailAddress
        case "url": .URL
        default: .phonePad
        }
    }

    private var capitalization: TextInputAutocapitalization {
        switch text {
        case "never": .never
        case "words": .words
        case "all": .characters
        default: .sentences
        }
    }
    #endif

    private var font: Font {
        switch text {
        case "largeTitle": .largeTitle
        case "title": .title
        case "title2": .title2
        case "headline": .headline
        case "callout": .callout
        case "caption": .caption
        default: .body
        }
    }

    private var weight: Font.Weight {
        switch text {
        case "medium": .medium
        case "semibold": .semibold
        case "bold": .bold
        default: .regular
        }
    }

    private var color: Color {
        switch text {
        case "primary": .primary
        case "secondary": .secondary
        case "accent": .accentColor
        case "red": .red
        case "orange": .orange
        case "green": .green
        case "clear": .clear
        case "surface": .primary.opacity(0.06)
        default: Color(red: args[0] / 255, green: args[1] / 255, blue: args[2] / 255)
        }
    }
}

/// A size in points that grows with the iPhone's text size setting.
private struct Scaled: ViewModifier {
    @ScaledMetric private var size: CGFloat

    init(_ size: CGFloat) { _size = ScaledMetric(wrappedValue: size) }

    func body(content: Content) -> some View { content.font(.system(size: size)) }
}

/// An image file. Equatable, so the file is read again only when the path changes.
struct FileImage: View, Equatable {
    let path: String

    nonisolated static func == (a: Self, b: Self) -> Bool { a.path == b.path }

    var body: some View {
        if let image {
            image.resizable().scaledToFit()
        } else {
            Image(systemName: "photo").foregroundStyle(.secondary)
        }
    }

    private var image: Image? {
        #if os(macOS)
        NSImage(contentsOfFile: path).map(Image.init(nsImage:))
        #else
        UIImage(contentsOfFile: path).map(Image.init(uiImage:))
        #endif
    }
}
