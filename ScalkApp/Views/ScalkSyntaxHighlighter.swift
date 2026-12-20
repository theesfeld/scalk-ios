// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
import os
import SwiftUI

/// Pure-Swift iterative syntax highlighter for `scalk` expressions (prefix, PEMDAS,
/// Lisp S-expressions, equations, unit conversions, and `;` / `#` / `//` comments)
/// with a Swift 6 concurrency-safe bounded cache.
public enum ScalkSyntaxHighlighter: Sendable {
    private struct CacheKey: Hashable, Sendable {
        let source: String
        let bgCanvasHex: String
        let accentHex: String
        let isHighContrast: Bool
        let fontChoice: ScalkFontChoice
        let fontSizeBits: UInt64
        let isCommentLine: Bool
    }

    private struct CacheState: Sendable {
        var entries: [CacheKey: AttributedString] = [:]
        var insertionOrder: [CacheKey] = []
    }

    private static let maxCacheEntries = 512
    private static let cacheLock = OSAllocatedUnfairLock(initialState: CacheState())

    /// Clears the syntax highlighting cache (useful for memory pressure or tests).
    public static func clearCache() {
        cacheLock.withLock { state in
            state.entries.removeAll(keepingCapacity: false)
            state.insertionOrder.removeAll(keepingCapacity: false)
        }
    }

    private static let keywords: Set<String> = [
        "defun", "define", "defunit", "setq", "set!", "lambda", "fn", "let", "let*",
        "if", "cond", "when", "unless", "and", "or", "not", "begin", "progn",
        "quote", "eval", "doc", "apropos", "env", "reset!",
    ]

    private static let builtins: Set<String> = [
        "cv", "conv", "convert", "u", "qty", "to", "mag", "si", "si-base", "rel-err",
        "sin", "cos", "tan", "asin", "acos", "atan", "atan2",
        "sinh", "cosh", "tanh", "asinh", "acosh", "atanh",
        "sqrt", "cbrt", "expt", "exp", "ln", "log", "log10", "log2",
        "abs", "sign", "floor", "ceil", "round", "trunc", "frac",
        "min", "max", "clamp", "mod", "rem", "quot",
        "gcd", "lcm", "fact", "factorial", "fib", "prime?", "factor", "nCr", "nPr", "ncr", "npr",
        "sum", "prod", "mean", "median", "var", "variance", "stdev", "linreg", "pmt",
        "det", "inv", "rref", "eig", "svd", "rank", "lu", "qr", "chol",
        "solve", "solve-eq", "solve-linear", "solve-quad", "poly-roots",
        "transpose", "trace", "dot", "cross", "norm", "mat*",
        "deriv", "integrate", "newton", "root", "sym-deriv", "sym-integrate", "simplify", "expand", "taylor",
        "fft", "ifft", "ode-table", "date-diff", "today",
        "element", "molar-mass", "formula-counts",
        "subtotal", "table", "pct-change", "pct-diff",
        "e12", "e24", "e96", "r-pair", "colebrook",
        "dew-point", "wet-bulb", "air-enthalpy",
        "u8", "i8", "u16", "i16", "u32", "i32", "u64", "i64",
        "bswap", "popcnt", "clz", "xor", "par", "||",
        "ans", "pi", "tau", "e", "phi", "i", "inf",
    ]

    private static let knownUnits: Set<String> = [
        "m", "km", "cm", "mm", "um", "nm", "in", "ft", "yd", "mi", "nmi", "au", "ly", "pc",
        "s", "ms", "us", "ns", "min", "h", "hr", "d", "day", "wk", "yr",
        "g", "kg", "mg", "ug", "lb", "lbm", "oz", "t", "ton", "amu",
        "fpm", "cfm", "gpm", "mph", "kph", "kn", "kt", "rpm",
        "N", "kN", "lbf", "J", "kJ", "MJ", "Wh", "kWh", "MWh", "BTU", "btu", "cal", "kcal", "eV", "keV", "MeV",
        "W", "kW", "MW", "GW", "mW", "hp",
        "Pa", "kPa", "MPa", "GPa", "bar", "mbar", "psi", "atm", "torr", "mmHg", "inH2O", "inHg",
        "K", "degC", "degF", "degR", "C", "F",
        "Hz", "kHz", "MHz", "GHz", "rad", "deg",
        "V", "mV", "kV", "A", "mA", "uA", "Ohm", "kOhm", "MOhm", "F", "uF", "nF", "pF", "H", "mH", "uH",
        "L", "mL", "gal", "qt", "pt", "floz", "bbl", "mol", "mmol", "acre", "ha", "cup",
        "USD", "EUR", "GBP", "JPY", "CAD", "CHF", "AUD", "NZD", "CNY", "HKD",
        "SGD", "SEK", "NOK", "DKK", "MXN", "BRL", "INR", "KRW", "PLN", "CZK",
        "ZAR", "TRY", "ILS", "AED", "SAR", "THB", "TWD", "PHP", "IDR", "MYR",
    ]

