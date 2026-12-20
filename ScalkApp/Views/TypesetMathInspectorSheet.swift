// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import CoreGraphics
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Math AST & Pure-Swift Parser / LaTeX Serializer

/// Lightweight textbook math AST rendered recursively in pure SwiftUI and serialized to LaTeX.
public indirect enum ScalkMathNode: Sendable, Equatable {
    case number(String)
    case symbol(String)
    case text(String)
    case unary(String, ScalkMathNode)
    case binary(String, ScalkMathNode, ScalkMathNode)
    case fraction(numerator: ScalkMathNode, denominator: ScalkMathNode)
    case radical(index: ScalkMathNode?, radicand: ScalkMathNode)
    case power(base: ScalkMathNode, exponent: ScalkMathNode)
    case subscripted(base: ScalkMathNode, index: ScalkMathNode)
    case parens(open: String, close: String, inner: ScalkMathNode)
    case call(name: String, args: [ScalkMathNode])
    case matrix([[ScalkMathNode]])
    case integral(lower: ScalkMathNode?, upper: ScalkMathNode?, integrand: ScalkMathNode, variable: String)
    case derivative(variable: String, body: ScalkMathNode)
    case sequence([ScalkMathNode])
}

/// Pure-Swift textbook math parser & LaTeX serializer supporting prefix, PEMDAS, Lisp S-expressions,
/// exact fractions, radicals, superscripts, matrices, integrals, derivatives, Greek symbols, and polar `∠`.
public enum ScalkMathTypesetter: Sendable {
    private static let greekUnicode: [String: String] = [
        "pi": "π",
        "tau": "τ",
        "phi": "φ",
        "theta": "θ",
        "omega": "ω",
        "alpha": "α",
        "beta": "β",
        "gamma": "γ",
        "delta": "δ",
        "epsilon": "ε",
        "lambda": "λ",
        "mu": "μ",
        "sigma": "σ",
        "rho": "ρ",
        "psi": "ψ",
        "xi": "ξ",
        "eta": "η",
        "zeta": "ζ",
        "inf": "∞",
        "infinity": "∞",
    ]

    private static let greekLaTeX: [String: String] = [
        "pi": "\\pi", "π": "\\pi",
        "tau": "\\tau", "τ": "\\tau",
        "phi": "\\varphi", "φ": "\\varphi",
        "theta": "\\theta", "θ": "\\theta",
        "omega": "\\omega", "ω": "\\omega",
        "alpha": "\\alpha", "α": "\\alpha",
        "beta": "\\beta", "β": "\\beta",
        "gamma": "\\gamma", "γ": "\\gamma",
        "delta": "\\delta", "δ": "\\delta",
        "epsilon": "\\varepsilon", "ε": "\\varepsilon",
        "lambda": "\\lambda", "λ": "\\lambda",
        "mu": "\\mu", "μ": "\\mu",
        "sigma": "\\sigma", "σ": "\\sigma",
        "rho": "\\rho", "ρ": "\\rho",
        "psi": "\\psi", "ψ": "\\psi",
        "xi": "\\xi", "ξ": "\\xi",
        "eta": "\\eta", "η": "\\eta",
        "zeta": "\\zeta", "ζ": "\\zeta",
        "inf": "\\infty", "infinity": "\\infty", "∞": "\\infty",
    ]

    private static let latexFunctions: Set<String> = [
        "sin", "cos", "tan", "csc", "sec", "cot",
        "arcsin", "arccos", "arctan", "asin", "acos", "atan",
        "sinh", "cosh", "tanh", "ln", "log", "exp", "det", "min", "max", "gcd", "lcm",
    ]

    /// Parses a `scalk` expression or result string into a structured `ScalkMathNode` AST.
    public static func parse(_ raw: String) -> ScalkMathNode {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .text("") }

        // Strip leading `≈ ` / `= ` if present from secondary readouts
        var cleaned = trimmed
        for prefix in ["≈ ", "= ", "~ "] {
            if cleaned.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        // Fast-path 2D matrix `[[...], [...]]` or `[[1 2] [3 4]]`
        if cleaned.hasPrefix("[["), cleaned.hasSuffix("]"), let mat = parseMatrixLiteral(cleaned) {
            return mat
        }

        // S-expression `(op args...)` when balanced
        if cleaned.hasPrefix("("), cleaned.hasSuffix(")"), isSingleBalancedList(cleaned) {
            if let sexpr = parseSExpression(cleaned) {
                return sexpr
            }
        }

        // Bare top-level Polish prefix like `* 5 6` or `/ 355 113`
        if let prefixNode = parseBarePrefix(cleaned) {
            return prefixNode
        }

        // General PEMDAS / engineering infix parser
        var parser = InfixParser(tokens: tokenize(cleaned))
        let node = parser.parseEquation()
        return node
    }

    /// Serializes a raw `scalk` expression or result into clean LaTeX.
    public static func toLaTeX(_ raw: String) -> String {
        toLaTeX(node: parse(raw))
    }

    /// Serializes an expression + result pair into a LaTeX equation string (`lhs = rhs` or `lhs \approx rhs`).
    public static func toLaTeXEquation(expression: String, result: ScalkEvalResult?) -> String {
        let lhs = toLaTeX(expression)
        guard let res = result, res.ok else { return lhs }
        let rhsRaw = res.primary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rhsRaw.isEmpty, !rhsRaw.hasPrefix("#<fn ") else { return lhs }
        let rhs = toLaTeX(rhsRaw)
        let rel = res.exact ? "=" : "\\approx"
        if lhs.isEmpty { return rhs }
        if lhs == rhs { return lhs }
        return "\(lhs) \(rel) \(rhs)"
    }

