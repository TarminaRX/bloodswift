import Charts
import SwiftUI

/// Mirrors `Series` in `view.blood`.
struct Series {
    let name: String
    let values: [Double]
}

/// A chart. Swift Charts picks the scales, the colours and what VoiceOver says.
struct Plot: View {
    let node: Node

    var body: some View {
        chart
            .chartLegend(node.series.count > 1 ? .visible : .hidden)
            // It has no height of its own, and would all but vanish in a scrolling page.
            .frame(minHeight: node.mod("height") == nil ? 160 : nil)
    }

    @ViewBuilder private var chart: some View {
        switch node.prompt {
        case "times": drawn(over: node.args.map(Date.init(timeIntervalSince1970:)))
        case "numbers": drawn(over: node.args)
        default:
            // By place, since two labels may be the same: T for Tuesday and for Thursday.
            drawn(over: node.options.indices.map(String.init)).chartXAxis {
                AxisMarks { mark in
                    AxisValueLabel { Text(mark.as(String.self).map(label) ?? "") }
                }
            }
        }
    }

    private func label(_ place: String) -> String { Int(place).map { node.options[$0] } ?? "" }

    private func drawn<X: Plottable>(over xs: [X]) -> some View {
        Chart {
            ForEach(Array(node.series.enumerated()), id: \.offset) { _, series in
                ForEach(Array(zip(xs, series.values).enumerated()), id: \.offset) { i, point in
                    let x = PlottableValue.value("", point.0), y = PlottableValue.value(series.name, point.1)
                    if node.series.count > 1 {
                        mark(x, y, series.name).foregroundStyle(by: .value("", series.name))
                            .accessibilityLabel(spoken(series, i))
                    } else {
                        mark(x, y, series.name).foregroundStyle(node.mod("foreground")?.color ?? .accentColor)
                            .accessibilityLabel(spoken(series, i))
                    }
                }
            }
        }
    }

    @ChartContentBuilder private func mark<X: Plottable>(
        _ x: PlottableValue<X>, _ y: PlottableValue<Double>, _ name: String
    ) -> some ChartContent {
        switch node.text {
        case "line": LineMark(x: x, y: y, series: .value("", name))
        case "area": AreaMark(x: x, y: y, series: .value("", name))
        case "dot": PointMark(x: x, y: y)
        default: BarMark(x: x, y: y)
        }
    }

    private func spoken(_ series: Series, _ i: Int) -> String {
        let place = switch node.prompt {
        case "times": Date(timeIntervalSince1970: node.args[i]).formatted()
        case "numbers": node.args[i].formatted()
        default: node.options[i]
        }
        return series.name.isEmpty ? place : "\(series.name), \(place)"
    }
}
