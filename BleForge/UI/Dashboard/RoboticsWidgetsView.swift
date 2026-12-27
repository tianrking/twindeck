import SwiftUI

// MARK: - 1. Continuous Dual-Axis Virtual Joystick (Drone / Humanoid / Quadruped / Rover)

public struct VirtualJoystickWidget: View {
    @ObservedObject var coordinator: AppCoordinator
    let widget: WidgetSpec

    @State private var normalizedX: Double = 0
    @State private var normalizedY: Double = 0
    @State private var lastSendTime: Date = .distantPast
    @State private var initialized = false

    private var autoCenterX: Bool { widget.autoCenterX ?? true }
    private var autoCenterY: Bool { widget.autoCenterY ?? true }

    public var body: some View {
        let padSize: CGFloat = 148
        let knobSize: CGFloat = 46
        let maxRadius = (padSize - knobSize) / 2

        ForgeCard {
            VStack(spacing: 8) {
                HStack {
                    Text(widget.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(String(format: "%.2f, %.2f", normalizedX, normalizedY))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(ForgeTheme.accent)
                }

                ZStack {
                    // Outer radar ring & crosshairs
                    Circle()
                        .fill(Color.primary.opacity(0.05))
                        .frame(width: padSize, height: padSize)
                        .overlay(
                            Circle()
                                .strokeBorder(ForgeTheme.accent.opacity(0.32), lineWidth: 1.5)
                        )
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .frame(width: padSize * 0.55, height: padSize * 0.55)
                    Path { p in
                        p.move(to: CGPoint(x: padSize / 2, y: 10))
                        p.addLine(to: CGPoint(x: padSize / 2, y: padSize - 10))
                        p.move(to: CGPoint(x: 10, y: padSize / 2))
                        p.addLine(to: CGPoint(x: padSize - 10, y: padSize / 2))
                    }
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                    .frame(width: padSize, height: padSize)

                    // Axis labels
                    VStack {
                        Text(widget.yLabel ?? "Y+")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(height: padSize - 12)

                    HStack {
                        Spacer()
                        Text(widget.xLabel ?? "X+")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: padSize - 14)

                    // Draggable thumb knob
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [ForgeTheme.accent, Color(hex: "#0284C7")],
                                center: .topLeading,
                                startRadius: 4,
                                endRadius: knobSize
                            )
                        )
                        .frame(width: knobSize, height: knobSize)
                        .shadow(color: ForgeTheme.accent.opacity(0.45), radius: 6, y: 2)
                        .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1.5))
                        .offset(
                            x: CGFloat(normalizedX) * maxRadius,
                            y: CGFloat(-normalizedY) * maxRadius
                        )
                }
                .frame(width: padSize, height: padSize)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let dx = Double(value.location.x - padSize / 2)
                            let dy = Double(-(value.location.y - padSize / 2))
                            let r = Double(maxRadius)
                            let dist = hypot(dx, dy)
                            if dist > r {
                                normalizedX = (dx / dist)
                                normalizedY = (dy / dist)
                            } else {
                                normalizedX = dx / r
                                normalizedY = dy / r
                            }
                            emitThrottled(force: false)
                        }
                        .onEnded { _ in
                            withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                                if autoCenterX { normalizedX = 0 }
                                if autoCenterY { normalizedY = 0 }
                            }
                            ForgeHaptics.light()
                            emitThrottled(force: true)
                        }
                )
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            if !initialized {
                initialized = true
                if !autoCenterY {
                    normalizedY = widget.defaultValue ?? -1.0
                }
            }
        }
    }

    private func emitThrottled(force: Bool) {
        let now = Date()
        let minInterval: TimeInterval = coordinator.connectionState.isConnected ? 0.05 : 0.016
        if !force && now.timeIntervalSince(lastSendTime) < minInterval {
            return
        }
        lastSendTime = now
        let rx = (normalizedX * 100).rounded() / 100
        let ry = (normalizedY * 100).rounded() / 100
        coordinator.triggerWidget(
            widget,
            value: .object(["x": .double(rx), "y": .double(ry)])
        )
    }
}

// MARK: - 2. PX4 Aviation Artificial Horizon / Attitude Indicator

public struct AttitudeHorizonWidget: View {
    @ObservedObject var coordinator: AppCoordinator
    let widget: WidgetSpec