    /// Converts a `ScalkMathNode` AST into clean textbook LaTeX.
    public static func toLaTeX(node: ScalkMathNode, depth: Int = 0) -> String {
        guard depth < 24 else { return "" }
        switch node {
        case .number(let n):
            return n
        case .symbol(let s):
            if let g = greekLaTeX[s.lowercased()] ?? greekLaTeX[s] {
                return g
            }
            if s.count == 1 { return s }
            return "\\mathrm{\(escapeLaTeXText(s))}"
        case .text(let t):
            return "\\text{\(escapeLaTeXText(t))}"
        case .unary(let op, let inner):
            let rendered = toLaTeX(node: inner, depth: depth + 1)
            switch op {
            case "-", "−": return "-\(rendered)"
            case "+": return "+\(rendered)"
            case "!": return "\(rendered)!"
            case "%": return "\(rendered)\\%"
            case "°": return "\(rendered)^\\circ"
            default: return "\(op)\(rendered)"
            }
        case .binary(let op, let lhs, let rhs):
            let l = toLaTeX(node: lhs, depth: depth + 1)
            let r = toLaTeX(node: rhs, depth: depth + 1)
            switch op {
            case "*", "·": return "\(l) \\cdot \(r)"
            case "×": return "\(l) \\times \(r)"
            case "-", "−": return "\(l) - \(r)"
            case "+": return "\(l) + \(r)"
            case "±", "+-": return "\(l) \\pm \(r)"
            case "∠": return "\(l) \\angle \(r)"
            case "||": return "\(l) \\parallel \(r)"
            case "=": return "\(l) = \(r)"
            case "≈": return "\(l) \\approx \(r)"
            case "<=", "≤": return "\(l) \\le \(r)"
            case ">=", "≥": return "\(l) \\ge \(r)"
            case "!=", "≠": return "\(l) \\neq \(r)"
            case "->", "→": return "\(l) \\to \(r)"
            default: return "\(l) \(op) \(r)"
            }
        case .fraction(let num, let den):
            let n = toLaTeX(node: unwrapParens(num), depth: depth + 1)
            let d = toLaTeX(node: unwrapParens(den), depth: depth + 1)
            return "\\frac{\(n)}{\(d)}"
        case .radical(let idx, let rad):
            let inner = toLaTeX(node: unwrapParens(rad), depth: depth + 1)
            if let idx {
                let idxTex = toLaTeX(node: unwrapParens(idx), depth: depth + 1)
                return "\\sqrt[\(idxTex)]{\(inner)}"
            }
            return "\\sqrt{\(inner)}"
        case .power(let base, let exp):
            let b = toLaTeX(node: base, depth: depth + 1)
            let e = toLaTeX(node: unwrapParens(exp), depth: depth + 1)
            return "{\(b)}^{\(e)}"
        case .subscripted(let base, let idx):
            let b = toLaTeX(node: base, depth: depth + 1)
            let i = toLaTeX(node: unwrapParens(idx), depth: depth + 1)
            return "{\(b)}_{\(i)}"
        case .parens(let open, let close, let inner):
            let body = toLaTeX(node: inner, depth: depth + 1)
            let lDelim = open == "[" ? "[" : "("
            let rDelim = close == "]" ? "]" : ")"
            return "\\left\(lDelim)\(body)\\right\(rDelim)"
        case .call(let name, let args):
            let renderedArgs = args.map { toLaTeX(node: $0, depth: depth + 1) }.joined(separator: ", ")
            let lower = name.lowercased()
            if latexFunctions.contains(lower) {
                let fnCmd = lower == "asin" ? "\\arcsin" : (lower == "acos" ? "\\arccos" : (lower == "atan" ? "\\arctan" : "\\\(lower)"))
                return "\(fnCmd)\\left(\(renderedArgs)\\right)"
            }
            let fnName = greekLaTeX[lower] ?? "\\operatorname{\(escapeLaTeXText(name))}"
            return "\(fnName)\\left(\(renderedArgs)\\right)"
        case .matrix(let rows):
            let body = rows.map { row in
                row.map { toLaTeX(node: $0, depth: depth + 1) }.joined(separator: " & ")
            }.joined(separator: " \\\\ ")
            return "\\begin{bmatrix} \(body) \\end{bmatrix}"
        case .integral(let lower, let upper, let integrand, let variable):
            var prefix = "\\int"
            if let lower {
                prefix += "_{\(toLaTeX(node: unwrapParens(lower), depth: depth + 1))}"
            }
            if let upper {
                prefix += "^{\(toLaTeX(node: unwrapParens(upper), depth: depth + 1))}"
            }
            let body = toLaTeX(node: integrand, depth: depth + 1)
            return "\(prefix) \(body)\\,d\(variable)"
        case .derivative(let variable, let body):
            let inner = toLaTeX(node: body, depth: depth + 1)
            return "\\frac{d}{d\(variable)}\\left(\(inner)\\right)"
        case .sequence(let items):
            return items.map { toLaTeX(node: $0, depth: depth + 1) }.joined(separator: "\\;")
        }
    }

    public static func prettySymbol(_ raw: String) -> String {
        greekUnicode[raw.lowercased()] ?? raw
    }

    private static func unwrapParens(_ node: ScalkMathNode) -> ScalkMathNode {
        if case .parens("(", ")", let inner) = node {
            return inner
        }
        return node
    }