    private static let operators: Set<Character> = [
        "+", "-", "*", "/", "^", "=", "<", ">", "!", "×", "÷", "−", "∠", "±", "%", "&", "|", "~",
    ]

    /// Produces a syntax-highlighted `AttributedString` matching the active `ScalkPalette`,
    /// backed by a bounded Swift 6 concurrency-safe cache.
    public static func highlight(
        _ source: String,
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        fontSize: CGFloat,
        isCommentLine: Bool = false
    ) -> AttributedString {
        guard !source.isEmpty else { return AttributedString("") }

        let key = CacheKey(
            source: source,
            bgCanvasHex: palette.bgCanvasHex,
            accentHex: palette.accentHex,
            isHighContrast: palette.isHighContrast,
            fontChoice: fontChoice,
            fontSizeBits: Double(fontSize).bitPattern,
            isCommentLine: isCommentLine
        )

        if let cached = cacheLock.withLock({ $0.entries[key] }) {
            return cached
        }

        let computed = computeHighlight(
            source,
            palette: palette,
            fontChoice: fontChoice,
            fontSize: fontSize,
            isCommentLine: isCommentLine
        )

        cacheLock.withLock { state in
            if state.entries[key] == nil {
                if state.entries.count >= maxCacheEntries {
                    let evictCount = max(1, maxCacheEntries / 4)
                    let drop = state.insertionOrder.prefix(evictCount)
                    for oldKey in drop {
                        state.entries.removeValue(forKey: oldKey)
                    }
                    state.insertionOrder.removeFirst(min(evictCount, state.insertionOrder.count))
                }
                state.entries[key] = computed
                state.insertionOrder.append(key)
            }
        }

        return computed
    }

    /// Highlights the ENTIRE live input `text` in a single pass (preserving continuous
    /// rainbow-parenthesis nesting depth across the caret) and slices the resulting
    /// `AttributedString` cleanly at `cursorOffset` without polluting the tape row cache.
    public static func highlightSplitAtCursor(
        _ text: String,
        cursorOffset: Int,
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        fontSize: CGFloat
    ) -> (prefix: AttributedString, suffix: AttributedString) {
        guard !text.isEmpty else { return (AttributedString(), AttributedString()) }

        let full = computeHighlight(
            text,
            palette: palette,
            fontChoice: fontChoice,
            fontSize: fontSize,
            isCommentLine: false
        )

        let totalChars = full.characters.count
        let clamped = min(max(cursorOffset, 0), totalChars)
        if clamped == 0 {
            return (AttributedString(), full)
        }
        if clamped >= totalChars {
            return (full, AttributedString())
        }

        let splitIndex = full.characters.index(full.characters.startIndex, offsetBy: clamped)
        let prefix = AttributedString(full[..<splitIndex])
        let suffix = AttributedString(full[splitIndex...])
        return (prefix, suffix)
    }