    public var body: some View {
        let pitch = coordinator.telemetryValues[widget.pitchKey ?? "pitch"]?.doubleValue ?? 0
        let roll = coordinator.telemetryValues[widget.rollKey ?? "roll"]?.doubleValue ?? 0
        let yaw = coordinator.telemetryValues[widget.yawKey ?? "yaw"]?.doubleValue ?? 0
        let alt = widget.altitudeKey.flatMap { coordinator.telemetryValues[$0]?.doubleValue }

        ForgeCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(widget.title, systemImage: "safari.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(String(format: "HDG %03.0f°", ((yaw.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(ForgeTheme.accent.opacity(0.16))
                        .foregroundStyle(ForgeTheme.accent)
                        .clipShape(Capsule())
                }

                HStack(spacing: 14) {
                    // Artificial Horizon Ball
                    Canvas { ctx, size in
                        let rect = CGRect(origin: .zero, size: size)
                        let center = CGPoint(x: size.width / 2, y: size.height / 2)
                        let radius = min(size.width, size.height) / 2

                        ctx.clip(to: Path(ellipseIn: rect))

                        var rotated = ctx
                        rotated.translateBy(x: center.x, y: center.y)
                        rotated.rotate(by: .degrees(-roll))
                        let pitchOffset = CGFloat(max(-45, min(45, pitch))) * (radius / 45.0)
                        rotated.translateBy(x: 0, y: pitchOffset)

                        // Sky & Ground halves
                        let big = radius * 3
                        rotated.fill(
                            Path(CGRect(x: -big, y: -big, width: big * 2, height: big)),
                            with: .linearGradient(
                                Gradient(colors: [Color(hex: "#0369A1"), Color(hex: "#38BDF8")]),
                                startPoint: CGPoint(x: 0, y: -radius),
                                endPoint: CGPoint(x: 0, y: 0)
                            )
                        )
                        rotated.fill(
                            Path(CGRect(x: -big, y: 0, width: big * 2, height: big)),
                            with: .linearGradient(
                                Gradient(colors: [Color(hex: "#92400E"), Color(hex: "#451A03")]),
                                startPoint: CGPoint(x: 0, y: 0),
                                endPoint: CGPoint(x: 0, y: radius)
                            )
                        )
                        // Horizon line & pitch ladder
                        var ladder = Path()
                        ladder.move(to: CGPoint(x: -big, y: 0))
                        ladder.addLine(to: CGPoint(x: big, y: 0))
                        for deg in [-20, -10, 10, 20] {
                            let y = CGFloat(-deg) * (radius / 45.0)
                            let halfW: CGFloat = abs(deg) == 10 ? 18 : 28
                            ladder.move(to: CGPoint(x: -halfW, y: y))
                            ladder.addLine(to: CGPoint(x: halfW, y: y))
                        }
                        rotated.stroke(ladder, with: .color(.white.opacity(0.85)), lineWidth: 1.5)

                        // Fixed aircraft reference reticle
                        var reticle = Path()
                        reticle.move(to: CGPoint(x: center.x - 28, y: center.y))
                        reticle.addLine(to: CGPoint(x: center.x - 8, y: center.y))
                        reticle.addLine(to: CGPoint(x: center.x - 8, y: center.y + 6))
                        reticle.move(to: CGPoint(x: center.x + 28, y: center.y))
                        reticle.addLine(to: CGPoint(x: center.x + 8, y: center.y))
                        reticle.addLine(to: CGPoint(x: center.x + 8, y: center.y + 6))
                        ctx.stroke(reticle, with: .color(Color(hex: "#F59E0B")), lineWidth: 2.5)
                        ctx.fill(Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)), with: .color(Color(hex: "#F59E0B")))
                    }
                    .frame(width: 132, height: 132)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 2))

                    VStack(alignment: .leading, spacing: 10) {
                        attitudeMetric(label: L10n.bi("PITCH 俯仰", "PITCH"), value: String(format: "%+.1f°", pitch), tint: ForgeTheme.accent)
                        attitudeMetric(label: L10n.bi("ROLL 横滚", "ROLL"), value: String(format: "%+.1f°", roll), tint: ForgeTheme.warning)
                        if let alt {
                            attitudeMetric(label: L10n.bi("ALT 相对高度", "ALTITUDE"), value: String(format: "%.1f m", alt), tint: ForgeTheme.success)
                        } else {
                            attitudeMetric(label: L10n.bi("YAW 偏航", "HEADING"), value: String(format: "%+.1f°", yaw), tint: ForgeTheme.luaBadge)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func attitudeMetric(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit().weight(.bold))
                .foregroundStyle(tint)
        }
    }
}

// MARK: - 3. Multi-Joint Controller Group (6-DOF Arm / Humanoid / Quadruped)

public struct JointGroupWidget: View {
    @ObservedObject var coordinator: AppCoordinator
    let widget: WidgetSpec

    @State private var targets: [String: Double] = [:]

