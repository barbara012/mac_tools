import Foundation

// MARK: - Lightweight Indentation-Aware YAML Parser for Rime / Squirrel Configs

public indirect enum YAMLNode: Equatable, Sendable {
    case scalar(String)
    case mapping([(key: String, value: YAMLNode)])
    case sequence([YAMLNode])

    public static func == (lhs: YAMLNode, rhs: YAMLNode) -> Bool {
        switch (lhs, rhs) {
        case (.scalar(let a), .scalar(let b)):
            return a == b
        case (.sequence(let a), .sequence(let b)):
            return a == b
        case (.mapping(let a), .mapping(let b)):
            guard a.count == b.count else { return false }
            return zip(a, b).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        default:
            return false
        }
    }

    public var stringValue: String? {
        if case .scalar(let s) = self { return s }
        return nil
    }

    public var boolValue: Bool? {
        guard let s = stringValue?.lowercased() else { return nil }
        switch s {
        case "true", "yes", "on": return true
        case "false", "no", "off": return false
        default: return nil
        }
    }

    public var doubleValue: Double? {
        guard let s = stringValue else { return nil }
        return Double(s)
    }

    public var intValue: Int? {
        guard let s = stringValue else { return nil }
        if let i = Int(s) { return i }
        if let d = Double(s) { return Int(round(d)) }
        return nil
    }

    public var mappingEntries: [(key: String, value: YAMLNode)]? {
        if case .mapping(let entries) = self { return entries }
        return nil
    }

    public var sequenceItems: [YAMLNode]? {
        if case .sequence(let items) = self { return items }
        return nil
    }

    public subscript(_ key: String) -> YAMLNode? {
        guard case .mapping(let entries) = self else { return nil }
        return entries.last(where: { $0.key == key })?.value
    }

    /// Walks slash-separated paths (e.g. `"style/color_scheme"`) supporting both flat slash keys
    /// and nested mappings transparently.
    public func lookup(path: String) -> YAMLNode? {
        if let direct = self[path] { return direct }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return nil }
        var cur: YAMLNode = self
        for part in parts {
            guard let next = cur[part] else { return nil }
            cur = next
        }
        return cur
    }
}

public enum SimpleYAMLParser {
    private struct RawLine {
        let indent: Int
        let content: String
    }

    public static func parse(_ text: String) -> YAMLNode {
        let lines = preprocessLines(text)
        var idx = 0
        guard !lines.isEmpty else { return .mapping([]) }
        return parseNode(lines: lines, idx: &idx, minIndent: lines[0].indent)
    }

    private static func preprocessLines(_ text: String) -> [RawLine] {
        var result: [RawLine] = []
        let rawLines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var inBlockScalar = false
        var blockIndent = 0
        var blockBuffer: [String] = []
        var blockHeaderIdx: Int?

        func flushBlockScalar() {
            guard let hIdx = blockHeaderIdx else { return }
            let joined = blockBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let escaped = joined.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            let header = result[hIdx].content
            if let range = header.range(of: #"[:]\s*[|>][-+]?\s*$"#, options: .regularExpression) {
                let replaced = header.replacingCharacters(in: range, with: ": \"\(escaped)\"")
                result[hIdx] = RawLine(indent: result[hIdx].indent, content: replaced)
            }
            inBlockScalar = false
            blockBuffer = []
            blockHeaderIdx = nil
        }

        for raw in rawLines {
            let expanded = raw.replacingOccurrences(of: "\t", with: "  ")
            let trimmedLeft = expanded.drop(while: { $0 == " " })
            let indent = expanded.count - trimmedLeft.count
            let trimmed = String(trimmedLeft).trimmingCharacters(in: .whitespaces)

            if inBlockScalar {
                if trimmed.isEmpty {
                    blockBuffer.append("")
                    continue
                }
                if indent > blockIndent {
                    blockBuffer.append(trimmed)
                    continue
                } else {
                    flushBlockScalar()
                }
            }

            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed == "---" || trimmed == "..." {
                continue
            }

            let cleaned = stripInlineComment(trimmed)
            if cleaned.isEmpty { continue }

            result.append(RawLine(indent: indent, content: cleaned))

            // Detect block scalar header (`key: |`, `key: >`, `key: |-`, `key: >+`)
            if cleaned.range(of: #"[:]\s*[|>][-+]?\s*$"#, options: .regularExpression) != nil {
                inBlockScalar = true
                blockIndent = indent
                blockBuffer = []
                blockHeaderIdx = result.count - 1
            }
        }
        flushBlockScalar()
        return result
    }

