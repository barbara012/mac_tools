import RimeStudioCore
import SwiftUI

struct InputKeysView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: RimeStudioState

    private let availableHotkeys: [(id: String, title: String)] = [
        ("Control+grave", "⌃ ` （Control + 反引号）"),
        ("Control+Shift+grave", "⌃⇧ ` （Control + Shift + 反引号）"),
        ("F4", "F4 键")
    ]

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                headerSection
                candidateCountCard
                asciiSwitchCard
                pagingAndSwitcherCard
                generalSquirrelCard
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 24)
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("按键与输入习惯")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
            Text("自定义候选词数量、Shift / CapsLock 中英文切换逻辑、翻页键与基础行为")
                .font(.system(size: 12.5))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
        }
    }

    // MARK: - Candidate Page Size

    private var candidateCountCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("每页候选词数量（menu/page_size）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("横排皮肤推荐 7 或 9 个，竖排皮肤推荐 5 个")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                Spacer()
                HStack(spacing: 5) {
                    ForEach([5, 7, 9], id: \.self) { count in
                        let active = state.defaultCustom.pageSize == count
                        Button {
                            state.defaultCustom.pageSize = count
                        } label: {
                            Text("\(count) 个")
                                .font(.system(size: 12, weight: active ? .semibold : .medium).monospacedDigit())
                                .foregroundColor(active ? .white : RimeTheme.textSecondary(colorScheme))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(active ? RimeTheme.ctaGreenFill : RimeTheme.recessed(colorScheme))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 12) {
                Text("精细调节（3–10）")
                    .font(.system(size: 12.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                Slider(
                    value: Binding(
                        get: { Double(state.defaultCustom.pageSize) },
                        set: { state.defaultCustom.pageSize = Int($0.rounded()) }
                    ),
                    in: 3...10,
                    step: 1
                )
                .tint(RimeTheme.ctaGreenFill)
                Text("\(state.defaultCustom.pageSize) 项")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    .frame(width: 42, alignment: .trailing)
            }
        }
        .padding(16)
        .rimeCard()
    }

    // MARK: - ASCII Composer & Shift Switching

    private var asciiSwitchCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("中英文切换键（ascii_composer）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("配置按下 Shift / Control / Caps Lock 时对已输入拼音的处理方式")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                Spacer()
                HStack(spacing: 6) {
                    presetPill("微信/搜狗习惯") {
                        state.defaultCustom.asciiComposer.shiftL = .commitCode
                        state.defaultCustom.asciiComposer.shiftR = .commitText
                        state.defaultCustom.asciiComposer.controlL = .noop
                        state.defaultCustom.asciiComposer.controlR = .noop
                        state.defaultCustom.asciiComposer.capsLock = .clear
                        state.defaultCustom.asciiComposer.goodOldCapsLock = true
                        state.showToast("已套用微信 / 搜狗中英切换习惯")
                    }
                    presetPill("程序员习惯") {
                        state.defaultCustom.asciiComposer.shiftL = .inlineAscii
                        state.defaultCustom.asciiComposer.shiftR = .commitText
                        state.defaultCustom.asciiComposer.controlL = .noop
                        state.defaultCustom.asciiComposer.controlR = .noop
                        state.defaultCustom.asciiComposer.capsLock = .clear
                        state.defaultCustom.asciiComposer.inlineUppercase = true
                        state.showToast("已套用程序员行内英文习惯")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            switchKeyRow("左 Shift（Shift_L）", selection: $state.defaultCustom.asciiComposer.shiftL)
            rowDivider
            switchKeyRow("右 Shift（Shift_R）", selection: $state.defaultCustom.asciiComposer.shiftR)
            rowDivider
            switchKeyRow("左 Control（Control_L）", selection: $state.defaultCustom.asciiComposer.controlL)
            rowDivider
            switchKeyRow("右 Control（Control_R）", selection: $state.defaultCustom.asciiComposer.controlR)
            rowDivider
            switchKeyRow("大写锁定键（Caps_Lock）", selection: $state.defaultCustom.asciiComposer.capsLock)
            rowDivider
            toggleRow(
                title: "Caps Lock 点亮为大写英文（good_old_caps_lock）",
                subtitle: "关闭后按 Caps Lock 切到小写英文而非大写",
                isOn: $state.defaultCustom.asciiComposer.goodOldCapsLock
            )
            rowDivider
            toggleRow(
                title: "输入大写字母自动进入行内英文（inline_uppercase）",
                subtitle: "适合中英混输，直接输入大写开头单词不断流",
                isOn: $state.defaultCustom.asciiComposer.inlineUppercase
            )
            rowDivider
            toggleRow(
                title: "小键盘强制输出西文数字（inline_keypad）",
                subtitle: "输入过程中按数字小键盘直接输出数字而非选词",
                isOn: $state.defaultCustom.asciiComposer.inlineKeypad
            )
        }
        .padding(.bottom, 6)
        .rimeCard()
    }

    // MARK: - Paging & Switcher Card

    private var pagingAndSwitcherCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("翻页按键与方案选单快捷键")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            toggleRow(
                title: "减号 / 等号（- / =）翻页",
                subtitle: "经典中文输入法翻页键",
                isOn: $state.defaultCustom.keyBinder.pagingWithMinusEqual
            )
            rowDivider
            toggleRow(
                title: "逗号 / 句号（, / .）翻页",
                subtitle: "输入编码时快速前后翻页",
                isOn: $state.defaultCustom.keyBinder.pagingWithCommaPeriod
            )
            rowDivider
            toggleRow(
                title: "方括号（[ / ]）翻页",
                subtitle: "额外开启方括号候选翻页（注意：若方案用于以词定字可关闭）",
                isOn: $state.defaultCustom.keyBinder.pagingWithBrackets
            )
            rowDivider
            toggleRow(
                title: "Emacs 光标编辑键（⌃A / ⌃E / ⌃F / ⌃B）",
                subtitle: "在拼音编码串内支持 Emacs 快捷键移动光标",
                isOn: $state.defaultCustom.keyBinder.emacsEditing
            )
            rowDivider

            VStack(alignment: .leading, spacing: 8) {
                Text("唤出方案选单快捷键（switcher/hotkeys）")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))

                HStack(spacing: 8) {
                    ForEach(availableHotkeys, id: \.id) { hk in
                        let selected = state.defaultCustom.switcherHotkeys.contains(hk.id)
                        Button {
                            if selected {
                                if state.defaultCustom.switcherHotkeys.count > 1 {
                                    state.defaultCustom.switcherHotkeys.removeAll { $0 == hk.id }
                                }
                            } else {
                                state.defaultCustom.switcherHotkeys.append(hk.id)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(selected ? RimeTheme.greenText(colorScheme) : RimeTheme.textTertiary(colorScheme))
                                Text(hk.title)
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected
                                          ? RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.14 : 0.09)
                                          : RimeTheme.recessed(colorScheme))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .padding(.bottom, 6)
        .rimeCard()
    }

    // MARK: - General Squirrel Behavior

    private var generalSquirrelCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("鼠须管系统行为")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            HStack(spacing: 12) {
                Text("默认西文键盘布局（keyboard_layout）")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Spacer()
                Picker(
                    "",
                    selection: Binding(
                        get: { KeyboardLayoutChoice(rawValue: state.squirrelCustom.keyboardLayout) ?? .last },
                        set: { state.squirrelCustom.keyboardLayout = $0.rawValue }
                    )
                ) {
                    ForEach(KeyboardLayoutChoice.allCases) { opt in
                        Text(opt.displayName).tag(opt)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)

            rowDivider

            HStack(spacing: 12) {
                Text("部署与切换系统通知（show_notifications_when）")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Spacer()
                Picker("", selection: $state.squirrelCustom.showNotificationsWhen) {
                    ForEach(SquirrelNotificationMode.allCases) { opt in
                        Text(opt.displayName).tag(opt)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .padding(.bottom, 6)
        .rimeCard()
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(RimeTheme.separator(colorScheme))
            .frame(height: 0.5)
            .padding(.leading, 16)
    }

    private func switchKeyRow(_ title: String, selection: Binding<AsciiSwitchAction>) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
            Spacer()
            Picker("", selection: selection) {
                ForEach(AsciiSwitchAction.allCases) { action in
                    Text(action.displayName).tag(action)
                }
            }
            .labelsHidden()
            .frame(width: 200)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(RimeTheme.ctaGreenFill)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private func presetPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(RimeTheme.greenText(colorScheme))
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    Capsule().fill(RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.10))
                )
        }
        .buttonStyle(.plain)
    }
}