    public var body: some View {
        let joints = widget.joints ?? []

        ForgeCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(widget.title)
                            .font(.subheadline.weight(.semibold))
                        Text(L10n.bi("\(joints.count) 关节协同控制 · 实线目标 / 胶囊反馈", "\(joints.count) Coordinated Joints · Live Target & Feedback"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.bi("一键归零", "Zero All")) {
                        ForgeHaptics.medium()
                        for j in joints {
                            let def = j.defaultValue ?? 0
                            coordinator.setJointAngleLive(
                                id: j.id,
                                bindKey: j.bindKey,
                                displayAngle: def,
                                action: widget.action ?? "set_joint",
                                target: widget.target ?? "tx",
                                forceSend: true
                            )
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                ForEach(joints) { joint in
                    let lo = min(joint.min, joint.max)
                    let hi = max(lo + 1e-4, max(joint.min, joint.max))
                    let rawStep = joint.step ?? ((hi - lo) <= 2.0 ? 0.005 : 1.0)
                    let safeStep = (rawStep > 0 && rawStep <= (hi - lo)) ? rawStep : max(1e-4, (hi - lo) / 100.0)
                    let rawTarget = coordinator.liveJointAngles[joint.id]
                        ?? joint.bindKey.flatMap { coordinator.telemetryValues[$0]?.doubleValue }
                        ?? joint.defaultValue
                        ?? lo
                    let currentTarget = max(lo, min(hi, rawTarget.isFinite ? rawTarget : lo))
                    let feedback = joint.bindKey.flatMap { coordinator.telemetryValues[$0]?.doubleValue }
                    let unit = joint.unit ?? "°"
                    let fmt = (hi - lo) <= 2.0 ? "%.3f%@" : "%.1f%@"

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(joint.label)
                                .font(.caption.weight(.semibold))
                            Spacer()
                            if coordinator.isAnyHardwareConnected, let fb = feedback {
                                Text(String(format: L10n.bi("实际 ", "ACT ") + fmt, fb, unit))
                                    .font(.caption2.monospacedDigit())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(ForgeTheme.success.opacity(0.15))
                                    .foregroundStyle(ForgeTheme.success)
                                    .clipShape(Capsule())
                            }
                            Text(String(format: L10n.bi("目标 ", "TGT ") + fmt, currentTarget, unit))
                                .font(.caption.monospacedDigit().weight(.bold))
                                .foregroundStyle(ForgeTheme.accent)
                                .frame(minWidth: 74, alignment: .trailing)
                        }

                        Slider(
                            value: Binding(
                                get: { currentTarget },
                                set: { val in
                                    coordinator.setJointAngleLive(
                                        id: joint.id,
                                        bindKey: joint.bindKey,
                                        displayAngle: val,
                                        action: widget.action ?? "set_joint",
                                        target: widget.target ?? "tx",
                                        forceSend: false
                                    )
                                }
                            ),
                            in: lo...hi,
                            step: safeStep,
                            onEditingChanged: { editing in
                                if !editing {
                                    let val = coordinator.liveJointAngles[joint.id] ?? currentTarget
                                    ForgeHaptics.light()
                                    coordinator.setJointAngleLive(
                                        id: joint.id,
                                        bindKey: joint.bindKey,
                                        displayAngle: max(lo, min(hi, val)),
                                        action: widget.action ?? "set_joint",
                                        target: widget.target ?? "tx",
                                        forceSend: true
                                    )
                                }
                            }
                        )
                        .tint(ForgeTheme.accent)
                    }
                }
            }
        }
    }
}

// MARK: - 4. Flight / Gait Mode Picker Matrix (PX4 Modes / Humanoid & Quadruped Gaits)

public struct ModePickerWidget: View {
    @ObservedObject var coordinator: AppCoordinator
    let widget: WidgetSpec

    @State private var selectedLocal: String = ""

    public var body: some View {
        let modes = widget.modes ?? []
        let activeMode = widget.bindKey.flatMap { coordinator.telemetryValues[$0]?.formatted(precision: 0) }
        let current = (activeMode != nil && activeMode != "--") ? activeMode! : selectedLocal

        let columns = [GridItem(.adaptive(minimum: 88), spacing: 8)]

        ForgeCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(widget.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if !current.isEmpty {
                        Text(current)
                            .font(.caption2.monospaced().weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(ForgeTheme.success.opacity(0.18))
                            .foregroundStyle(ForgeTheme.success)
                            .clipShape(Capsule())
                    }
                }

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(modes) { option in
                        let isSelected = current.caseInsensitiveCompare(option.value) == .orderedSame
                            || current.caseInsensitiveCompare(option.label) == .orderedSame
                        let tint = modeTint(option.style, selected: isSelected)
                        Button {
                            selectedLocal = option.value
                            if option.style == .danger {
                                ForgeHaptics.heavy()
                            } else {
                                ForgeHaptics.medium()
                            }
                            coordinator.triggerWidget(widget, value: .string(option.value))
                        } label: {
                            HStack(spacing: 4) {
                                if let icon = option.icon {
                                    Image(systemName: icon).font(.caption2)
                                }
                                Text(option.label)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .padding(.horizontal, 6)
                            .background(isSelected ? tint : tint.opacity(0.14))
                            .foregroundStyle(isSelected ? Color.white : tint)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func modeTint(_ style: ButtonStyleKind?, selected: Bool) -> Color {
        switch style ?? .primary {
        case .primary: return ForgeTheme.accent
        case .secondary: return selected ? ForgeTheme.accent : .primary
        case .danger: return ForgeTheme.danger
        case .success: return ForgeTheme.success
        }
    }
}