    private static func computeHighlight(
        _ source: String,
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        fontSize: CGFloat,
        isCommentLine: Bool
    ) -> AttributedString {
        let trimmed = source.trimmingCharacters(in: .whitespaces)
        if isCommentLine || isFullLineComment(trimmed) {
            var attr = AttributedString(source)
            attr.foregroundColor = palette.tokComment
            attr.font = ScalkFonts.font(choice: fontChoice, size: fontSize, weight: .regular, italic: true)
            return attr
        }

        var result = AttributedString()
        let chars = Array(source)
        let count = chars.count
        var idx = 0
        var parenDepth = 0
        var expectUnitAfterCv = false
        var unitSlotCountdown = 0

        let baseFont = ScalkFonts.font(choice: fontChoice, size: fontSize, weight: .regular)
        let boldFont = ScalkFonts.font(choice: fontChoice, size: fontSize, weight: .semibold)
        let italicFont = ScalkFonts.font(choice: fontChoice, size: fontSize, weight: .regular, italic: true)

        while idx < count {
            let ch = chars[idx]

            // Trailing comments: `;`, `#` (when not `#x`/`#b`/`#o`/`#t`/`#f`), or `//`
            if ch == ";" ||
                (ch == "/" && idx + 1 < count && chars[idx + 1] == "/") ||
                (ch == "#" && (idx + 1 >= count || !["x", "X", "b", "B", "o", "O", "t", "f", "("].contains(String(chars[idx + 1])))) {
                let tail = String(chars[idx..<count])
                var seg = AttributedString(tail)
                seg.foregroundColor = palette.tokComment
                seg.font = italicFont
                result.append(seg)
                break
            }

            // Whitespace
            if ch.isWhitespace {
                let start = idx
                while idx < count && chars[idx].isWhitespace {
                    idx += 1
                }
                var seg = AttributedString(String(chars[start..<idx]))
                seg.foregroundColor = palette.fgPrimary
                seg.font = baseFont
                result.append(seg)
                continue
            }

            // Feet/inch unit suffixes immediately following a digit (e.g. `3' 7 3/8"`)
            if (ch == "'" || ch == "\"") && idx > 0 && chars[idx - 1].isNumber {
                var seg = AttributedString(String(ch))
                seg.foregroundColor = palette.tokUnit
                seg.font = boldFont
                result.append(seg)
                idx += 1
                continue
            }

            // String literal
            if ch == "\"" {
                let start = idx
                idx += 1
                while idx < count {
                    if chars[idx] == "\\" && idx + 1 < count {
                        idx += 2
                        continue
                    }
                    if chars[idx] == "\"" {
                        idx += 1
                        break
                    }
                    idx += 1
                }
                var seg = AttributedString(String(chars[start..<idx]))
                seg.foregroundColor = palette.tokString
                seg.font = baseFont
                result.append(seg)
                continue
            }

            // Rainbow parentheses / brackets
            if ch == "(" || ch == "[" {
                let color = palette.parens.isEmpty ? palette.accent : palette.parens[parenDepth % palette.parens.count]
                parenDepth += 1
                var seg = AttributedString(String(ch))
                seg.foregroundColor = color
                seg.font = boldFont
                result.append(seg)
                idx += 1
                continue
            }

            if ch == ")" || ch == "]" {
                parenDepth = max(0, parenDepth - 1)
                let color = palette.parens.isEmpty ? palette.accent : palette.parens[parenDepth % palette.parens.count]
                var seg = AttributedString(String(ch))
                seg.foregroundColor = color
                seg.font = boldFont
                result.append(seg)
                idx += 1
                continue
            }

            // Numbers (including 0xFF, #xFF, decimals, fractions like 3/4, scientific 1e-6)
            if ch.isNumber ||
                (ch == "." && idx + 1 < count && chars[idx + 1].isNumber) ||
                (ch == "#" && idx + 1 < count && ["x", "X", "b", "B", "o", "O"].contains(String(chars[idx + 1]))) {
                let start = idx
                if ch == "#" {
                    idx += 2
                }
                while idx < count {
                    let c = chars[idx]
                    if c.isNumber || c == "." || c == "_" || c == "x" || c == "X" || c == "b" || c == "B" || c == "o" || c == "O" {
                        idx += 1
                    } else if (c == "e" || c == "E") && idx + 1 < count {
                        idx += 1
                        if idx < count && (chars[idx] == "+" || chars[idx] == "-") {
                            idx += 1
                        }
                    } else if c.isHexDigit && start + 1 < idx && (chars[start + 1] == "x" || chars[start + 1] == "X") {
                        idx += 1
                    } else {
                        break
                    }
                }
                var seg = AttributedString(String(chars[start..<idx]))
                seg.foregroundColor = palette.tokNumber
                seg.font = baseFont
                result.append(seg)
                if expectUnitAfterCv {
                    unitSlotCountdown = 2
                    expectUnitAfterCv = false
                }
                continue
            }

            // Two-character operators (`||`, `<<`, `>>`, `+-`, `->`)
            if idx + 1 < count {
                let nextCh = chars[idx + 1]
                if (ch == "|" && nextCh == "|")
                    || (ch == "<" && nextCh == "<")
                    || (ch == ">" && nextCh == ">")
                    || (ch == "+" && nextCh == "-")
                    || (ch == "-" && nextCh == ">") {
                    var seg = AttributedString(String([ch, nextCh]))
                    seg.foregroundColor = palette.tokBuiltin
                    seg.font = boldFont
                    result.append(seg)
                    idx += 2
                    continue
                }
            }

            // Single-character operators
            if operators.contains(ch) && (
                ch == "%" || ch == "~" || ch == "±" ||
                idx + 1 >= count ||
                chars[idx + 1].isWhitespace ||
                chars[idx + 1] == "(" ||
                chars[idx + 1] == "[" ||
                chars[idx + 1] == ")" ||
                chars[idx + 1] == "]" ||
                chars[idx + 1] == "," ||
                chars[idx + 1].isNumber
            ) {
                var seg = AttributedString(String(ch))
                seg.foregroundColor = palette.tokBuiltin
                seg.font = boldFont
                result.append(seg)
                idx += 1
                continue
            }

            // Identifiers, symbols, units, phys:* constants, compound units like m/s or ft^2
            let start = idx
            while idx < count {
                let c = chars[idx]
                if c.isWhitespace || c == "(" || c == ")" || c == "[" || c == "]" || c == "\"" || c == ";" || c == "," {
                    break
                }
                // Stop before standalone infix operator unless part of compound unit/identifier (like m/s, sym-deriv, phys:c)
                if (c == "+" || c == "=" || c == "<" || c == ">") && idx > start {
                    break
                }
                idx += 1
            }

            if idx == start {
                var seg = AttributedString(String(ch))
                seg.foregroundColor = palette.fgMuted
                seg.font = baseFont
                result.append(seg)
                idx += 1
                continue
            }

            let token = String(chars[start..<idx])
            var seg = AttributedString(token)
            let lower = token.lowercased()

            if keywords.contains(lower) {
                seg.foregroundColor = palette.tokKeyword
                seg.font = boldFont
            } else if token.hasPrefix("phys:") || token.hasPrefix("math:") {
                seg.foregroundColor = palette.tokUnit
                seg.font = boldFont
            } else if lower == "cv" || lower == "conv" || lower == "convert" || lower == "u" || lower == "to" {
                seg.foregroundColor = palette.tokBuiltin
                seg.font = boldFont
                expectUnitAfterCv = true
            } else if builtins.contains(token) || builtins.contains(lower) {
                seg.foregroundColor = palette.tokBuiltin
                seg.font = boldFont
            } else if unitSlotCountdown > 0 || isUnitLike(token) {
                seg.foregroundColor = palette.tokUnit
                seg.font = baseFont
                if unitSlotCountdown > 0 {
                    unitSlotCountdown -= 1
                }
            } else if token == "#t" || token == "#f" {
                seg.foregroundColor = palette.tokKeyword
                seg.font = boldFont
            } else {
                seg.foregroundColor = palette.fgPrimary
                seg.font = baseFont
            }

            result.append(seg)
        }

        return result
    }

