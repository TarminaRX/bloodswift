import Foundation

/// Reads the JSON `diff.blood` writes. Foundation's decoder takes six times as long, which was most of the
/// wait for Blood when a long list opens. A field it doesn't know is an error, so a new one is added here too.
struct Reader {
    struct Bad: Error {}
    private let bytes: UnsafeBufferPointer<UInt8>
    private var i = 0

    static func frame(_ data: Data) -> Frame? {
        // `strtod` reads on until something isn't a number, so the bytes need an end.
        var data = data
        data.append(0)
        return data.withUnsafeBytes {
            var reader = Reader(bytes: $0.bindMemory(to: UInt8.self))
            return try? reader.frame()
        }
    }

    private init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    private mutating func take(_ c: Character) throws(Bad) {
        guard bytes[i] == c.asciiValue else { throw Bad() }
        i += 1
    }

    /// True, and past it, if `c` is next.
    private mutating func skip(_ c: UInt8) -> Bool {
        guard bytes[i] == c else { return false }
        i += 1
        return true
    }

    private mutating func object(_ field: (inout Reader, String) throws(Bad) -> Void) throws(Bad) {
        try take("{")
        if skip(UInt8(ascii: "}")) { return }
        repeat {
            let name = try string()
            try take(":")
            try field(&self, name)
        } while skip(UInt8(ascii: ","))
        try take("}")
    }

    private mutating func list<T>(_ item: (inout Reader) throws(Bad) -> T) throws(Bad) -> [T] {
        try take("[")
        var out: [T] = []
        if skip(UInt8(ascii: "]")) { return out }
        repeat { out.append(try item(&self)) } while skip(UInt8(ascii: ","))
        try take("]")
        return out
    }

    private mutating func string() throws(Bad) -> String {
        try take("\"")
        let start = i
        while bytes[i] != UInt8(ascii: "\""), bytes[i] != UInt8(ascii: "\\") {
            guard bytes[i] != 0 else { throw Bad() }
            i += 1
        }
        if skip(UInt8(ascii: "\"")) { return String(decoding: bytes[start..<i - 1], as: UTF8.self) }
        // An escape: rare enough to leave to Foundation.
        while bytes[i] != UInt8(ascii: "\"") {
            i += bytes[i] == UInt8(ascii: "\\") ? 2 : 1
            guard i < bytes.count, bytes[i] != 0 else { throw Bad() }
        }
        i += 1
        guard let text = try? JSONDecoder().decode(String.self, from: Data(bytes[start - 1..<i])) else { throw Bad() }
        return text
    }

    private mutating func whole() throws(Bad) -> UInt64 {
        let start = i
        var n: UInt64 = 0
        while bytes[i] >= 48, bytes[i] <= 57 {
            let (tens, over) = n.multipliedReportingOverflow(by: 10)
            let (sum, more) = tens.addingReportingOverflow(UInt64(bytes[i] - 48))
            if over || more { throw Bad() }
            n = sum
            i += 1
        }
        if i == start { throw Bad() }
        return n
    }

    private mutating func count() throws(Bad) -> Int {
        guard let n = Int(exactly: try whole()) else { throw Bad() }
        return n
    }

    private mutating func number() throws(Bad) -> Double {
        let start = UnsafeRawPointer(bytes.baseAddress! + i).assumingMemoryBound(to: CChar.self)
        var end: UnsafeMutablePointer<CChar>?
        let n = strtod(start, &end)
        guard let end, end > start else { throw Bad() }
        i += UnsafePointer(end) - start
        return n
    }

    private mutating func flag() throws(Bad) -> Bool {
        let yes = bytes[i] == UInt8(ascii: "t")
        for c in yes ? "true" : "false" { try take(c) }
        return yes
    }

