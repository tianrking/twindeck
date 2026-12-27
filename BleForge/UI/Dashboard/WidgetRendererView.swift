import SwiftUI

public struct WidgetRendererView: View {
    @ObservedObject var coordinator: AppCoordinator
    let widget: WidgetSpec

    @State private var localSliderValue: Double = 0
    @State private var hasInitializedSlider = false
    @State private var inputText: String = ""

    public var body: some View {
        switch widget.type {
        case .button:
            buttonCard
        case .toggle:
            toggleCard
        case .slider:
            sliderCard
        case .dpad:
            dpadCard
        case .joystick:
            VirtualJoystickWidget(coordinator: coordinator, widget: widget)
        case .attitude:
            AttitudeHorizonWidget(coordinator: coordinator, widget: widget)
        case .scene3d:
            Interactive3DViewportView(
                coordinator: coordinator,
                modelType: widget.model3D ?? coordinator.activePackage.manifest.model3D ?? .arm7,
                jointSpecs: widget.joints ?? coordinator.activePackage.manifest.allJointSpecs(),
                jointAction: widget.action ?? "set_joint",
                jointTarget: widget.target ?? "tx"
            )
        case .jointGroup:
            JointGroupWidget(coordinator: coordinator, widget: widget)
        case .modePicker:
            ModePickerWidget(coordinator: coordinator, widget: widget)
        case .value:
            valueCard
        case .status:
            statusCard
        case .chart:
            RealtimeChartView(
                widget: widget,
                seriesMap: coordinator.chartSeries,
                onClear: { coordinator.clearCharts() }
            )
        case .input:
            inputCard
        case .console:
            consoleCard
        }
    }

    private var buttonTint: Color {
        switch widget.style ?? .primary {
        case .primary: return ForgeTheme.accent
        case .secondary: return .secondary
        case .danger: return ForgeTheme.danger
        case .success: return ForgeTheme.success
        }
    }