    private static func escapeLaTeXText(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\textbackslash ")
            .replacingOccurrences(of: "_", with: "\\_")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "&", with: "\\&")
            .replacingOccurrences(of: "#", with: "\\#")
    }

    // MARK: - Matrix Literal Parser

    private static func parseMatrixLiteral(_ raw: String) -> ScalkMathNode? {
        let inner = String(raw.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        var rows: [[ScalkMathNode]] = []
        var depth = 0
        var current = ""

        for ch in inner {
            if ch == "[" {
                if depth > 0 { current.append(ch) }
                depth += 1
            } else if ch == "]" {
                depth -= 1
                if depth == 0 {
                    let cells = splitMatrixRow(current)
                    if !cells.isEmpty {
                        rows.append(cells.map { parse($0) })
                    }
                    current = ""
                } else if depth > 0 {
                    current.append(ch)
                }
            } else if depth > 0 {
                current.append(ch)
            }
        }

        guard !rows.isEmpty, rows.allSatisfy({ !$0.isEmpty }) else { return nil }
        return .matrix(rows)
    }

    private static func splitMatrixRow(_ body: String) -> [String] {
        let usesCommas = body.contains(",")
        var cells: [String] = []
        var cur = ""
        var depth = 0
        for ch in body {
            if ch == "(" || ch == "[" { depth += 1 }
            else if ch == ")" || ch == "]" { depth = max(0, depth - 1) }
            let isSep = depth == 0 && (usesCommas ? ch == "," : ch.isWhitespace)
            if isSep {
                let t = cur.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { cells.append(t) }
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        let tail = cur.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { cells.append(tail) }
        return cells
    }

    // MARK: - S-Expression & Bare Prefix Support

    private static func isSingleBalancedList(_ s: String) -> Bool {
        var depth = 0
        for (idx, ch) in s.enumerated() {
            if ch == "(" { depth += 1 }
            else if ch == ")" {
                depth -= 1
                if depth == 0 && idx < s.count - 1 {
                    return false
                }
            }
        }
        return depth == 0
    }

    private static func splitSExprParts(_ inner: String) -> [String] {
        var parts: [String] = []
        var cur = ""
        var depth = 0
        for ch in inner {
            if ch == "(" || ch == "[" {
                if depth == 0 && !cur.isEmpty {
                    parts.append(cur)
                    cur = ""
                }
                depth += 1
                cur.append(ch)
            } else if ch == ")" || ch == "]" {
                depth = max(0, depth - 1)
                cur.append(ch)
                if depth == 0 {
                    parts.append(cur)
                    cur = ""
                }
            } else if ch.isWhitespace && depth == 0 {
                if !cur.isEmpty {
                    parts.append(cur)
                    cur = ""
                }
            } else {
                cur.append(ch)
            }
        }
        if !cur.isEmpty { parts.append(cur) }
        return parts
    }

    private static func parseSExpression(_ expr: String) -> ScalkMathNode? {
        let inner = String(expr.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = splitSExprParts(inner)
        guard let head = parts.first else { return nil }
        let args = Array(parts.dropFirst())
        let lower = head.lowercased()

        // Ensure head looks like an operator or function name (not an infix expression inside parens like `(1 + 2)`)
        let knownPrefixOps: Set<String> = [
            "+", "-", "*", "/", "^", "expt", "sqrt", "cbrt", "integrate", "sym-integrate",
            "deriv", "sym-deriv", "define", "defun", "setq", "cv", "||", "+-", "pm",
        ]
        let isSingleWordHead = head.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "?" }
        guard knownPrefixOps.contains(lower) || (isSingleWordHead && args.count >= 1 && !args.contains(where: { ["+", "-", "*", "/", "^", "="].contains($0) })) else {
            return nil
        }

        return buildPrefixNode(head: head, rawArgs: args)
    }

    private static func parseBarePrefix(_ expr: String) -> ScalkMathNode? {
        let parts = splitSExprParts(expr)
        guard parts.count >= 3, let head = parts.first else { return nil }
        let ops: Set<String> = ["+", "-", "*", "/", "^", "expt", "||"]
        guard ops.contains(head) else { return nil }
        return buildPrefixNode(head: head, rawArgs: Array(parts.dropFirst()))
    }

    private static func buildPrefixNode(head: String, rawArgs: [String]) -> ScalkMathNode? {
        let lower = head.lowercased()
        let parsedArgs = rawArgs.map { parse($0) }

        switch lower {
        case "/", "÷":
            if parsedArgs.count == 2 {
                return .fraction(numerator: parsedArgs[0], denominator: parsedArgs[1])
            }
        case "^", "expt":
            if parsedArgs.count == 2 {
                return .power(base: parsedArgs[0], exponent: parsedArgs[1])
            }
        case "sqrt":
            if let first = parsedArgs.first {
                return .radical(index: nil, radicand: first)
            }
        case "cbrt":
            if let first = parsedArgs.first {
                return .radical(index: .number("3"), radicand: first)
            }
        case "integrate", "sym-integrate":
            if parsedArgs.count == 3 {
                return .integral(lower: parsedArgs[1], upper: parsedArgs[2], integrand: parsedArgs[0], variable: "x")
            } else if parsedArgs.count >= 4 {
                let varName = rawArgs[1].trimmingCharacters(in: .whitespaces)
                return .integral(lower: parsedArgs[2], upper: parsedArgs[3], integrand: parsedArgs[0], variable: varName.isEmpty ? "x" : varName)
            } else if let first = parsedArgs.first {
                let varName = rawArgs.count >= 2 ? rawArgs[1] : "x"
                return .integral(lower: nil, upper: nil, integrand: first, variable: varName)
            }
        case "deriv", "sym-deriv":
            if let first = parsedArgs.first {
                let varName = rawArgs.count >= 2 && rawArgs[1].allSatisfy(\.isLetter) ? rawArgs[1] : "x"
                return .derivative(variable: varName, body: first)
            }
        case "+", "-", "*", "||", "+-":
            if parsedArgs.count == 1, head == "-" {
                return .unary("−", parsedArgs[0])
            }
            if parsedArgs.count >= 2 {
                let displayOp = head == "*" ? "·" : (head == "-" ? "−" : (head == "+-" ? "±" : head))
                return parsedArgs.dropFirst().reduce(parsedArgs[0]) { acc, next in
                    .binary(displayOp, acc, next)
                }
            }
        case "define", "setq":
            if parsedArgs.count >= 2 {
                return .binary("=", parsedArgs[0], parsedArgs[1])
            }
        default:
            return .call(name: head, args: parsedArgs)
        }
        return nil
    }

    // MARK: - Infix Tokenizer & Recursive-Descent Parser

    private enum Token: Equatable {
        case number(String)
        case ident(String)
        case op(String)
        case lparen
        case rparen
        case lbracket
        case rbracket
        case comma
    }

    private static func tokenize(_ source: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(source)
        let n = chars.count
        var i = 0

        while i < n {
            let ch = chars[i]
            if ch.isWhitespace {
                i += 1
                continue
            }

            // Two-char operators
            if i + 1 < n {
                let pair = String([ch, chars[i + 1]])
                if ["||", "+-", "->", "<=", ">=", "!="].contains(pair) {
                    tokens.append(.op(pair))
                    i += 2
                    continue
                }
            }

            if ch == "(" { tokens.append(.lparen); i += 1; continue }
            if ch == ")" { tokens.append(.rparen); i += 1; continue }
            if ch == "[" { tokens.append(.lbracket); i += 1; continue }
            if ch == "]" { tokens.append(.rbracket); i += 1; continue }
            if ch == "," { tokens.append(.comma); i += 1; continue }

            if ["+", "-", "−", "*", "·", "×", "/", "÷", "^", "=", "≈", "±", "∠", "√", "!", "%", "°", "_", "<", ">", "≤", "≥", "≠", "→"].contains(String(ch)) {
                tokens.append(.op(String(ch)))
                i += 1
                continue
            }

            if ch.isNumber || (ch == "." && i + 1 < n && chars[i + 1].isNumber) {
                let start = i
                var sawDot = ch == "."
                i += 1
                while i < n {
                    let c = chars[i]
                    if c.isNumber || c == "_" {
                        i += 1
                    } else if c == "." && !sawDot {
                        sawDot = true
                        i += 1
                    } else if (c == "e" || c == "E") && i + 1 < n && (chars[i + 1].isNumber || chars[i + 1] == "+" || chars[i + 1] == "-") {
                        i += 1
                        if i < n && (chars[i] == "+" || chars[i] == "-") { i += 1 }
                    } else if (c == "x" || c == "X" || c == "b" || c == "B" || c == "o" || c == "O") && i == start + 1 && chars[start] == "0" {
                        i += 1
                        while i < n && (chars[i].isHexDigit || chars[i] == "_") { i += 1 }
                        break
                    } else {
                        break
                    }
                }
                tokens.append(.number(String(chars[start..<i])))
                continue
            }

            if ch.isLetter || ch == "π" || ch == "θ" || ch == "ω" || ch == "φ" || ch == "τ" || ch == "α" || ch == "β" || ch == "γ" || ch == "δ" || ch == "λ" || ch == "μ" || ch == "σ" || ch == "∞" || ch == "Ω" {
                let start = i
                i += 1
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == ":" || chars[i] == "'" || chars[i] == "\"") {
                    i += 1
                }
                tokens.append(.ident(String(chars[start..<i])))
                continue
            }

            // Fallback single symbol
            tokens.append(.ident(String(ch)))
            i += 1
        }
        return tokens
    }

    private struct InfixParser {
        let tokens: [Token]
        var index: Int = 0

        var current: Token? {
            index < tokens.count ? tokens[index] : nil
        }

        mutating func advance() {
            if index < tokens.count { index += 1 }
        }

        mutating func parseEquation() -> ScalkMathNode {
            var lhs = parseAdditive()
            while let tok = current, case .op(let op) = tok,
                  ["=", "≈", "<", ">", "<=", ">=", "!=", "≤", "≥", "≠", "->", "→"].contains(op) {
                advance()
                let rhs = parseAdditive()
                lhs = .binary(op, lhs, rhs)
            }
            if index < tokens.count {
                // Consume trailing unit/annotations cleanly as sequence
                var seq: [ScalkMathNode] = [lhs]
                var guardCount = 0
                while index < tokens.count && guardCount < 64 {
                    guardCount += 1
                    let prevIndex = index
                    seq.append(parseAdditive())
                    if index == prevIndex { advance() }
                }
                return seq.count == 1 ? seq[0] : .sequence(seq)
            }
            return lhs
        }

        mutating func parseAdditive() -> ScalkMathNode {
            var lhs = parseMultiplicative()
            while let tok = current, case .op(let op) = tok,
                  ["+", "-", "−", "±", "+-", "∠", "||"].contains(op) {
                advance()
                let rhs = parseMultiplicative()
                let displayOp = op == "-" ? "−" : (op == "+-" ? "±" : op)
                lhs = .binary(displayOp, lhs, rhs)
            }
            return lhs
        }

        mutating func parseMultiplicative() -> ScalkMathNode {
            var lhs = parsePower()
            while let tok = current {
                if case .op(let op) = tok, ["*", "·", "×", "/", "÷"].contains(op) {
                    advance()
                    let rhs = parsePower()
                    if op == "/" || op == "÷" {
                        lhs = .fraction(numerator: lhs, denominator: rhs)
                    } else {
                        lhs = .binary(op == "*" ? "·" : op, lhs, rhs)
                    }
                } else {
                    break
                }
            }
            return lhs
        }

        mutating func parsePower() -> ScalkMathNode {
            var base = parseUnary()
            while let tok = current, case .op(let op) = tok, (op == "^" || op == "_") {
                advance()
                let exp = parseUnary()
                if op == "^" {
                    base = .power(base: base, exponent: exp)
                } else {
                    base = .subscripted(base: base, index: exp)
                }
            }
            return base
        }

        mutating func parseUnary() -> ScalkMathNode {
            if let tok = current, case .op(let op) = tok, ["-", "−", "+", "√"].contains(op) {
                advance()
                let operand = parseUnary()
                if op == "√" {
                    return .radical(index: nil, radicand: operand)
                }
                return .unary(op == "-" ? "−" : op, operand)
            }

            var node = parsePrimary()
            // Postfix operators (`!`, `%`, `°`)
            while let tok = current, case .op(let op) = tok, ["!", "%", "°"].contains(op) {
                advance()
                node = .unary(op, node)
            }
            return node
        }

        mutating func parsePrimary() -> ScalkMathNode {
            guard let tok = current else { return .text("") }
            switch tok {
            case .number(let n):
                advance()
                // Implicit imaginary unit or adjacent symbol (`4i`, `2pi`)
                if let next = current, case .ident(let sym) = next, sym == "i" || sym == "pi" || sym == "π" {
                    advance()
                    return .sequence([.number(n), .symbol(sym)])
                }
                return .number(n)

            case .ident(let name):
                advance()
                if current == .lparen {
                    advance() // consume `(`
                    var args: [ScalkMathNode] = []
                    if current != .rparen {
                        args.append(parseEquation())
                        while current == .comma {
                            advance()
                            args.append(parseEquation())
                        }
                    }
                    if current == .rparen { advance() }
                    return specialFunctionCall(name: name, args: args)
                }
                return .symbol(name)

            case .lparen:
                advance()
                let inner = parseEquation()
                if current == .rparen { advance() }
                return .parens(open: "(", close: ")", inner: inner)

            case .lbracket:
                advance()
                var items: [ScalkMathNode] = []
                if current != .rbracket {
                    items.append(parseEquation())
                    while current == .comma {
                        advance()
                        items.append(parseEquation())
                    }
                }
                if current == .rbracket { advance() }
                if items.count == 1 {
                    return .parens(open: "[", close: "]", inner: items[0])
                }
                return .matrix([items])

            case .op(let op):
                advance()
                return .text(op)

            case .rparen, .rbracket, .comma:
                advance()
                return .text("")
            }
        }

        private func specialFunctionCall(name: String, args: [ScalkMathNode]) -> ScalkMathNode {
            let lower = name.lowercased()
            if lower == "sqrt", let first = args.first {
                return .radical(index: nil, radicand: first)
            }
            if lower == "cbrt", let first = args.first {
                return .radical(index: .number("3"), radicand: first)
            }
            if (lower == "integrate" || lower == "sym-integrate") && !args.isEmpty {
                if args.count == 3 {
                    return .integral(lower: args[1], upper: args[2], integrand: args[0], variable: "x")
                } else if args.count >= 4 {
                    let varName: String
                    if case .symbol(let s) = args[1] { varName = s } else { varName = "x" }
                    return .integral(lower: args[2], upper: args[3], integrand: args[0], variable: varName)
                } else {
                    return .integral(lower: nil, upper: nil, integrand: args[0], variable: "x")
                }
            }
            if (lower == "deriv" || lower == "sym-deriv") && !args.isEmpty {
                let varName: String
                if args.count >= 2, case .symbol(let s) = args[1] { varName = s } else { varName = "x" }
                return .derivative(variable: varName, body: args[0])
            }
            return .call(name: name, args: args)
        }
    }
}

// MARK: - Pure-SwiftUI Recursive Textbook Renderer

private struct TypesetMathNodeView: View {
    let node: ScalkMathNode
    let baseSize: CGFloat
    let palette: ScalkPalette
    let accentColor: Color
    let depth: Int

    init(
        node: ScalkMathNode,
        baseSize: CGFloat,
        palette: ScalkPalette,
        accentColor: Color? = nil,
        depth: Int = 0
    ) {
        self.node = node
        self.baseSize = baseSize
        self.palette = palette
        self.accentColor = accentColor ?? palette.fgPrimary
        self.depth = depth
    }

    private func childView(_ child: ScalkMathNode, scale: CGFloat = 1.0, tint: Color? = nil) -> AnyView {
        guard depth < 16 else {
            return AnyView(Text("…").font(.system(size: max(11, baseSize * scale), design: .serif)))
        }
        return AnyView(
            TypesetMathNodeView(
                node: child,
                baseSize: max(10.5, baseSize * scale),
                palette: palette,
                accentColor: tint ?? accentColor,
                depth: depth + 1
            )
        )
    }

    private var serifFont: Font {
        .system(size: baseSize, weight: .regular, design: .serif)
    }

    private var italicSerifFont: Font {
        .system(size: baseSize, weight: .regular, design: .serif).italic()
    }

    var body: some View {
        switch node {
        case .number(let n):
            Text(n)
                .font(serifFont.monospacedDigit())
                .foregroundStyle(accentColor)

        case .symbol(let s):
            let pretty = ScalkMathTypesetter.prettySymbol(s)
            let isVariable = pretty.count == 1 && pretty.first?.isLetter == true
            Text(pretty)
                .font(isVariable ? italicSerifFont : serifFont)
                .foregroundStyle(accentColor)

        case .text(let t):
            Text(t)
                .font(serifFont)
                .foregroundStyle(accentColor)

        case .unary(let op, let inner):
            if op == "!" || op == "%" || op == "°" {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    childView(inner)
                    Text(op)
                        .font(serifFont)
                        .foregroundStyle(accentColor)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(op)
                        .font(serifFont)
                        .foregroundStyle(accentColor)
                    childView(inner)
                }
            }

        case .binary(let op, let lhs, let rhs):
            HStack(alignment: .center, spacing: op == "·" ? 4 : 6) {
                childView(lhs)
                Text(op)
                    .font(serifFont)
                    .foregroundStyle(op == "=" || op == "≈" ? palette.accent : accentColor.opacity(0.9))
                childView(rhs)
            }

        case .fraction(let num, let den):
            VStack(spacing: max(2, baseSize * 0.12)) {
                childView(unwrapParens(num), scale: 0.82)
                    .padding(.horizontal, 4)
                Rectangle()
                    .fill(accentColor.opacity(0.9))
                    .frame(height: max(1.1, baseSize * 0.06))
                childView(unwrapParens(den), scale: 0.82)
                    .padding(.horizontal, 4)
            }
            .fixedSize(horizontal: true, vertical: true)

        case .radical(let idx, let radicand):
            HStack(alignment: .bottom, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    if let idx {
                        childView(unwrapParens(idx), scale: 0.56)
                            .offset(x: 1, y: 0)
                    }
                    RadicalHookShape()
                        .stroke(accentColor, style: StrokeStyle(lineWidth: max(1.25, baseSize * 0.065), lineCap: .round, lineJoin: .round))
                        .frame(width: max(12, baseSize * 0.62))
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(spacing: 2) {
                    Rectangle()
                        .fill(accentColor)
                        .frame(height: max(1.2, baseSize * 0.06))
                    childView(unwrapParens(radicand), scale: 0.94)
                        .padding(.horizontal, 4)
                        .padding(.top, 1)
                }
                .fixedSize(horizontal: true, vertical: true)
            }
            .fixedSize(horizontal: true, vertical: true)

        case .power(let base, let exp):
            HStack(alignment: .top, spacing: 1) {
                childView(base)
                    .padding(.top, baseSize * 0.24)
                childView(unwrapParens(exp), scale: 0.66)
                    .offset(y: -baseSize * 0.06)
            }

        case .subscripted(let base, let idx):
            HStack(alignment: .bottom, spacing: 1) {
                childView(base)
                    .padding(.bottom, baseSize * 0.14)
                childView(unwrapParens(idx), scale: 0.66)
                    .offset(y: baseSize * 0.08)
            }

        case .parens(let open, let close, let inner):
            HStack(alignment: .center, spacing: 2) {
                TallDelimiterView(kind: open == "[" ? .leftBracket : .leftParen, color: accentColor.opacity(0.85))
                childView(inner)
                    .padding(.vertical, 2)
                TallDelimiterView(kind: close == "]" ? .rightBracket : .rightParen, color: accentColor.opacity(0.85))
            }
            .fixedSize(horizontal: true, vertical: true)

        case .call(let name, let args):
            HStack(alignment: .center, spacing: 2) {
                Text(ScalkMathTypesetter.prettySymbol(name))
                    .font(serifFont)
                    .foregroundStyle(palette.tokBuiltin)
                TallDelimiterView(kind: .leftParen, color: accentColor.opacity(0.85))
                HStack(alignment: .center, spacing: 4) {
                    ForEach(Array(args.enumerated()), id: \.offset) { idx, arg in
                        if idx > 0 {
                            Text(",")
                                .font(serifFont)
                                .foregroundStyle(accentColor)
                        }
                        childView(arg)
                    }
                }
                TallDelimiterView(kind: .rightParen, color: accentColor.opacity(0.85))
            }
            .fixedSize(horizontal: true, vertical: true)

        case .matrix(let rows):
            HStack(alignment: .center, spacing: 4) {
                TallDelimiterView(kind: .leftBracket, color: accentColor)
                Grid(horizontalSpacing: 14, verticalSpacing: 8) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                childView(cell, scale: 0.88)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 4)
                TallDelimiterView(kind: .rightBracket, color: accentColor)
            }
            .fixedSize(horizontal: true, vertical: true)

        case .integral(let lower, let upper, let integrand, let variable):
            HStack(alignment: .center, spacing: 5) {
                HStack(alignment: .center, spacing: 2) {
                    Text("∫")
                        .font(.system(size: baseSize * 1.75, weight: .light, design: .serif))
                        .foregroundStyle(palette.accent)
                    if lower != nil || upper != nil {
                        VStack(alignment: .leading, spacing: max(4, baseSize * 0.35)) {
                            if let upper {
                                childView(unwrapParens(upper), scale: 0.62)
                            }
                            if let lower {
                                childView(unwrapParens(lower), scale: 0.62)
                            }
                        }
                    }
                }
                childView(integrand)
                HStack(spacing: 1) {
                    Text("d")
                        .font(serifFont)
                        .foregroundStyle(accentColor)
                    Text(variable)
                        .font(italicSerifFont)
                        .foregroundStyle(accentColor)
                }
            }

        case .derivative(let variable, let body):
            HStack(alignment: .center, spacing: 5) {
                VStack(spacing: 2) {
                    Text("d")
                        .font(.system(size: baseSize * 0.82, design: .serif))
                        .foregroundStyle(palette.accent)
                    Rectangle()
                        .fill(palette.accent)
                        .frame(height: 1.2)
                    HStack(spacing: 0) {
                        Text("d")
                            .font(.system(size: baseSize * 0.82, design: .serif))
                        Text(variable)
                            .font(.system(size: baseSize * 0.82, design: .serif).italic())
                    }
                    .foregroundStyle(palette.accent)
                }
                .fixedSize(horizontal: true, vertical: true)

                TallDelimiterView(kind: .leftParen, color: accentColor.opacity(0.85))
                childView(body)
                TallDelimiterView(kind: .rightParen, color: accentColor.opacity(0.85))
            }
            .fixedSize(horizontal: true, vertical: true)

        case .sequence(let items):
            HStack(alignment: .center, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    childView(item)
                }
            }
        }
    }

    private func unwrapParens(_ node: ScalkMathNode) -> ScalkMathNode {
        if case .parens("(", ")", let inner) = node {
            return inner
        }
        return node
    }
}

