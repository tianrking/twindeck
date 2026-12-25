import Charts
import SwiftUI

public struct RealtimeChartView: View {
    let widget: WidgetSpec
    let seriesMap: [String: [ChartSample]]
    let onClear: () -> Void

    public var body: some View {
        let channels = widget.channels ?? []
        let maxPoints = widget.maxPoints ?? 80

        ForgeCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(widget.title)
                            .font(.subheadline.weight(.semibold))
                        if let unit = widget.unit, !unit.isEmpty {
                            Text("单位: \(unit)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(action: onClear) {
                        Label("清空", systemImage: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                // Channel legend with live values
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(channels) { ch in
                            let color = Color(hex: ch.color ?? "#38BDF8")
                            let latest = seriesMap[ch.key]?.last?.value
                            HStack(spacing: 5) {
                                Circle().fill(color).frame(width: 8, height: 8)
                                Text(ch.label)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(latest.map { String(format: "%.2f", $0) } ?? "--")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                            }
                        }
                    }
                }

                Chart {
                    ForEach(channels) { ch in
                        let samples = Array((seriesMap[ch.key] ?? []).suffix(maxPoints))
                        let color = Color(hex: ch.color ?? "#38BDF8")
                        ForEach(Array(samples.enumerated()), id: \.offset) { idx, pt in
                            LineMark(
                                x: .value("Sample", idx),
                                y: .value("Value", pt.value),
                                series: .value("Channel", ch.label)
                            )
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.catmullRom)
                        }
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading) {
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                        AxisValueLabel().font(.caption2.monospacedDigit())
                    }
                }
                .frame(height: 170)
                .overlay {
                    if channels.allSatisfy({ (seriesMap[$0.key] ?? []).isEmpty }) {
                        Text("连接设备并接收遥测数据后自动绘制波形")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