    private var buttonCard: some View {
        Button {
            if widget.style == .danger {
                ForgeHaptics.heavy()
            } else {
                ForgeHaptics.medium()
            }
            coordinator.triggerWidget(widget, value: .bool(true))
        } label: {
            HStack(spacing: 8) {
                if let icon = widget.icon {
                    Image(systemName: icon)
                        .font(.body.weight(.semibold))
                }
                Text(widget.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 12)
            .background(buttonTint.opacity(widget.style == .secondary ? 0.16 : 0.92))
            .foregroundStyle(widget.style == .secondary ? Color.primary : Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var toggleCard: some View {
        let isOn = Binding<Bool>(
            get: {
                if let key = widget.bindKey, let v = coordinator.telemetryValues[key]?.boolValue {
                    return v
                }
                return false
            },
            set: { newValue in
                coordinator.triggerWidget(widget, value: .bool(newValue))
            }
        )

        return ForgeCard {
            Toggle(isOn: isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(widget.title)
                        .font(.subheadline.weight(.semibold))
                    if let sub = widget.subtitle {
                        Text(sub).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .tint(ForgeTheme.accent)
        }
    }

    private var sliderCard: some View {
        let rawLo = widget.min ?? 0
        let rawHi = widget.max ?? 100
        let lo = min(rawLo, rawHi)
        let hi = max(lo + 1e-4, max(rawLo, rawHi))
        let rawStep = widget.step ?? 1
        let step = (rawStep > 0 && rawStep <= (hi - lo)) ? rawStep : max(1e-4, (hi - lo) / 100.0)
        let rawDisplayed = hasInitializedSlider
            ? localSliderValue
            : (widget.bindKey.flatMap { coordinator.telemetryValues[$0]?.doubleValue } ?? widget.defaultValue ?? lo)
        let displayed = max(lo, min(hi, rawDisplayed.isFinite ? rawDisplayed : lo))

        return ForgeCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(widget.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(String(format: step < 1 ? "%.2f" : "%.0f", displayed)) \(widget.unit ?? "")")
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(ForgeTheme.accent)
                }
                Slider(
                    value: Binding(
                        get: { displayed },
                        set: { val in
                            hasInitializedSlider = true
                            localSliderValue = val
                            if let key = widget.bindKey, !key.isEmpty {
                                coordinator.telemetryValues[key] = .double(val)
                            }
                        }
                    ),
                    in: lo...hi,
                    step: step,
                    onEditingChanged: { editing in
                        if !editing {
                            coordinator.triggerWidget(widget, value: .double(localSliderValue))
                        }
                    }
                )
                .tint(ForgeTheme.accent)
            }
        }
    }

    private var dpadCard: some View {
        ForgeCard {
            VStack(spacing: 10) {
                HStack {
                    Text(widget.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("点击发送方向指令")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 8) {
                    dpadButton(symbol: "chevron.up", dir: "up")
                    HStack(spacing: 16) {
                        dpadButton(symbol: "chevron.left", dir: "left")
                        Button {
                            ForgeHaptics.heavy()
                            coordinator.triggerWidget(widget, value: .string("stop"))
                        } label: {
                            Text("STOP")
                                .font(.caption.weight(.bold))
                                .frame(width: 64, height: 48)
                                .background(ForgeTheme.danger)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        dpadButton(symbol: "chevron.right", dir: "right")
                    }
                    dpadButton(symbol: "chevron.down", dir: "down")
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func dpadButton(symbol: String, dir: String) -> some View {
        Button {
            ForgeHaptics.light()
            coordinator.triggerWidget(widget, value: .string(dir))
        } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.bold))
                .frame(width: 64, height: 48)
                .background(ForgeTheme.accent.opacity(0.16))
                .foregroundStyle(ForgeTheme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var valueCard: some View {
        let val = widget.bindKey.flatMap { coordinator.telemetryValues[$0] } ?? .null
        let formatted = val.formatted(precision: widget.precision ?? 2)

        return ForgeCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(widget.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(formatted)
                        .font(.title2.monospacedDigit().weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if let unit = widget.unit, !unit.isEmpty {
                        Text(unit)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var statusCard: some View {
        let active = widget.bindKey.flatMap { coordinator.telemetryValues[$0]?.boolValue } ?? false
        let label = active ? (widget.trueLabel ?? "ACTIVE") : (widget.falseLabel ?? "IDLE")

        return ForgeCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(widget.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Circle()
                        .fill(active ? ForgeTheme.success : Color.secondary.opacity(0.4))
                        .frame(width: 10, height: 10)
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(active ? ForgeTheme.success : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
    }

    private var inputCard: some View {
        ForgeCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(widget.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text((widget.inputMode ?? .utf8).rawValue.uppercased())
                        .font(.caption2.monospaced().weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(ForgeTheme.accent.opacity(0.15))
                        .foregroundStyle(ForgeTheme.accent)
                        .clipShape(Capsule())
                }
                HStack(spacing: 8) {
                    TextField(widget.placeholder ?? "输入发送内容…", text: $inputText)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("发送") {
                        coordinator.triggerWidget(widget, value: .string(inputText))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ForgeTheme.accent)
                    .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var consoleCard: some View {
        let maxLines = widget.maxLines ?? 80
        let entries = Array(coordinator.logs.prefix(maxLines))

        return ForgeCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(widget.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("清空") {
                        coordinator.clearLogs()
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if entries.isEmpty {
                            Text("暂无收发与脚本日志")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 12)
                        } else {
                            ForEach(entries) { entry in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(entry.direction.rawValue)
                                            .font(.caption2.monospaced().weight(.bold))
                                            .foregroundStyle(color(for: entry.direction))
                                        Text("[\(entry.tag)]")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                        Text(entry.message)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                    }
                                    if let hex = entry.hexPayload, !hex.isEmpty {
                                        Text(hex)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .padding(.leading, 24)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(height: 180)
            }
        }
    }

    private func color(for dir: LogDirection) -> Color {
        switch dir {
        case .tx: return ForgeTheme.accent
        case .rx: return ForgeTheme.success
        case .script: return ForgeTheme.luaBadge
        case .system: return .secondary
        case .error: return ForgeTheme.danger
        }
    }
}