private struct RadicalHookShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: w * 0.06, y: h * 0.56))
        path.addLine(to: CGPoint(x: w * 0.28, y: h * 0.48))
        path.addLine(to: CGPoint(x: w * 0.54, y: h * 0.94))
        path.addLine(to: CGPoint(x: w, y: h * 0.03))
        return path
    }
}

private struct TallDelimiterView: View {
    enum Kind {
        case leftParen
        case rightParen
        case leftBracket
        case rightBracket
    }

    let kind: Kind
    let color: Color

    var body: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                switch kind {
                case .leftBracket:
                    path.move(to: CGPoint(x: w * 0.9, y: 1))
                    path.addLine(to: CGPoint(x: w * 0.2, y: 1))
                    path.addLine(to: CGPoint(x: w * 0.2, y: h - 1))
                    path.addLine(to: CGPoint(x: w * 0.9, y: h - 1))
                case .rightBracket:
                    path.move(to: CGPoint(x: w * 0.1, y: 1))
                    path.addLine(to: CGPoint(x: w * 0.8, y: 1))
                    path.addLine(to: CGPoint(x: w * 0.8, y: h - 1))
                    path.addLine(to: CGPoint(x: w * 0.1, y: h - 1))
                case .leftParen:
                    path.move(to: CGPoint(x: w * 0.85, y: 1))
                    path.addQuadCurve(
                        to: CGPoint(x: w * 0.85, y: h - 1),
                        control: CGPoint(x: -w * 0.15, y: h * 0.5)
                    )
                case .rightParen:
                    path.move(to: CGPoint(x: w * 0.15, y: 1))
                    path.addQuadCurve(
                        to: CGPoint(x: w * 0.15, y: h - 1),
                        control: CGPoint(x: w * 1.15, y: h * 0.5)
                    )
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 8)
    }
}