    public static func isFullLineComment(_ trimmed: String) -> Bool {
        trimmed.hasPrefix(";") || trimmed.hasPrefix("#") || trimmed.hasPrefix("//")
    }

    /// Returns whisper-faint rainbow-matched ghost closing delimiters (`)` / `]`) for any currently
    /// unclosed opening delimiters in `source`, or `nil` when all delimiters are balanced.
    public static func unclosedClosingDelimiters(
        for source: String,
        palette: ScalkPalette,
        fontChoice: ScalkFontChoice,
        fontSize: CGFloat,
        opacity: Double = 0.28
    ) -> AttributedString? {
        guard !source.isEmpty else { return nil }
        let chars = Array(source)
        let count = chars.count
        var stack: [(closer: Character, depth: Int)] = []
        var parenDepth = 0
        var inString = false
        var escaped = false

        var idx = 0
        while idx < count {
            let ch = chars[idx]
            if escaped {
                escaped = false
                idx += 1
                continue
            }
            if ch == "\\" && inString {
                escaped = true
                idx += 1
                continue
            }
            if ch == "\"" {
                if !inString && idx > 0 && chars[idx - 1].isNumber {
                    idx += 1
                    continue
                }
                inString.toggle()
                idx += 1
                continue
            }
            if !inString {
                if ch == ";" ||
                    (ch == "/" && idx + 1 < count && chars[idx + 1] == "/") ||
                    (ch == "#" && (idx + 1 >= count || !["x", "X", "b", "B", "o", "O", "t", "f", "("].contains(String(chars[idx + 1])))) {
                    break
                }
                if ch == "(" {
                    stack.append((")", parenDepth))
                    parenDepth += 1
                } else if ch == "[" {
                    stack.append(("]", parenDepth))
                    parenDepth += 1
                } else if ch == ")" || ch == "]" {
                    if let top = stack.last, top.closer == ch {
                        stack.removeLast()
                    }
                    parenDepth = max(0, parenDepth - 1)
                }
            }
            idx += 1
        }

        guard !stack.isEmpty else { return nil }
        let boldFont = ScalkFonts.font(choice: fontChoice, size: fontSize, weight: .semibold)
        var ghost = AttributedString()
        for item in stack.reversed() {
            let baseColor = palette.parens.isEmpty ? palette.accent : palette.parens[item.depth % palette.parens.count]
            var seg = AttributedString(String(item.closer))
            seg.foregroundColor = baseColor.opacity(opacity)
            seg.font = boldFont
            ghost.append(seg)
        }
        return ghost
    }

    private static func isUnitLike(_ token: String) -> Bool {
        if knownUnits.contains(token) { return true }
        if token.contains("/") || token.contains("^") || token.contains("°") || token.contains("·") {
            let parts = token.split { $0 == "/" || $0 == "^" || $0 == "·" || $0 == "*" }
            if let first = parts.first, knownUnits.contains(String(first)) {
                return true
            }
        }
        return false
    }
}