    private static func stripInlineComment(_ line: String) -> String {
        var inSingle = false
        var inDouble = false
        var escaped = false
        var out = ""
        let chars = Array(line)
        for i in 0..<chars.count {
            let ch = chars[i]
            if escaped {
                out.append(ch)
                escaped = false
                continue
            }
            if inDouble && ch == "\\" {
                out.append(ch)
                escaped = true
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                out.append(ch)
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                out.append(ch)
                continue
            }
            if ch == "#" && !inSingle && !inDouble {
                if i == 0 || chars[i - 1] == " " || chars[i - 1] == "\t" {
                    break
                }
            }
            out.append(ch)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static func parseNode(lines: [RawLine], idx: inout Int, minIndent: Int) -> YAMLNode {
        guard idx < lines.count else { return .scalar("") }
        let cur = lines[idx]
        if cur.content == "-" || cur.content.hasPrefix("- ") {
            return parseSequence(lines: lines, idx: &idx, seqIndent: cur.indent)
        }
        return parseMapping(lines: lines, idx: &idx, mapIndent: cur.indent)
    }

    private static func parseSequence(lines: [RawLine], idx: inout Int, seqIndent: Int) -> YAMLNode {
        var items: [YAMLNode] = []
        while idx < lines.count {
            let line = lines[idx]
            if line.indent < seqIndent { break }
            if line.indent > seqIndent { break }
            guard line.content == "-" || line.content.hasPrefix("- ") else { break }

            let afterDash = line.content.count > 2
                ? String(line.content.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                : ""
            idx += 1

            if afterDash.isEmpty {
                if idx < lines.count && lines[idx].indent > seqIndent {
                    items.append(parseNode(lines: lines, idx: &idx, minIndent: lines[idx].indent))
                } else {
                    items.append(.scalar(""))
                }
            } else if let (k, v) = splitKeyValue(afterDash) {
                var mapEntries: [(String, YAMLNode)] = []
                if let val = v {
                    mapEntries.append((k, parseScalarOrFlow(val)))
                } else if idx < lines.count && lines[idx].indent > seqIndent + 2 {
                    mapEntries.append((k, parseNode(lines: lines, idx: &idx, minIndent: lines[idx].indent)))
                } else {
                    mapEntries.append((k, .scalar("")))
                }
                while idx < lines.count && lines[idx].indent > seqIndent {
                    let subLine = lines[idx]
                    if subLine.content.hasPrefix("- ") && subLine.indent == seqIndent { break }
                    if let (sk, sv) = splitKeyValue(subLine.content) {
                        let keyIndent = subLine.indent
                        idx += 1
                        if let sv {
                            mapEntries.append((sk, parseScalarOrFlow(sv)))
                        } else if idx < lines.count && lines[idx].indent > keyIndent {
                            mapEntries.append((sk, parseNode(lines: lines, idx: &idx, minIndent: lines[idx].indent)))
                        } else {
                            mapEntries.append((sk, .scalar("")))
                        }
                    } else {
                        idx += 1
                    }
                }
                items.append(.mapping(mapEntries))
            } else {
                items.append(parseScalarOrFlow(afterDash))
            }
        }
        return .sequence(items)
    }

    private static func parseMapping(lines: [RawLine], idx: inout Int, mapIndent: Int) -> YAMLNode {
        var entries: [(key: String, value: YAMLNode)] = []
        while idx < lines.count {
            let line = lines[idx]
            if line.indent < mapIndent { break }
            if line.indent > mapIndent {
                // Unexpected extra indent: skip safely
                idx += 1
                continue
            }
            if line.content == "-" || line.content.hasPrefix("- ") { break }
            guard let (key, rawVal) = splitKeyValue(line.content) else {
                idx += 1
                continue
            }
            idx += 1
            if let rawVal {
                entries.append((key, parseScalarOrFlow(rawVal)))
            } else if idx < lines.count && lines[idx].indent > mapIndent {
                let child = parseNode(lines: lines, idx: &idx, minIndent: lines[idx].indent)
                entries.append((key, child))
            } else if idx < lines.count && lines[idx].indent == mapIndent && (lines[idx].content == "-" || lines[idx].content.hasPrefix("- ")) {
                // YAML allows sequences indented at the same column as their parent mapping key!
                let child = parseSequence(lines: lines, idx: &idx, seqIndent: mapIndent)
                entries.append((key, child))
            } else {
                entries.append((key, .mapping([])))
            }
        }
        return .mapping(entries)
    }

    private static func splitKeyValue(_ line: String) -> (String, String?)? {
        var inSingle = false
        var inDouble = false
        var escaped = false
        let chars = Array(line)
        for i in 0..<chars.count {
            let ch = chars[i]
            if escaped { escaped = false; continue }
            if inDouble && ch == "\\" { escaped = true; continue }
            if ch == "'" && !inDouble { inSingle.toggle(); continue }
            if ch == "\"" && !inSingle { inDouble.toggle(); continue }
            if ch == ":" && !inSingle && !inDouble {
                let isEnd = (i == chars.count - 1)
                let nextIsSpace = !isEnd && (chars[i + 1] == " " || chars[i + 1] == "\t")
                if isEnd || nextIsSpace {
                    let rawKey = String(chars[0..<i]).trimmingCharacters(in: .whitespaces)
                    let key = unquote(rawKey)
                    let rawVal = isEnd ? "" : String(chars[(i + 1)...]).trimmingCharacters(in: .whitespaces)
                    return (key, rawVal.isEmpty ? nil : rawVal)
                }
            }
        }
        return nil
    }

    private static func parseScalarOrFlow(_ raw: String) -> YAMLNode {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            if inner.isEmpty { return .sequence([]) }
            let parts = splitFlowItems(inner)
            return .sequence(parts.map { .scalar(unquote($0)) })
        }
        if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") {
            let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            if inner.isEmpty { return .mapping([]) }
            var entries: [(String, YAMLNode)] = []
            for part in splitFlowItems(inner) {
                if let (k, v) = splitKeyValue(part) {
                    entries.append((k, .scalar(unquote(v ?? ""))))
                }
            }
            return .mapping(entries)
        }
        return .scalar(unquote(trimmed))
    }

    private static func splitFlowItems(_ inner: String) -> [String] {
        var items: [String] = []
        var cur = ""
        var inSingle = false
        var inDouble = false
        var escaped = false
        for ch in inner {
            if escaped { cur.append(ch); escaped = false; continue }
            if inDouble && ch == "\\" { cur.append(ch); escaped = true; continue }
            if ch == "'" && !inDouble { inSingle.toggle(); cur.append(ch); continue }
            if ch == "\"" && !inSingle { inDouble.toggle(); cur.append(ch); continue }
            if ch == "," && !inSingle && !inDouble {
                items.append(cur.trimmingCharacters(in: .whitespaces))
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        let last = cur.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { items.append(last) }
        return items
    }

    public static func unquote(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 2 && t.hasPrefix("'") && t.hasSuffix("'") {
            return String(t.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if t.count >= 2 && t.hasPrefix("\"") && t.hasSuffix("\"") {
            let inner = String(t.dropFirst().dropLast())
            return unescapeDoubleQuoted(inner)
        }
        return t
    }

    private static func unescapeDoubleQuoted(_ s: String) -> String {
        var out = ""
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\" && i + 1 < chars.count {
                let next = chars[i + 1]
                switch next {
                case "n": out.append("\n"); i += 2
                case "t": out.append("\t"); i += 2
                case "r": out.append("\r"); i += 2
                case "\"": out.append("\""); i += 2
                case "\\": out.append("\\"); i += 2
                case "u" where i + 5 < chars.count:
                    let hex = String(chars[(i + 2)...(i + 5)])
                    if let cp = UInt32(hex, radix: 16), let scalar = UnicodeScalar(cp) {
                        out.append(Character(scalar))
                        i += 6
                    } else {
                        out.append(ch); i += 1
                    }
                default:
                    out.append(next); i += 2
                }
            } else {
                out.append(ch)
                i += 1
            }
        }
        return out
    }

    public static func quoteYAMLString(_ s: String) -> String {
        var escaped = ""
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x5C: escaped += "\\\\"
            case 0x22: escaped += "\\\""
            case 0x0A: escaped += "\\n"
            case 0x09: escaped += "\\t"
            case 0x2000...0x200F:
                escaped += String(format: "\\u%04x", scalar.value)
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        return "\"\(escaped)\""
    }

    /// Re-serializes an arbitrary `YAMLNode` cleanly for preserving unmanaged user patch entries.
    public static func serializeNode(_ node: YAMLNode, indent: Int = 0) -> String {
        let pad = String(repeating: " ", count: indent)
        switch node {
        case .scalar(let s):
            if s == "true" || s == "false" || Double(s) != nil || s.hasPrefix("0x") {
                return s
            }
            return quoteYAMLString(s)
        case .sequence(let items):
            if items.isEmpty { return "[]" }
            return items.map { item in
                switch item {
                case .scalar:
                    return "\(pad)- \(serializeNode(item, indent: indent + 2))"
                case .mapping(let entries):
                    guard let first = entries.first else { return "\(pad)- {}" }
                    var lines: [String] = []
                    lines.append("\(pad)- \(formatKey(first.key)): \(serializeInlineOrBlock(first.value, indent: indent + 4))")
                    for entry in entries.dropFirst() {
                        lines.append("\(pad)  \(formatKey(entry.key)): \(serializeInlineOrBlock(entry.value, indent: indent + 4))")
                    }
                    return lines.joined(separator: "\n")
                case .sequence:
                    return "\(pad)-\n\(serializeNode(item, indent: indent + 2))"
                }
            }.joined(separator: "\n")
        case .mapping(let entries):
            if entries.isEmpty { return "{}" }
            return entries.map { entry in
                let k = formatKey(entry.key)
                switch entry.value {
                case .scalar:
                    return "\(pad)\(k): \(serializeNode(entry.value, indent: indent + 2))"
                case .sequence(let items) where items.isEmpty:
                    return "\(pad)\(k): []"
                case .mapping(let sub) where sub.isEmpty:
                    return "\(pad)\(k): {}"
                default:
                    return "\(pad)\(k):\n\(serializeNode(entry.value, indent: indent + 2))"
                }
            }.joined(separator: "\n")
        }
    }

    private static func serializeInlineOrBlock(_ node: YAMLNode, indent: Int) -> String {
        switch node {
        case .scalar:
            return serializeNode(node, indent: indent)
        default:
            return "\n" + serializeNode(node, indent: indent)
        }
    }

    public static func formatKey(_ key: String) -> String {
        if key.isEmpty || key.contains(":") || key.contains(" ") || key.contains("#") {
            return quoteYAMLString(key)
        }
        return key
    }
}

// MARK: - Domain Codec for Squirrel & Rime Config Files

public enum RimeYAMLCodec {
    /// Parses system `SharedSupport/squirrel.yaml` into preset color schemes & system default app options.
    public static func parseSystemSquirrelYAML(_ text: String) -> (
        schemes: [SquirrelColorScheme],
        appOptions: [SquirrelAppOption],
        baseStyle: SquirrelStyleConfig
    ) {
        let root = SimpleYAMLParser.parse(text)

        var style = SquirrelStyleConfig()
        style.colorScheme = "native"
        style.useSeparateDarkScheme = false
        if let styleNode = root["style"] {
            applyStyleNode(styleNode, into: &style)
        }

        var schemes: [SquirrelColorScheme] = []
        if let presets = root["preset_color_schemes"]?.mappingEntries {
            for (schemeID, node) in presets {
                let scheme = parseColorScheme(id: schemeID, node: node, isSystemPreset: true, isStudioCurated: false)
                schemes.append(scheme)
            }
        }

        var appOptions: [SquirrelAppOption] = []
        if let apps = root["app_options"]?.mappingEntries {
            for (bundleID, node) in apps {
                appOptions.append(parseAppOption(bundleID: bundleID, node: node, isSystemDefault: true))
            }
        }

        return (schemes, appOptions, style)
    }

    /// Parses user `squirrel.custom.yaml` (preserving unmanaged `patch:` entries verbatim).
    public static func parseSquirrelCustomYAML(
        _ text: String,
        fallbackStyle: SquirrelStyleConfig = SquirrelStyleConfig()
    ) -> SquirrelCustomConfig {
        var config = SquirrelCustomConfig()
        config.style = fallbackStyle

        let root = SimpleYAMLParser.parse(text)
        let patchNode = root["patch"] ?? root
        guard let entries = patchNode.mappingEntries else { return config }

        let managedRoots: Set<String> = [
            "keyboard_layout", "show_notifications_when", "chord_duration",
            "status_icon", "style", "preset_color_schemes", "app_options"
        ]

        var customSchemesByID: [String: SquirrelColorScheme] = [:]
        var customSchemeOrder: [String] = []
        var appOptionsByID: [String: SquirrelAppOption] = [:]
        var appOptionOrder: [String] = []

        func recordAppOption(_ opt: SquirrelAppOption) {
            if appOptionsByID[opt.bundleID] == nil {
                appOptionOrder.append(opt.bundleID)
            }
            appOptionsByID[opt.bundleID] = opt
        }

        for (rawKey, value) in entries {
            let parts = rawKey.split(separator: "/").map(String.init)
            guard let top = parts.first else { continue }

            if !managedRoots.contains(top) {
                config.preservedPatchEntries[rawKey] = SimpleYAMLParser.serializeNode(value, indent: 4)
                continue
            }

            switch top {
            case "keyboard_layout":
                if let s = value.stringValue, !s.isEmpty { config.keyboardLayout = s }
            case "show_notifications_when":
                if let s = value.stringValue, let m = SquirrelNotificationMode(rawValue: s) {
                    config.showNotificationsWhen = m
                }
            case "chord_duration":
                if let d = value.doubleValue { config.chordDuration = d }
            case "status_icon":
                if parts.count == 2 && parts[1] == "show", let b = value.boolValue {
                    config.showStatusIcon = b
                } else if let b = value["show"]?.boolValue {
                    config.showStatusIcon = b
                }
            case "style":
                if parts.count == 1 {
                    applyStyleNode(value, into: &config.style)
                } else if parts.count == 2 {
                    applyStyleKey(parts[1], value: value, into: &config.style)
                }
            case "preset_color_schemes":
                if parts.count == 1, let map = value.mappingEntries {
                    for (sid, snode) in map {
                        let parsed = parseColorScheme(id: sid, node: snode, isSystemPreset: false, isStudioCurated: false)
                        if customSchemesByID[sid] == nil { customSchemeOrder.append(sid) }
                        customSchemesByID[sid] = parsed
                    }
                } else if parts.count == 2 {
                    let sid = parts[1]
                    let parsed = parseColorScheme(id: sid, node: value, isSystemPreset: false, isStudioCurated: false)
                    if customSchemesByID[sid] == nil { customSchemeOrder.append(sid) }
                    customSchemesByID[sid] = parsed
                }
            case "app_options":
                if parts.count == 1, let map = value.mappingEntries {
                    for (bid, anode) in map {
                        recordAppOption(parseAppOption(bundleID: bid, node: anode, isSystemDefault: false))
                    }
                } else if parts.count == 2 {
                    recordAppOption(parseAppOption(bundleID: parts[1], node: value, isSystemDefault: false))
                } else if parts.count == 3 {
                    let bid = parts[1]
                    var opt = appOptionsByID[bid] ?? SquirrelAppOption(bundleID: bid, asciiMode: false)
                    applyAppOptionField(parts[2], value: value, into: &opt)
                    recordAppOption(opt)
                }
            default:
                break
            }
        }

        config.customColorSchemes = customSchemeOrder.compactMap { customSchemesByID[$0] }
        config.appOptions = appOptionOrder.compactMap { appOptionsByID[$0] }
        if !config.style.colorSchemeDark.isEmpty && config.style.colorSchemeDark == config.style.colorScheme {
            config.style.useSeparateDarkScheme = false
        }
        return config
    }

    /// Parses user `default.custom.yaml` (preserving unmanaged `patch:` entries verbatim).
    public static func parseDefaultCustomYAML(_ text: String) -> RimeDefaultConfig {
        var config = RimeDefaultConfig()
        let root = SimpleYAMLParser.parse(text)
        let patchNode = root["patch"] ?? root
        guard let entries = patchNode.mappingEntries else { return config }

        let managedRoots: Set<String> = [
            "schema_list", "menu", "switcher", "ascii_composer", "key_binder"
        ]

        for (rawKey, value) in entries {
            let parts = rawKey.split(separator: "/").map(String.init)
            guard let top = parts.first else { continue }

            if !managedRoots.contains(top) {
                config.preservedPatchEntries[rawKey] = SimpleYAMLParser.serializeNode(value, indent: 4)
                continue
            }

            switch top {
            case "schema_list":
                if let items = value.sequenceItems {
                    config.enabledSchemas = items.compactMap { item in
                        item["schema"]?.stringValue ?? item.stringValue
                    }.filter { !$0.isEmpty }
                }
            case "menu":
                if parts.count == 2 && parts[1] == "page_size", let ps = value.intValue {
                    config.pageSize = min(max(ps, 3), 10)
                } else if let ps = value["page_size"]?.intValue {
                    config.pageSize = min(max(ps, 3), 10)
                }
            case "switcher":
                if parts.count == 2 {
                    if parts[1] == "hotkeys", let seq = value.sequenceItems {
                        config.switcherHotkeys = seq.compactMap(\.stringValue).filter { !$0.isEmpty }
                    } else if parts[1] == "caption", let s = value.stringValue {
                        config.switcherCaption = s
                    }
                } else {
                    if let seq = value["hotkeys"]?.sequenceItems {
                        config.switcherHotkeys = seq.compactMap(\.stringValue).filter { !$0.isEmpty }
                    }
                    if let s = value["caption"]?.stringValue {
                        config.switcherCaption = s
                    }
                }
            case "ascii_composer":
                applyAsciiComposer(parts: parts, value: value, into: &config.asciiComposer)
            case "key_binder":
                // Detect managed key_bindings patch entries if written by RimeStudio
                if let bindings = value["bindings"] ?? (parts.count >= 2 && parts[1] == "bindings" ? value : nil) {
                    let patchItems = bindings["__patch"]?.sequenceItems ?? bindings.sequenceItems ?? []
                    let strSet = Set(patchItems.compactMap(\.stringValue))
                    if !strSet.isEmpty {
                        config.keyBinder.emacsEditing = strSet.contains("key_bindings:/emacs_editing")
                        config.keyBinder.pagingWithMinusEqual = strSet.contains("key_bindings:/paging_with_minus_equal")
                        config.keyBinder.pagingWithCommaPeriod = strSet.contains("key_bindings:/paging_with_comma_period")
                        config.keyBinder.pagingWithBrackets = strSet.contains("key_bindings:/paging_with_brackets")
                        config.keyBinder.numberedModeSwitch = strSet.contains("key_bindings:/numbered_mode_switch")
                    } else {
                        // Preserve custom manual key_binder bindings if non-standard
                        config.preservedPatchEntries[rawKey] = SimpleYAMLParser.serializeNode(value, indent: 4)
                    }
                } else {
                    config.preservedPatchEntries[rawKey] = SimpleYAMLParser.serializeNode(value, indent: 4)
                }
            default:
                break
            }
        }
        return config
    }

    /// Parses `*.schema.yaml` metadata (`schema_id`, `name`, `version`, `description`).
    public static func parseSchemaMetadata(
        _ text: String,
        source: RimeSchemaInfo.SchemaSource,
        filePath: String
    ) -> RimeSchemaInfo? {
        let root = SimpleYAMLParser.parse(text)
        guard let schemaNode = root["schema"],
              let sid = schemaNode["schema_id"]?.stringValue, !sid.isEmpty else {
            return nil
        }
        let name = schemaNode["name"]?.stringValue ?? sid
        let version = schemaNode["version"]?.stringValue ?? ""
        let desc = (schemaNode["description"]?.stringValue ?? "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(2)
            .joined(separator: " ")

        return RimeSchemaInfo(
            schemaID: sid,
            name: name,
            version: version,
            description: desc,
            source: source,
            filePath: filePath
        )
    }

    /// Parses `~/Library/Rime/installation.yaml`.
    public static func parseInstallationYAML(_ text: String, base: RimeInstallationInfo = RimeInstallationInfo()) -> RimeInstallationInfo {
        var info = base
        let root = SimpleYAMLParser.parse(text)
        if let v = root["distribution_name"]?.stringValue { info.distributionName = v }
        if let v = root["distribution_version"]?.stringValue { info.distributionVersion = v }
        if let v = root["rime_version"]?.stringValue { info.rimeVersion = v }
        if let v = root["installation_id"]?.stringValue { info.installationID = v }
        if let v = root["sync_dir"]?.stringValue { info.syncDir = v }
        return info
    }

    /// Surgically updates ONLY `sync_dir:` inside `installation.yaml` while preserving all other fields.
    public static func updateSyncDir(in text: String, newSyncDir: String) -> String {
        let quoted = SimpleYAMLParser.quoteYAMLString(newSyncDir)
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var updated = false
        var out: [String] = []
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("sync_dir:") {
                out.append("sync_dir: \(quoted)")
                updated = true
            } else {
                out.append(line)
            }
        }
        if !updated {
            if out.last?.isEmpty == false {
                // Keep tidy formatting
            }
            out.append("sync_dir: \(quoted)")
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    // MARK: - Serialization

    /// Generates clean, well-commented `squirrel.custom.yaml` from `SquirrelCustomConfig`.
    public static func serializeSquirrelCustom(
        _ config: SquirrelCustomConfig,
        allAvailableSchemes: [SquirrelColorScheme]
    ) -> String {
        var lines: [String] = [
            "# encoding: utf-8",
            "# Generated by RimeStudio — safe to edit; unmanaged custom keys are preserved automatically.",
            "patch:",
            "  keyboard_layout: \(SimpleYAMLParser.quoteYAMLString(config.keyboardLayout))",
            "  show_notifications_when: \(config.showNotificationsWhen.rawValue)",
            "  chord_duration: \(formatNumber(config.chordDuration))",
            "  status_icon/show: \(config.showStatusIcon ? "true" : "false")",
            "",
            "  # 外观与排版",
            "  style/color_scheme: \(config.style.colorScheme)"
        ]

        let darkSchemeID = (config.style.useSeparateDarkScheme && !config.style.colorSchemeDark.isEmpty)
            ? config.style.colorSchemeDark
            : config.style.colorScheme
        lines.append("  style/color_scheme_dark: \(darkSchemeID)")

        lines.append(contentsOf: [
            "  style/candidate_list_layout: \(config.style.candidateListLayout.rawValue)",
            "  style/text_orientation: \(config.style.textOrientation.rawValue)",
            "  style/inline_preedit: \(config.style.inlinePreedit ? "true" : "false")",
            "  style/inline_candidate: \(config.style.inlineCandidate ? "true" : "false")",
            "  style/memorize_size: \(config.style.memorizeSize ? "true" : "false")",
            "  style/translucency: \(config.style.translucency ? "true" : "false")",
            "  style/mutual_exclusive: \(config.style.mutualExclusive ? "true" : "false")",
            "  style/show_paging: \(config.style.showPaging ? "true" : "false")",
            "  style/corner_radius: \(formatNumber(config.style.cornerRadius))",
            "  style/hilited_corner_radius: \(formatNumber(config.style.hilitedCornerRadius))",
            "  style/border_height: \(formatNumber(config.style.borderHeight))",
            "  style/border_width: \(formatNumber(config.style.borderWidth))",
            "  style/line_spacing: \(formatNumber(config.style.lineSpacing))",
            "  style/spacing: \(formatNumber(config.style.spacing))",
            "  style/shadow_size: \(formatNumber(config.style.shadowSize))",
            "  style/base_offset: \(formatNumber(config.style.baseOffset))",
            "  style/candidate_format: \(SimpleYAMLParser.quoteYAMLString(config.style.candidateFormat))",
            "  style/font_face: \(SimpleYAMLParser.quoteYAMLString(config.style.fontFace))",
            "  style/font_point: \(formatNumber(config.style.fontPoint))"
        ])

        if !config.style.labelFontFace.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("  style/label_font_face: \(SimpleYAMLParser.quoteYAMLString(config.style.labelFontFace))")
        }
        lines.append("  style/label_font_point: \(formatNumber(config.style.labelFontPoint))")
        if !config.style.commentFontFace.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("  style/comment_font_face: \(SimpleYAMLParser.quoteYAMLString(config.style.commentFontFace))")
        }
        lines.append("  style/comment_font_point: \(formatNumber(config.style.commentFontPoint))")

        // Collect all non-system schemes that need to be defined in `preset_color_schemes`
        // (all user custom schemes + any Studio-curated scheme referenced by light/dark selection).
        var schemesToWrite: [SquirrelColorScheme] = []
        var seenIDs: Set<String> = []
        for s in config.customColorSchemes where !s.isSystemPreset {
            if seenIDs.insert(s.id).inserted {
                schemesToWrite.append(s)
            }
        }
        let activeIDs: Set<String> = [
            config.style.colorScheme,
            config.style.useSeparateDarkScheme ? config.style.colorSchemeDark : ""
        ]
        for s in allAvailableSchemes where activeIDs.contains(s.id) && !s.isSystemPreset {
            if seenIDs.insert(s.id).inserted {
                schemesToWrite.append(s)
            }
        }

        if !schemesToWrite.isEmpty {
            lines.append("")
            lines.append("  # 自定义与精选配色方案")
            for scheme in schemesToWrite {
                lines.append("  preset_color_schemes/\(scheme.id):")
                lines.append("    name: \(SimpleYAMLParser.quoteYAMLString(scheme.name))")
                if !scheme.author.isEmpty {
                    lines.append("    author: \(SimpleYAMLParser.quoteYAMLString(scheme.author))")
                }
                if let cs = scheme.colorSpace, !cs.isEmpty {
                    lines.append("    color_space: \(cs)")
                }
                lines.append("    back_color: \(RimeColorCodec.toRimeHex(scheme.backColor))")
                if let border = scheme.borderColor {
                    lines.append("    border_color: \(RimeColorCodec.toRimeHex(border))")
                }
                lines.append("    text_color: \(RimeColorCodec.toRimeHex(scheme.textColor))")
                lines.append("    hilited_text_color: \(RimeColorCodec.toRimeHex(scheme.hilitedTextColor))")
                if let hb = scheme.hilitedBackColor {
                    lines.append("    hilited_back_color: \(RimeColorCodec.toRimeHex(hb))")
                }
                lines.append("    candidate_text_color: \(RimeColorCodec.toRimeHex(scheme.candidateTextColor))")
                lines.append("    hilited_candidate_text_color: \(RimeColorCodec.toRimeHex(scheme.hilitedCandidateTextColor))")
                lines.append("    hilited_candidate_back_color: \(RimeColorCodec.toRimeHex(scheme.hilitedCandidateBackColor))")
                if let hcl = scheme.hilitedCandidateLabelColor {
                    lines.append("    hilited_candidate_label_color: \(RimeColorCodec.toRimeHex(hcl))")
                }
                if let lc = scheme.labelColor {
                    lines.append("    label_color: \(RimeColorCodec.toRimeHex(lc))")
                }
                if let ct = scheme.commentTextColor {
                    lines.append("    comment_text_color: \(RimeColorCodec.toRimeHex(ct))")
                }
                if let hct = scheme.hilitedCommentTextColor {
                    lines.append("    hilited_comment_text_color: \(RimeColorCodec.toRimeHex(hct))")
                }
            }
        }

        if !config.appOptions.isEmpty {
            lines.append("")
            lines.append("  # 应用专属规则")
            for opt in config.appOptions.sorted(by: { $0.bundleID < $1.bundleID }) {
                lines.append("  app_options/\(SimpleYAMLParser.formatKey(opt.bundleID)):")
                lines.append("    ascii_mode: \(opt.asciiMode ? "true" : "false")")
                switch opt.inlineMode {
                case .inheritGlobal:
                    break
                case .forceInline:
                    lines.append("    inline: true")
                case .forceNoInline:
                    lines.append("    no_inline: true")
                }
                if opt.vimMode {
                    lines.append("    vim_mode: true")
                }
            }
        }

        appendPreservedEntries(config.preservedPatchEntries, to: &lines)
        return lines.joined(separator: "\n") + "\n"
    }

    /// Generates clean, well-commented `default.custom.yaml` from `RimeDefaultConfig`.
    public static func serializeDefaultCustom(_ config: RimeDefaultConfig) -> String {
        var lines: [String] = [
            "# encoding: utf-8",
            "# Generated by RimeStudio — safe to edit; unmanaged custom keys are preserved automatically.",
            "patch:"
        ]

        if !config.enabledSchemas.isEmpty {
            lines.append("  schema_list:")
            for sid in config.enabledSchemas {
                lines.append("    - schema: \(sid)")
            }
        }

        lines.append("")
        lines.append("  # 候选栏与方案选单")
        lines.append("  menu/page_size: \(min(max(config.pageSize, 3), 10))")
        if !config.switcherCaption.isEmpty {
            lines.append("  switcher/caption: \(SimpleYAMLParser.quoteYAMLString(config.switcherCaption))")
        }
        if !config.switcherHotkeys.isEmpty {
            lines.append("  switcher/hotkeys:")
            for hk in config.switcherHotkeys {
                lines.append("    - \(SimpleYAMLParser.quoteYAMLString(hk))")
            }
        }

        lines.append("")
        lines.append("  # 中英文切换与按键行为")
        lines.append("  ascii_composer/good_old_caps_lock: \(config.asciiComposer.goodOldCapsLock ? "true" : "false")")
        lines.append("  ascii_composer/inline_uppercase: \(config.asciiComposer.inlineUppercase ? "true" : "false")")
        lines.append("  ascii_composer/inline_keypad: \(config.asciiComposer.inlineKeypad ? "true" : "false")")
        lines.append("  ascii_composer/switch_key:")
        lines.append("    Shift_L: \(config.asciiComposer.shiftL.rawValue)")
        lines.append("    Shift_R: \(config.asciiComposer.shiftR.rawValue)")
        lines.append("    Control_L: \(config.asciiComposer.controlL.rawValue)")
        lines.append("    Control_R: \(config.asciiComposer.controlR.rawValue)")
        lines.append("    Caps_Lock: \(config.asciiComposer.capsLock.rawValue)")
        lines.append("    Eisu_toggle: clear")

        var keyPatches: [String] = []
        if config.keyBinder.emacsEditing { keyPatches.append("key_bindings:/emacs_editing") }
        if config.keyBinder.pagingWithMinusEqual { keyPatches.append("key_bindings:/paging_with_minus_equal") }
        if config.keyBinder.pagingWithCommaPeriod { keyPatches.append("key_bindings:/paging_with_comma_period") }
        if config.keyBinder.pagingWithBrackets { keyPatches.append("key_bindings:/paging_with_brackets") }
        if config.keyBinder.numberedModeSwitch { keyPatches.append("key_bindings:/numbered_mode_switch") }

        lines.append("")
        lines.append("  # 翻页与编辑按键")
        lines.append("  key_binder/bindings:")
        if keyPatches.isEmpty {
            lines.append("    __patch: []")
        } else {
            lines.append("    __patch:")
            for kp in keyPatches {
                lines.append("      - \(kp)")
            }
        }

        appendPreservedEntries(config.preservedPatchEntries, to: &lines)
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Private Parsing Helpers

    private static func appendPreservedEntries(_ preserved: [String: String], to lines: inout [String]) {
        guard !preserved.isEmpty else { return }
        lines.append("")
        lines.append("  # 保留的用户手动配置")
        for key in preserved.keys.sorted() {
            guard let raw = preserved[key] else { continue }
            if raw.contains("\n") {
                lines.append("  \(SimpleYAMLParser.formatKey(key)):")
                lines.append(raw)
            } else {
                lines.append("  \(SimpleYAMLParser.formatKey(key)): \(raw)")
            }
        }
    }

    private static func formatNumber(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.001 {
            return String(Int(value.rounded()))
        }
        return String(format: "%.2f", value)
    }

    private static func applyStyleNode(_ node: YAMLNode, into style: inout SquirrelStyleConfig) {
        guard let entries = node.mappingEntries else { return }
        for (k, v) in entries {
            applyStyleKey(k, value: v, into: &style)
        }
    }

    private static func applyStyleKey(_ key: String, value: YAMLNode, into style: inout SquirrelStyleConfig) {
        switch key {
        case "color_scheme":
            if let s = value.stringValue, !s.isEmpty { style.colorScheme = s }
        case "color_scheme_dark":
            if let s = value.stringValue, !s.isEmpty {
                style.colorSchemeDark = s
                style.useSeparateDarkScheme = true
            }
        case "candidate_list_layout":
            if let s = value.stringValue, let l = CandidateListLayout(rawValue: s) { style.candidateListLayout = l }
        case "text_orientation":
            if let s = value.stringValue, let o = TextOrientation(rawValue: s) { style.textOrientation = o }
        case "inline_preedit":
            if let b = value.boolValue { style.inlinePreedit = b }
        case "inline_candidate":
            if let b = value.boolValue { style.inlineCandidate = b }
        case "memorize_size":
            if let b = value.boolValue { style.memorizeSize = b }
        case "translucency":
            if let b = value.boolValue { style.translucency = b }
        case "mutual_exclusive":
            if let b = value.boolValue { style.mutualExclusive = b }
        case "show_paging":
            if let b = value.boolValue { style.showPaging = b }
        case "corner_radius":
            if let d = value.doubleValue { style.cornerRadius = d }
        case "hilited_corner_radius":
            if let d = value.doubleValue { style.hilitedCornerRadius = d }
        case "border_height":
            if let d = value.doubleValue { style.borderHeight = d }
        case "border_width":
            if let d = value.doubleValue { style.borderWidth = d }
        case "line_spacing":
            if let d = value.doubleValue { style.lineSpacing = d }
        case "spacing":
            if let d = value.doubleValue { style.spacing = d }
        case "shadow_size":
            if let d = value.doubleValue { style.shadowSize = d }
        case "base_offset":
            if let d = value.doubleValue { style.baseOffset = d }
        case "candidate_format":
            if let s = value.stringValue { style.candidateFormat = s }
        case "font_face":
            if let s = value.stringValue { style.fontFace = s }
        case "font_point":
            if let d = value.doubleValue { style.fontPoint = d }
        case "label_font_face":
            if let s = value.stringValue { style.labelFontFace = s }
        case "label_font_point":
            if let d = value.doubleValue { style.labelFontPoint = d }
        case "comment_font_face":
            if let s = value.stringValue { style.commentFontFace = s }
        case "comment_font_point":
            if let d = value.doubleValue { style.commentFontPoint = d }
        default:
            break
        }
    }

    private static func parseColorScheme(
        id: String,
        node: YAMLNode,
        isSystemPreset: Bool,
        isStudioCurated: Bool
    ) -> SquirrelColorScheme {
        let name = node["name"]?.stringValue ?? id
        let author = node["author"]?.stringValue ?? ""
        let colorSpace = node["color_space"]?.stringValue

        let back = node["back_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
            ?? (id == "native" ? RimeRGBA(hexRGB: 0xF5F5F7) : RimeRGBA(hexRGB: 0xFFFFFF))
        let border = node["border_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
        let text = node["text_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
            ?? RimeRGBA(hexRGB: 0x606060)
        let hilitedText = node["hilited_text_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
            ?? text
        let hilitedBack = node["hilited_back_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
        let candidateText = node["candidate_text_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
            ?? (isDarkColor(back) ? RimeRGBA(hexRGB: 0xEEEEEE) : RimeRGBA(hexRGB: 0x111111))
        let hilitedCandText = node["hilited_candidate_text_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
            ?? RimeRGBA(hexRGB: 0xFFFFFF)
        let hilitedCandBack = node["hilited_candidate_back_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
            ?? RimeRGBA(hexRGB: 0x007AFF)
        let hilitedCandLabel = node["hilited_candidate_label_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
        let label = node["label_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
        let comment = node["comment_text_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)
        let hilitedComment = node["hilited_comment_text_color"]?.stringValue.flatMap(RimeColorCodec.parseRimeHex)

        let preferredLayout = node["candidate_list_layout"]?.stringValue.flatMap(CandidateListLayout.init(rawValue:))

        return SquirrelColorScheme(
            id: id,
            name: name,
            author: author,
            isSystemPreset: isSystemPreset,
            isStudioCurated: isStudioCurated,
            isDarkRecommended: isDarkColor(back),
            colorSpace: colorSpace,
            backColor: back,
            borderColor: border,
            textColor: text,
            hilitedTextColor: hilitedText,
            hilitedBackColor: hilitedBack,
            candidateTextColor: candidateText,
            hilitedCandidateTextColor: hilitedCandText,
            hilitedCandidateBackColor: hilitedCandBack,
            hilitedCandidateLabelColor: hilitedCandLabel,
            labelColor: label,
            commentTextColor: comment,
            hilitedCommentTextColor: hilitedComment,
            preferredLayout: preferredLayout,
            preferredCornerRadius: node["corner_radius"]?.doubleValue,
            preferredHilitedCornerRadius: node["hilited_corner_radius"]?.doubleValue,
            preferredBorderHeight: node["border_height"]?.doubleValue,
            preferredBorderWidth: node["border_width"]?.doubleValue,
            preferredFontFace: node["font_face"]?.stringValue,
            preferredFontPoint: node["font_point"]?.doubleValue,
            preferredLabelFontPoint: node["label_font_point"]?.doubleValue,
            preferredCandidateFormat: node["candidate_format"]?.stringValue
        )
    }

    private static func isDarkColor(_ c: RimeRGBA) -> Bool {
        let luminance = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        return luminance < 0.45
    }

    private static func parseAppOption(bundleID: String, node: YAMLNode, isSystemDefault: Bool) -> SquirrelAppOption {
        var opt = SquirrelAppOption(bundleID: bundleID, asciiMode: false, inlineMode: .inheritGlobal, vimMode: false, isSystemDefault: isSystemDefault)
        if let entries = node.mappingEntries {
            for (k, v) in entries {
                applyAppOptionField(k, value: v, into: &opt)
            }
        }
        return opt
    }

    private static func applyAppOptionField(_ field: String, value: YAMLNode, into opt: inout SquirrelAppOption) {
        switch field {
        case "ascii_mode":
            if let b = value.boolValue { opt.asciiMode = b }
        case "inline":
            if value.boolValue == true { opt.inlineMode = .forceInline }
        case "no_inline":
            if value.boolValue == true { opt.inlineMode = .forceNoInline }
        case "vim_mode":
            if let b = value.boolValue { opt.vimMode = b }
        default:
            break
        }
    }

    private static func applyAsciiComposer(parts: [String], value: YAMLNode, into cfg: inout AsciiComposerConfig) {
        func applySwitchKey(_ keyName: String, raw: String?) {
            guard let raw, let action = AsciiSwitchAction(rawValue: raw) else { return }
            switch keyName {
            case "Shift_L": cfg.shiftL = action
            case "Shift_R": cfg.shiftR = action
            case "Control_L": cfg.controlL = action
            case "Control_R": cfg.controlR = action
            case "Caps_Lock": cfg.capsLock = action
            default: break
            }
        }

        if parts.count == 1, let entries = value.mappingEntries {
            for (k, v) in entries {
                applyAsciiComposer(parts: ["ascii_composer", k], value: v, into: &cfg)
            }
        } else if parts.count == 2 {
            switch parts[1] {
            case "good_old_caps_lock":
                if let b = value.boolValue { cfg.goodOldCapsLock = b }
            case "inline_uppercase":
                if let b = value.boolValue { cfg.inlineUppercase = b }
            case "inline_keypad":
                if let b = value.boolValue { cfg.inlineKeypad = b }
            case "switch_key":
                if let map = value.mappingEntries {
                    for (sk, sv) in map { applySwitchKey(sk, raw: sv.stringValue) }
                }
            default: break
            }
        } else if parts.count == 3 && parts[1] == "switch_key" {
            applySwitchKey(parts[2], raw: value.stringValue)
        }
    }
}