// MARK: - Rendered Equation Export Card

private struct TypesetEquationExportCardView: View {
    let expressionNode: ScalkMathNode
    let resultNode: ScalkMathNode?
    let secondaryNode: ScalkMathNode?
    let relationGlyph: String
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let isHighContrast: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 5) {
                Text(ScalkBranding.glyph)
                    .font(ScalkFonts.font(choice: fontChoice, size: 15, weight: .bold))
                    .foregroundStyle(palette.accent)
                Text("scalk · typeset math")
                    .font(ScalkFonts.font(choice: fontChoice, size: 12, weight: .semibold))
                    .foregroundStyle(palette.fgMuted)
                Spacer(minLength: 0)
            }

            VStack(alignment: .center, spacing: 14) {
                TypesetMathNodeView(
                    node: expressionNode,
                    baseSize: 22,
                    palette: palette,
                    accentColor: palette.fgPrimary
                )

                if let resultNode {
                    HStack(alignment: .center, spacing: 10) {
                        Text(relationGlyph)
                            .font(.system(size: 22, weight: .semibold, design: .serif))
                            .foregroundStyle(palette.accent)
                        TypesetMathNodeView(
                            node: resultNode,
                            baseSize: 25,
                            palette: palette,
                            accentColor: palette.ok
                        )
                    }
                }

                if let secondaryNode {
                    HStack(alignment: .center, spacing: 6) {
                        Text("≈")
                            .font(.system(size: 16, design: .serif))
                            .foregroundStyle(palette.fgMuted)
                        TypesetMathNodeView(
                            node: secondaryNode,
                            baseSize: 17,
                            palette: palette,
                            accentColor: palette.fgMuted
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.bgSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isHighContrast ? palette.borderControl : palette.borderSubtle.opacity(0.65),
                        lineWidth: isHighContrast ? 1.5 : 1
                    )
            )
        }
        .padding(18)
        .frame(minWidth: 360, maxWidth: 420)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(palette.bgCanvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    isHighContrast ? palette.borderControl : palette.borderSubtle.opacity(0.85),
                    lineWidth: isHighContrast ? 1.8 : 1
                )
        )
    }
}

