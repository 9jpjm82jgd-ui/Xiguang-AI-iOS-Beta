import Foundation

@main
struct TableChecks {
    static func main() {
        let input = """
        ## 核心能力对比
        | 维度 | GPT-6.3 Astra | DeepSeek V4.1 Flash (1214) |
        | :--- | ---: | :---: |
        | **API 定价** | $8 / $40 每百万 token（输入/输出） | $0.15 / $1.20 |
        | 空格 | | a\\|b |
        | 生成中 | abc
        正文
        """
        let sections = ReplySection.split(input)
        precondition(sections.count == 3 && sections[2].text == "正文")
        let rows = sections[1].rows
        precondition(rows.count == 4 && rows[1].count == 3)
        precondition(rows[1][1] == "$8 / $40 每百万 token（输入/输出）")
        precondition(rows[2][1].isEmpty && rows[2][2] == "a\\|b")
        precondition(rows[3].count == 2)
        precondition(!ReplySection.stacked(columns: 3, width: 364, minimum: 94))
        precondition(ReplySection.stacked(columns: 4, width: 364, minimum: 94))
        precondition(ReplySection.stacked(columns: 3, width: 270, minimum: 94))
        precondition(ReplySection.stacked(columns: 3, width: 364, minimum: 150))
        precondition(ReplySection.split("~~~\nA|B\n---|---\n~~~").first?.rows.isEmpty == true)
        precondition(ReplySection.split("A|B\n---|---\n1|2").first?.rows.count == 2)
        // Regression #6: single-column table never enters stacked layout even under large Dynamic Type.
        precondition(!ReplySection.stacked(columns: 1, width: 80, minimum: 150))
        let singleCol = ReplySection.split("| 列 |\n|---|\n| 值 |").first?.rows ?? []
        precondition(singleCol == [["列"], ["值"]])
        // Regression #7: outer-pipe-less row preserves trailing empty cell without affecting outer-pipe rows.
        let trailingEmpty = ReplySection.split("A | B | C\n---|---|---\n1 | 2 | ").first?.rows ?? []
        precondition(trailingEmpty == [["A", "B", "C"], ["1", "2", ""]])
        let outerPipes = ReplySection.split("| A | B |\n|---|---|\n| 1 | 2 |").first?.rows ?? []
        precondition(outerPipes == [["A", "B"], ["1", "2"]])
    }
}