    private mutating func frame() throws(Bad) -> Frame {
        var (rev, count) = (UInt64(0), 0)
        var root: Node?, patch: Patch?
        try object { (r: inout Reader, name: String) throws(Bad) in
            switch name {
            case "rev": rev = try r.whole()
            case "count": count = try r.count()
            case "root": root = try r.node()
            case "patch": patch = try r.patch()
            default: throw Bad()
            }
        }
        return Frame(rev: rev, count: count, root: root, patch: patch)
    }

    private mutating func patch() throws(Bad) -> Patch {
        var i = 0, set: Node?, was: Int?, kids: [Piece]?, sub: [Patch]?, more: [Patch]?
        try object { (r: inout Reader, name: String) throws(Bad) in
            switch name {
            case "i": i = try r.count()
            case "set": set = try r.node()
            case "was": was = try r.count()
            case "kids": kids = try r.list { (r: inout Reader) throws(Bad) in try r.piece() }
            case "sub": sub = try r.list { (r: inout Reader) throws(Bad) in try r.patch() }
            case "more": more = try r.list { (r: inout Reader) throws(Bad) in try r.patch() }
            default: throw Bad()
            }
        }
        return Patch(i: i, set: set, was: was, kids: kids, sub: sub, more: more)
    }

    private mutating func piece() throws(Bad) -> Piece {
        var from: Int?, count: Int?, node: Node?
        try object { (r: inout Reader, name: String) throws(Bad) in
            switch name {
            case "from": from = try r.count()
            case "count": count = try r.count()
            case "node": node = try r.node()
            default: throw Bad()
            }
        }
        return Piece(from: from, count: count, node: node)
    }

    private mutating func node() throws(Bad) -> Node {
        var id: UInt64 = 0, key: UInt64?, on = false, value = -1.0
        var (kind, text, prompt, icon) = ("", "", "", "")
        var (children, args, mods) = ([Node](), [Double](), [Mod]())
        var (options, icons, extras, series) = ([String](), [String](), [Node](), [Series]())
        try object { (r: inout Reader, name: String) throws(Bad) in
            switch name {
            case "id": id = try r.whole()
            case "key": key = try r.whole()
            case "kind": kind = try r.string()
            case "text": text = try r.string()
            case "prompt": prompt = try r.string()
            case "on": on = try r.flag()
            case "value": value = try r.number()
            case "children": children = try r.list { (r: inout Reader) throws(Bad) in try r.node() }
            case "icon": icon = try r.string()
            case "args": args = try r.list { (r: inout Reader) throws(Bad) in try r.number() }
            case "options": options = try r.list { (r: inout Reader) throws(Bad) in try r.string() }
            case "icons": icons = try r.list { (r: inout Reader) throws(Bad) in try r.string() }
            case "series": series = try r.list { (r: inout Reader) throws(Bad) in try r.series() }
            case "mods": mods = try r.list { (r: inout Reader) throws(Bad) in try r.mod() }
            case "extras": extras = try r.list { (r: inout Reader) throws(Bad) in try r.node() }
            default: throw Bad()
            }
        }
        return Node(id: id, key: key ?? id, kind: kind, text: text, prompt: prompt, on: on, value: value,
                    children: children, icon: icon, args: args, options: options, icons: icons, series: series, mods: mods, extras: extras)
    }

    private mutating func series() throws(Bad) -> Series {
        var (name, values) = ("", [Double]())
        try object { (r: inout Reader, field: String) throws(Bad) in
            switch field {
            case "name": name = try r.string()
            case "values": values = try r.list { (r: inout Reader) throws(Bad) in try r.number() }
            default: throw Bad()
            }
        }
        return Series(name: name, values: values)
    }

    private mutating func mod() throws(Bad) -> Mod {
        var (name, text, args) = ("", "", [Double]())
        try object { (r: inout Reader, field: String) throws(Bad) in
            switch field {
            case "name": name = try r.string()
            case "text": text = try r.string()
            case "args": args = try r.list { (r: inout Reader) throws(Bad) in try r.number() }
            default: throw Bad()
            }
        }
        return Mod(name: name, text: text, args: args)
    }
}