// MARK: - Interactive Typeset Math & LaTeX Inspector Sheet

public struct TypesetMathInspectorSheet: View {
    let entry: TapeEntry
    let palette: ScalkPalette
    let fontChoice: ScalkFontChoice
    let haptics: HapticsEngine
    let onCopyLaTeX: @MainActor (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var selectedFormat: TapeReceiptExportFormat = .png
    @State private var selectedAppearance: TapeReceiptAppearance = .theme
    @State private var includeResultInLaTeX = true
    @State private var pngURL: URL?
    @State private var pdfURL: URL?
    @State private var isRenderingExport = false
    @State private var copiedLaTeX = false
    @State private var copyTask: Task<Void, Never>?

    public init(
        entry: TapeEntry,
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        haptics: HapticsEngine,
        onCopyLaTeX: @escaping @MainActor (String) -> Void
    ) {
        self.entry = entry
        self.palette = palette
        self.fontChoice = fontChoice
        self.haptics = haptics
        self.onCopyLaTeX = onCopyLaTeX
    }

    private var isHighContrastActive: Bool {
        palette.isHighContrast || colorSchemeContrast == .increased
    }

    private var cardPalette: ScalkPalette {
        switch selectedAppearance {
        case .theme:
            return palette
        case .lightPaper:
            return isHighContrastActive ? .highContrastLight : .daylightLight
        }
    }

    private var expressionNode: ScalkMathNode {
        ScalkMathTypesetter.parse(entry.expression)
    }

    private var resultNode: ScalkMathNode? {
        guard let res = entry.result, res.ok else { return nil }
        let trimmed = res.primary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#<fn ") else { return nil }
        return ScalkMathTypesetter.parse(trimmed)
    }

    private var secondaryNode: ScalkMathNode? {
        guard let res = entry.result, res.ok, let sec = res.secondary else { return nil }
        let trimmed = sec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("|"), !trimmed.contains("·") else { return nil }
        return ScalkMathTypesetter.parse(trimmed)
    }

    private var relationGlyph: String {
        (entry.result?.exact == false) ? "≈" : "="
    }

    private var latexString: String {
        if includeResultInLaTeX, entry.result?.ok == true {
            return ScalkMathTypesetter.toLaTeXEquation(expression: entry.expression, result: entry.result)
        }
        return ScalkMathTypesetter.toLaTeX(entry.expression)
    }

    private var activeShareURL: URL? {
        selectedFormat == .png ? pngURL : pdfURL
    }

    private var exportTaskKey: String {
        "\(entry.id.uuidString)|\(selectedFormat.rawValue)|\(selectedAppearance.rawValue)|\(isHighContrastActive ? 1 : 0)"
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Picker("Export Format", selection: $selectedFormat) {
                        ForEach(TapeReceiptExportFormat.allCases) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Paper Style", selection: $selectedAppearance) {
                        ForEach(TapeReceiptAppearance.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 14) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            TypesetEquationExportCardView(
                                expressionNode: expressionNode,
                                resultNode: resultNode,
                                secondaryNode: secondaryNode,
                                relationGlyph: relationGlyph,
                                palette: cardPalette,
                                fontChoice: fontChoice,
                                isHighContrast: isHighContrastActive
                            )
                            .shadow(
                                color: Color.black.opacity(cardPalette.isDark ? 0.32 : 0.12),
                                radius: 12,
                                y: 5
                            )
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }

                        latexPreviewCard
                            .padding(.horizontal, 16)
                    }
                }

                actionBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
            .background(palette.bgChrome.ignoresSafeArea())
            .navigationTitle("Typeset Math & LaTeX")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        haptics.utilityTap()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .task(id: exportTaskKey) {
            await renderExportAsync()
        }
        .onChange(of: selectedFormat) { _, _ in
            haptics.selectionChanged()
        }
        .onChange(of: selectedAppearance) { _, _ in
            haptics.selectionChanged()
            pngURL = nil
            pdfURL = nil
        }
        .onDisappear {
            copyTask?.cancel()
            copyTask = nil
        }
    }

    private var latexPreviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("LaTeX Source", systemImage: "curlybraces")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.fgMuted)

                Spacer(minLength: 8)

                if resultNode != nil {
                    Toggle("Include Answer", isOn: $includeResultInLaTeX)
                        .labelsHidden()
                        .tint(palette.accent)
                        .scaleEffect(0.82)
                    Text("Answer")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.fgMuted)
                }
            }

            Text(latexString)
                .scalkMonoFont(fontChoice, size: 12.5, weight: .medium, relativeTo: .callout)
                .foregroundStyle(palette.tokString)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.bgCanvas)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.65),
                            lineWidth: isHighContrastActive ? 1.4 : 0.9
                        )
                )
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(palette.bgSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isHighContrastActive ? palette.borderControl : palette.borderSubtle.opacity(0.7),
                    lineWidth: isHighContrastActive ? 1.5 : 1
                )
        )
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                copyLaTeXNow()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: copiedLaTeX ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.subheadline.weight(.semibold))
                    Text(copiedLaTeX ? "Copied LaTeX" : "Copy LaTeX")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(copiedLaTeX ? palette.ok : palette.fgPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            copiedLaTeX
                                ? palette.ok.opacity(0.8)
                                : (isHighContrastActive ? palette.borderControl : palette.borderSubtle),
                            lineWidth: isHighContrastActive ? 1.6 : 1
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy LaTeX equation to clipboard")

            if let shareURL = activeShareURL, !isRenderingExport {
                ShareLink(
                    item: shareURL,
                    subject: Text("scalk equation"),
                    preview: SharePreview("scalk equation")
                ) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                        Text(selectedFormat == .png ? "Share PNG" : "Share PDF")
                            .font(.subheadline.weight(.bold))
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(palette.isDark ? palette.bgCanvas : Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(palette.accent)
                    )
                    .overlay {
                        if isHighContrastActive {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(palette.borderControl, lineWidth: 1.5)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share equation as \(selectedFormat.displayName)")
            } else {
                HStack(spacing: 6) {
                    ProgressView()
                    Text("Preparing…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.fgMuted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.bgSurface)
                )
            }
        }
    }

    private func copyLaTeXNow() {
        haptics.evalSuccess()
        onCopyLaTeX(latexString)
        copyTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            copiedLaTeX = true
        }
        copyTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                copiedLaTeX = false
            }
        }
    }

    private func renderExportAsync() async {
        let format = selectedFormat
        if format == .png, pngURL != nil { return }
        if format == .pdf, pdfURL != nil { return }

        isRenderingExport = true
        await Task.yield()
        guard !Task.isCancelled else {
            isRenderingExport = false
            return
        }

        let card = TypesetEquationExportCardView(
            expressionNode: expressionNode,
            resultNode: resultNode,
            secondaryNode: secondaryNode,
            relationGlyph: relationGlyph,
            palette: cardPalette,
            fontChoice: fontChoice,
            isHighContrast: isHighContrastActive
        )
        let renderer = ImageRenderer(content: card)
        renderer.proposedSize = ProposedViewSize(width: 400, height: nil)
        let stamp = Int(Date().timeIntervalSince1970)

        switch format {
        case .png:
            #if canImport(UIKit)
            renderer.scale = 3.0
            if let img = renderer.uiImage, let data = img.pngData() {
                let target = FileManager.default.temporaryDirectory
                    .appendingPathComponent("scalk-equation-\(stamp).png")
                let written = await Task.detached(priority: .userInitiated) { () -> URL? in
                    do {
                        try data.write(to: target, options: .atomic)
                        return target
                    } catch {
                        return nil
                    }
                }.value
                if !Task.isCancelled {
                    pngURL = written
                }
            }
            #endif
        case .pdf:
            let target = FileManager.default.temporaryDirectory
                .appendingPathComponent("scalk-equation-\(stamp).pdf")
            var ok = false
            renderer.render { size, renderInContext in
                guard size.width > 0, size.height > 0 else { return }
                var box = CGRect(origin: .zero, size: size)
                guard let ctx = CGContext(target as CFURL, mediaBox: &box, nil) else { return }
                ctx.beginPDFPage(nil)
                renderInContext(ctx)
                ctx.endPDFPage()
                ctx.closePDF()
                ok = true
            }
            if !Task.isCancelled {
                pdfURL = ok ? target : nil
            }
        }

        isRenderingExport = false
    }
}
