import Foundation

/// 内置工具：数学表达式计算。
/// 出于安全，不依赖 NSExpression（非法输入会抛 Objective-C 异常导致崩溃），
/// 改为自写递归下降解析器，仅支持 + - * /、括号、一元正负与小数。
struct CalculatorTool: BuiltinTool {
    let name = "calculate"
    var displayName: String { L("数学计算") }
    let defaultsKey = "tools.calculate"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("当你需要进行精确的数学运算（加减乘除、括号、小数）时调用本工具，避免心算出错。expression 只能包含数字与 + - * / ( ) 及空格。",
                                 "Call this tool when you need accurate arithmetic (+, -, *, /, parentheses, decimals) to avoid mental-math errors. expression may contain only numbers and + - * / ( ) and spaces."),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "expression": .object([
                        "type": .string("string"),
                        "description": .string("数学表达式，如 (12.5 + 3) * 2 / 4")
                    ])
                ]),
                "required": .array([.string("expression")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        guard let expression = ToolArguments.string(arguments, "expression") else {
            return toolText("计算失败：表达式参数为空", "Calculation failed: empty expression")
        }

        let allowed = CharacterSet(charactersIn: "0123456789+-*/(). ")
        guard expression.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return toolText("计算失败：表达式含不支持的字符，仅允许数字与 + - * / ( )",
                            "Calculation failed: unsupported characters (only numbers and + - * / ( ))")
        }

        guard let value = CalculatorTool.evaluate(expression) else {
            return toolText("计算失败：表达式无法解析", "Calculation failed: could not parse expression")
        }
        return String(format: toolText("计算结果：%@", "Result: %@"), CalculatorTool.format(value))
    }

    /// 解析并求值；输入非法或除零时返回 nil
    static func evaluate(_ expression: String) -> Double? {
        var parser = Parser(expression)
        guard let value = parser.parseExpression() else { return nil }
        guard parser.isAtEnd else { return nil }
        return value.isFinite ? value : nil
    }

    /// 输出格式化：接近整数则输出整数，否则保留最多 6 位小数
    static func format(_ value: Double) -> String {
        let rounded = (value * 1_000_000).rounded() / 1_000_000
        if rounded == rounded.rounded(), abs(rounded) < 9.2e18 {
            return String(Int64(rounded))
        }
        return String(rounded)
    }

    private struct Parser {
        private let chars: [Character]
        private var index = 0

        init(_ text: String) {
            chars = text.filter { !$0.isWhitespace }.map { $0 }
        }

        var isAtEnd: Bool { index >= chars.count }

        /// expression = term (('+' | '-') term)*
        mutating func parseExpression() -> Double? {
            guard var result = parseTerm() else { return nil }
            while let op = peek(), op == "+" || op == "-" {
                _ = advance()
                guard let rhs = parseTerm() else { return nil }
                result = op == "+" ? result + rhs : result - rhs
            }
            return result
        }

        /// term = factor (('*' | '/') factor)*
        private mutating func parseTerm() -> Double? {
            guard var result = parseFactor() else { return nil }
            while let op = peek(), op == "*" || op == "/" {
                _ = advance()
                guard let rhs = parseFactor() else { return nil }
                if op == "/" {
                    guard rhs != 0 else { return nil }
                    result /= rhs
                } else {
                    result *= rhs
                }
            }
            return result
        }

        /// factor = ('+' | '-') factor | number | '(' expression ')'
        private mutating func parseFactor() -> Double? {
            if let op = peek(), op == "+" || op == "-" {
                _ = advance()
                guard let value = parseFactor() else { return nil }
                return op == "-" ? -value : value
            }
            if peek() == "(" {
                _ = advance()
                guard let value = parseExpression() else { return nil }
                guard advance() == ")" else { return nil }
                return value
            }
            return parseNumber()
        }

        private mutating func parseNumber() -> Double? {
            let start = index
            while let ch = peek(), ch.isNumber || ch == "." {
                _ = advance()
            }
            guard index > start else { return nil }
            return Double(String(chars[start..<index]))
        }

        private func peek() -> Character? {
            index < chars.count ? chars[index] : nil
        }

        @discardableResult
        private mutating func advance() -> Character? {
            guard index < chars.count else { return nil }
            defer { index += 1 }
            return chars[index]
        }
    }
}
