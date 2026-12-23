import IcedAmericanoCore
import SwiftUI

private enum PolicyFlatRow: Identifiable {
    case groupHeader(group: ProxyGroupUI, isCollapsed: Bool, hasRows: Bool)
    case nodeRow(id: String, groupName: String, activeNode: String, nodes: [String], isLastRow: Bool)
    case spacer(id: String)

    var id: String {
        switch self {
        case .groupHeader(let g, _, _): return "hdr:\(g.name)"
        case .nodeRow(let id, _, _, _, _): return id
        case .spacer(let id): return id
        }
    }
}

struct PoliciesView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var searchText = ""
    @State private var onlyFastNodes = false
    @State private var collapsedGroups: Set<String> = []
    @State private var columnCount: Int = 4

    private var allCollapsed: Bool {
        !state.proxyGroups.isEmpty && collapsedGroups.count >= state.proxyGroups.count
    }

    private func buildFlatRows(columns: Int) -> [PolicyFlatRow] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cols = max(2, columns)
        var rows: [PolicyFlatRow] = []
        rows.reserveCapacity(state.proxyGroups.count * 6)

        for g in state.proxyGroups {
            var candidates = g.all
            if onlyFastNodes {
                candidates = candidates.filter { name in
                    if name == g.now { return true }
                    if let ms = state.proxyNodes[name]?.delayMs, ms > 0, ms < 220 { return true }
                    return false
                }
            }
            if !q.isEmpty && !g.name.lowercased().contains(q) {
                candidates = candidates.filter { $0.lowercased().contains(q) }
            }
            guard !candidates.isEmpty || (q.isEmpty && !onlyFastNodes) else { continue }

            let isCollapsed = collapsedGroups.contains(g.name)
            let showRows = !isCollapsed && !candidates.isEmpty
            var displayGroup = g
            displayGroup.all = candidates

            rows.append(.groupHeader(group: displayGroup, isCollapsed: isCollapsed, hasRows: showRows))

            if showRows {
                let total = candidates.count
                var offset = 0
                var rowIdx = 0
                while offset < total {
                    let end = min(offset + cols, total)
                    let slice = Array(candidates[offset..<end])
                    let isLast = end >= total
                    rows.append(.nodeRow(
                        id: "row:\(g.name):\(rowIdx)",
                        groupName: g.name,
                        activeNode: g.now,
                        nodes: slice,
                        isLastRow: isLast
                    ))
                    offset = end
                    rowIdx += 1
                }
            }

            rows.append(.spacer(id: "gap:\(g.name)"))
        }
        return rows
    }

    var body: some View {
        let flatRows = buildFlatRows(columns: columnCount)

        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                // Editorial Title + Floating Action Strip
                HStack(alignment: .bottom, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("策略矩阵")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("\(state.proxyGroups.count) 个策略组 · \(state.activeProfile.proxyCount) 个可用节点")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("搜索策略组或节点…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .frame(width: 165)
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7.5)
                    .nativeLiquidGlass(in: Capsule())

                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            if allCollapsed {
                                collapsedGroups.removeAll()
                            } else {
                                collapsedGroups = Set(state.proxyGroups.map(\.name))
                            }
                        }
                    } label: {
                        Image(systemName: allCollapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 31, height: 31)
                            .nativeLiquidGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.92))
                    .help(allCollapsed ? "展开全部策略组" : "折叠全部策略组")

                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            onlyFastNodes.toggle()
                        }
                    } label: {
                        Label("<220ms", systemImage: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(onlyFastNodes ? BrandColors.accentGreen : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7.5)
                            .nativeLiquidGlass(
                                in: Capsule(),
                                tint: onlyFastNodes ? BrandColors.accentGreen.opacity(0.18) : nil,
                                interactive: true
                            )
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.94))

                    Button {
                        state.testAllGroupsDelay()
                    } label: {
                        Label("全网测速", systemImage: "bolt.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8)
                            .background(
                                LinearGradient(colors: [BrandColors.accentBlue, Color(red: 0.02, green: 0.38, blue: 0.92)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: Capsule()
                            )
                            .shadow(color: BrandColors.accentBlue.opacity(0.28), radius: 8, y: 3)
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.93))
                }

                // Single flattened LazyVStack -> true 1-row-at-a-time virtualization for locked 120fps scrolling!
                LazyVStack(spacing: 0) {
                    ForEach(flatRows) { row in
                        switch row {
                        case .groupHeader(let group, let isCollapsed, let hasRows):
                            groupHeaderRow(group: group, isCollapsed: isCollapsed, hasRows: hasRows)

                        case .nodeRow(_, let groupName, let activeNode, let nodes, let isLastRow):
                            nodeGridRow(
                                groupName: groupName,
                                activeNode: activeNode,
                                nodes: nodes,
                                columns: columnCount,
                                isLastRow: isLastRow
                            )

                        case .spacer:
                            Color.clear.frame(height: 14)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 62)
            .padding(.bottom, 92)
        }
        .onGeometryChange(for: Int.self) { proxy in
            let avail = max(400, proxy.size.width - 80)
            return max(2, min(6, Int(avail / 205)))
        } action: { newCols in
            if newCols != columnCount {
                columnCount = newCols
            }
        }
    }

    private func groupHeaderRow(group: ProxyGroupUI, isCollapsed: Bool, hasRows: Bool) -> some View {
        let corners = hasRows
            ? RectangleCornerRadii(topLeading: 22, bottomLeading: 0, bottomTrailing: 0, topTrailing: 22)
            : RectangleCornerRadii(topLeading: 22, bottomLeading: 22, bottomTrailing: 22, topTrailing: 22)

        return HStack(spacing: 12) {
            Image(systemName: iconForGroupType(group.type))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BrandColors.accentBlue)
                .frame(width: 36, height: 36)
                .background(BrandColors.accentBlue.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 8) {
                    Text(group.name)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text(Formatters.groupTypeLabel(group.type))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(BrandColors.pill(scheme), in: Capsule())
                }
                HStack(spacing: 6) {
                    Circle().fill(BrandColors.accentBlue).frame(width: 5.5, height: 5.5)
                    Text(group.now.isEmpty ? "未选择" : group.now)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BrandColors.accentBlue)
                        .lineLimit(1)
                    Text("· \(group.all.count) 节点")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            LatencySignalPill(
                delayMs: state.proxyNodes[group.now]?.delayMs,
                isTesting: group.isTesting
            )

            Button {
                state.testGroupDelay(group.name)
            } label: {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(BrandColors.panelRecessed(scheme), in: Circle())
            }
            .buttonStyle(TactileScaleButtonStyle(scale: 0.88))

            Image(systemName: "chevron.down")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                .frame(width: 22)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(
            UnevenRoundedRectangle(cornerRadii: corners, style: .continuous)
                .fill(BrandColors.panelSurface(scheme))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.18)) {
                if isCollapsed { collapsedGroups.remove(group.name) }
                else { collapsedGroups.insert(group.name) }
            }
        }
    }

    private func nodeGridRow(
        groupName: String,
        activeNode: String,
        nodes: [String],
        columns: Int,
        isLastRow: Bool
    ) -> some View {
        let corners = isLastRow
            ? RectangleCornerRadii(topLeading: 0, bottomLeading: 22, bottomTrailing: 22, topTrailing: 0)
            : RectangleCornerRadii(topLeading: 0, bottomLeading: 0, bottomTrailing: 0, topTrailing: 0)

        return HStack(spacing: 10) {
            ForEach(0..<columns, id: \.self) { idx in
                if idx < nodes.count {
                    let nodeName = nodes[idx]
                    let info = state.proxyNodes[nodeName]
                    PolicyNodeTile(
                        name: nodeName,
                        type: info?.type ?? "Proxy",
                        delayMs: info?.delayMs,
                        isSelected: nodeName == activeNode,
                        onSelect: { state.selectProxy(groupName: groupName, proxyName: nodeName) },
                        onTest: { state.testSingleProxy(nodeName) }
                    )
                    .equatable()
                } else {
                    Color.clear
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, isLastRow ? 16 : 10)
        .background(
            UnevenRoundedRectangle(cornerRadii: corners, style: .continuous)
                .fill(BrandColors.panelSurface(scheme))
        )
    }

    private func iconForGroupType(_ type: String) -> String {
        switch type.lowercased() {
        case "url-test", "urltest": return "gauge.with.dots.needle.67percent"
        case "fallback": return "arrow.uturn.right"
        case "load-balance", "loadbalance": return "scale.3d"
        default: return "arrow.triangle.branch"
        }
    }
}

/// Zero-tracking-area, Equatable sculpted node tile with internal sapphire radial glow when selected.
struct PolicyNodeTile: View, Equatable {
    let name: String
    let type: String
    let delayMs: Int?
    let isSelected: Bool
    let onSelect: () -> Void
    let onTest: () -> Void

    @Environment(\.colorScheme) private var scheme

    nonisolated static func == (lhs: PolicyNodeTile, rhs: PolicyNodeTile) -> Bool {
        lhs.name == rhs.name &&
        lhs.type == rhs.type &&
        lhs.delayMs == rhs.delayMs &&
        lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? BrandColors.accentBlue : .primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14.5))
                            .foregroundStyle(BrandColors.accentBlue)
                    }
                }
                HStack {
                    Text(type.uppercased())
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer()
                    LatencySignalPill(delayMs: delayMs, onTap: onTest)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tileBackground)
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.97))
    }

    @ViewBuilder
    private var tileBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        if isSelected {
            shape.fill(
                LinearGradient(
                    colors: [
                        BrandColors.accentBlue.opacity(scheme == .dark ? 0.28 : 0.17),
                        BrandColors.accentBlue.opacity(scheme == .dark ? 0.14 : 0.08)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        } else {
            shape.fill(BrandColors.panelRecessed(scheme))
        }
    }
}
