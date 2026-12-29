import Foundation

func runTableDataTests() throws {
    let source = "\u{FEFF}Monat;Umsatz;Kosten\r\nJanuar;1.234,50;200\r\n\"Februar; früh\";-34,50;150\r\nMärz;;180\r\nApril;fehlt;175"
    let table = try TableData(text: source)
    precondition(table.separator == .semicolon && table.names == ["Monat", "Umsatz", "Kosten"])
    precondition(table.numeric == [1, 2])
    let sales = table.series(value: 1, label: 0)
    precondition(sales.points.count == 2 && sales.skipped == 2)
    precondition(sales.total == 1200 && sales.mean == 600)
    precondition(sales.points[1].label == "Februar; früh")
    let costs = table.series(value: 2, label: -1)
    precondition(costs.points.last?.label == "4" && costs.total == 705)
    let tabbed = try TableData(text: "A\t12,5\nA\t17,5", header: false)
    precondition(tabbed.separator == .tab && tabbed.series(value: 1, label: 0).mean == 15)
    let duplicate = tabbed.series(value: 1, label: 0).points
    precondition(duplicate[0].id != duplicate[1].id)
    let csv = try TableData(text: "Item,Price\n\"A, B\",\"1,023.25\"\n\"C\"\"D\nE\",20.75")
    precondition(csv.separator == .comma && csv.series(value: 1, label: 0).total == 1044)
    precondition(csv.rows[1][0] == "C\"D\nE")
    precondition(TableData.number("1.234", style: .german) == 1234)
    precondition(TableData.number("1.234", style: .english) == 1.234)
    precondition(TableData.number("−1\u{202f}234,50", style: .automatic) == -1234.5)
    for invalid in ["NaN", "inf", "1.2.3", "12 34", "€", "--1", ""] {
        precondition(TableData.number(invalid, style: .automatic) == nil)
    }
    for invalid in ["", "A;B", "A;B\nx;y", "A;B\nx;2;3", "A;B\n\"unclosed;42", String(repeating: "A", count: 250_001)] {
        precondition((try? TableData(text: invalid)) == nil)
    }
    print("TABLE_DATA_TESTS_OK")
}
