import SwiftUI
import Charts
import UniformTypeIdentifiers
import UIKit

private struct TableChartPNG: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    let bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

private enum TablePlotStyle: String, CaseIterable {
    case bars = "Säulen"
    case line = "Linie"
}

private struct TablePlot: View {
    let points: [TableData.Point]
    let style: TablePlotStyle
    let name: String

    private var ticks: [String] {
        let step = max(1, (points.count + 3) / 4)
        return stride(from: 0, to: points.count, by: step).map { String(points[$0].id) }
    }

    var body: some View {
        Chart(points) { point in
            if style == .bars {
                BarMark(x: .value("Zeile", String(point.id)), y: .value(name, point.value))
                    .foregroundStyle(point.value < 0 ? Color.orange : Color.teal)
                    .accessibilityLabel(Text(verbatim: point.label))
                    .accessibilityValue(Text(verbatim: point.value.formatted()))
            } else {
                LineMark(x: .value("Zeile", String(point.id)), y: .value(name, point.value))
                    .foregroundStyle(Color.indigo)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                    .accessibilityLabel(Text(verbatim: point.label))
                    .accessibilityValue(Text(verbatim: point.value.formatted()))
                if points.count <= 30 {
                    PointMark(x: .value("Zeile", String(point.id)), y: .value(name, point.value))
                        .foregroundStyle(Color.indigo)
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { mark in
                AxisTick()
                AxisValueLabel {
                    if let id = mark.as(String.self), let point = points.first(where: { String($0.id) == id }) {
                        Text(verbatim: String(point.label.prefix(13))).lineLimit(1)
                    }
                }
            }
        }
    }
}

struct TableAnalysisView: View {
    @State private var input: String
    @State private var delimiter = TableData.Separator.automatic
    @State private var numbers = TableData.NumberStyle.automatic
    @State private var hasHeader = true
    @State private var data: TableData?
    @State private var numeric = 0
    @State private var labels = -1
    @State private var style = TablePlotStyle.bars
    @State private var page = 0
    @State private var problem = ""
    @State private var ready = false
    @State private var export: TableChartPNG?
    @State private var showExport = false
    @State private var result = ""
    @FocusState private var typing: Bool
    private let pageSize = 60

    init(text: String = "") {
        _input = State(initialValue: text)
    }

    var body: some View {
        Form {
            Section {
                TextEditor(text: $input)
                    .font(.system(.callout, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($typing)
                    .frame(minHeight: 125, maxHeight: 210)
                    .accessibilityLabel("Tabelle einfügen oder bearbeiten")
                if input.isEmpty {
                    Button("Beispiel einsetzen") {
                        input = "Monat;Umsatz;Kosten\nJanuar;1.245,20;940,50\nFebruar;1.380,00;971,20\nMärz;1.490,40;1.009,00\nApril;1.470,10;974,00\nMai;1.661,50;953,30"
                    }
                }
                Toggle("Erste Zeile enthält Überschriften", isOn: $hasHeader)
                Picker("Trennzeichen", selection: $delimiter) {
                    ForEach(TableData.Separator.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Zahlenformat", selection: $numbers) {
                    ForEach(TableData.NumberStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Button { analyze() } label: { Label("Tabelle auswerten", systemImage: "chart.xyaxis.line") }
                    .disabled(input.isEmpty)
                if !problem.isEmpty { Text(problem).foregroundStyle(.red).font(.footnote) }
            } header: {
                Text("Tabellendaten")
            } footer: {
                Text("Füge CSV oder kopierte Tabellenzellen ein. Die Auswertung läuft auf dem iPhone. Bei mehrdeutigen Zahlen wie 1.234 wähle das passende Format ausdrücklich.")
            }
            if let data, data.numeric.contains(numeric) {
                controls(data)
                let series = data.series(value: numeric, label: labels)
                summary(series)
                chart(series, name: data.names[numeric])
            }
        }
        .navigationTitle("Tabelle auswerten")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            if !ready {
                ready = true
                if !input.isEmpty { analyze() }
            }
        }
        .onChange(of: input) { _, _ in invalidate() }
        .onChange(of: hasHeader) { _, _ in invalidate() }
        .onChange(of: delimiter) { _, _ in invalidate() }
        .onChange(of: numbers) { _, _ in invalidate() }
        .onChange(of: numeric) { _, _ in page = 0 }
        .fileExporter(isPresented: $showExport, document: export, contentType: .png,
                      defaultFilename: "TensorFold-Diagramm.png") { response in
            switch response {
            case .success: result = "Diagramm als PNG gespeichert."
            case .failure: result = "Das Diagramm konnte nicht gespeichert werden."
            }
            export = nil
        }
    }

    private func controls(_ table: TableData) -> some View {
        Section {
            Picker("Messwerte", selection: $numeric) {
                ForEach(table.numeric, id: \.self) { i in Text("\(i + 1) · \(table.names[i])").tag(i) }
            }
            Picker("Beschriftung", selection: $labels) {
                Text("Zeilennummer").tag(-1)
                ForEach(table.names.indices, id: \.self) { i in Text("\(i + 1) · \(table.names[i])").tag(i) }
            }
            Picker("Diagrammtyp", selection: $style) {
                ForEach(TablePlotStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
        } header: {
            Text("\(table.rows.count) Datenzeilen · \(table.separator.rawValue)")
        }
    }

    private func summary(_ series: TableData.Series) -> some View {
        Section {
            LabeledContent("Summe", value: formatted(series.total))
            LabeledContent("Mittelwert", value: formatted(series.mean))
            LabeledContent("Zahlen", value: String(series.points.count))
        } header: {
            Text("Gesamte Spalte")
        } footer: {
            if series.skipped > 0 {
                Text("\(series.skipped) leere oder ungültige Werte ausgelassen. Die Linie verbindet die übrigen Werte in Tabellenreihenfolge.")
            }
        }
    }

    private func chart(_ series: TableData.Series, name: String) -> some View {
        let last = max(0, (series.points.count - 1) / pageSize)
        let offset = min(page, last) * pageSize
        let slice = Array(series.points.dropFirst(offset).prefix(pageSize))
        let range = "Werte \(offset + 1)–\(offset + slice.count) von \(series.points.count)"
        return Section {
            if last > 0 { Stepper(range, value: $page, in: 0...last) }
            TablePlot(points: slice, style: style, name: name)
                .frame(height: 245).padding(.vertical, 8)
            Button {
                render(slice, series: series, name: name, range: range)
            } label: { Label("Diagramm als PNG sichern", systemImage: "square.and.arrow.up") }
            if !result.isEmpty { Text(result).font(.footnote) }
            DisclosureGroup("Einzelwerte") {
                ForEach(slice) { point in
                    LabeledContent(point.label, value: formatted(point.value))
                }
            }
        } header: {
            Text(verbatim: name).textCase(nil)
        } footer: {
            if last > 0 { Text("Das PNG zeigt die aktuelle Seite und die Kennzahlen der gesamten Spalte.") }
        }
    }

    private func formatted(_ value: Double) -> String {
        if abs(value) >= 1e12 || (value != 0 && abs(value) < 0.000001) {
            return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...7)))
        }
        return value.formatted(.number.precision(.fractionLength(0...6)))
    }

    private func invalidate() {
        data = nil
        problem = ""
        result = ""
        page = 0
    }

    private func analyze() {
        typing = false
        invalidate()
        do {
            let table = try TableData(text: input, separator: delimiter, header: hasHeader, numbers: numbers)
            let first = table.numeric.first ?? 0
            numeric = table.numeric.first(where: { $0 > 0 }) ?? first
            labels = numeric != 0 ? 0 : -1
            data = table
        } catch { problem = error.localizedDescription }
    }

    private func render(_ visible: [TableData.Point], series: TableData.Series, name: String, range: String) {
        let picture = VStack(alignment: .leading, spacing: 20) {
            Text(verbatim: name).font(.largeTitle.bold()).lineLimit(2)
            Text(range).font(.headline)
            TablePlot(points: visible, style: style, name: name).frame(height: 350)
            Text("Gesamte Spalte · Summe \(formatted(series.total)) · Mittelwert \(formatted(series.mean))")
                .font(.title3.monospacedDigit())
            if series.skipped > 0 { Text("\(series.skipped) leere oder ungültige Werte ausgelassen.").font(.footnote) }
        }
        .padding(36).frame(width: 880, alignment: .leading)
        .background(Color.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: picture)
        renderer.scale = 2
        guard let png = renderer.uiImage?.pngData() else {
            result = "PNG konnte nicht erstellt werden."
            return
        }
        export = TableChartPNG(png)
        showExport = true
    }
}
