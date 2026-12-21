#![forbid(unsafe_code)]

//! Iterative S-expression parser with bare-line prefix (`* 5 6`), PEMDAS algebraic
//! infix (`(2 + 3) * 4`, `2 + 3 * 4`), and headless Emacs structural buffer helpers.

use crate::engine::lexer::{TokKind, Token, tokenize};
use crate::engine::limits::MAX_AST_DEPTH;
use crate::engine::span::{Diagnostic, EvalResult, Span};

#[derive(Debug, Clone, PartialEq)]
pub enum ExprKind {
    Bool(bool),
    Num(String),
    Str(String),
    Sym(String),
    List(Vec<Expr>),
    DottedList(Vec<Expr>, Box<Expr>),
    EvalVec(Vec<Expr>),
    LitVec(Vec<Expr>),
    Quote(Box<Expr>),
    Quasiquote(Box<Expr>),
    Unquote(Box<Expr>),
    UnquoteSplice(Box<Expr>),
}

#[derive(Debug, Clone, PartialEq)]
pub struct Expr {
    pub kind: ExprKind,
    pub span: Span,
}

impl Expr {
    pub const fn new(kind: ExprKind, span: Span) -> Self {
        Self { kind, span }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum ContainerKind {
    Paren,
    Bracket,
    LitVec,
    MathCall { name: String, name_span: Span },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PrefixWrap {
    Quote,
    Quasiquote,
    Unquote,
    UnquoteSplice,
}

struct OpenContainer {
    kind: ContainerKind,
    open_span: Span,
    items: Vec<Expr>,
    arg_groups: Vec<Vec<Expr>>,
    dot_pos: Option<usize>,
    pending_prefixes: Vec<(PrefixWrap, Span)>,
    in_quasiquote: bool,
}

/// Parse all top-level forms in `src` iteratively (zero recursion).
/// Supports:
/// - Classic Lisp S-expressions: `(* 5 6)`, `(defun f (x) (* x x))`
/// - Bare one-off prefix lines: `* 5 6` -> `(* 5 6)`, `conv 100 fpm m/s`
/// - PEMDAS algebraic expressions: `2 + 3 * 4`, `(2 + 3) * 4`, `2*x + 1`, `x^2`, `10-5`
/// - Implicit multiplication: `2pi`, `3x`, `2(3+4)`, `(2+3)(4+5)`
/// - Equation functions & calls: `f(x) = x^2 + 2*x + 1`, `hyp(a, b) = sqrt(a^2 + b^2)`, `f(5)`, `x = 10`
/// - Ergonomic auto-closing of unbalanced `(` / `[` at end of input.
pub fn parse_program(src: &str) -> EvalResult<Vec<Expr>> {
    let tokens = tokenize(src, false)?;
    parse_program_with_tokens(&tokens)
}

/// Parse all top-level forms from an already-tokenized slice (avoids double lexing in buffer eval).
pub fn parse_program_with_tokens(tokens: &[Token]) -> EvalResult<Vec<Expr>> {
    let raw_forms = parse_tokens_raw(tokens, true, true, false)?;
    Ok(group_top_level_lines(&raw_forms, false))
}

/// Tolerant parser for live as-you-type preview: auto-closes unbalanced parens/brackets
/// and ignores dangling trailing binary operators (e.g. `2 + `, `sin(3 +`).
pub fn parse_preview_program(src: &str) -> EvalResult<Vec<Expr>> {
    let tokens = tokenize(src, false)?;
    let raw_forms = parse_tokens_raw(&tokens, true, true, true)?;
    Ok(group_top_level_lines(&raw_forms, true))
}

/// Parse strictly as Lisp S-expressions without bare-line implicit wrapping (used for built-in prelude).
pub fn parse_strict_lisp(src: &str) -> EvalResult<Vec<Expr>> {
    let tokens = tokenize(src, false)?;
    parse_tokens_raw(&tokens, false, false, false)
}

fn is_math_call_ident(name: &str) -> bool {
    let Some(first) = name.chars().next() else {
        return false;
    };
    (first.is_alphabetic() || first == '_') && !name.starts_with("phys:")
}

fn parse_tokens_raw(
    tokens: &[Token],
    allow_math_syntax: bool,
    auto_close: bool,
    tolerant_preview: bool,
) -> EvalResult<Vec<Expr>> {
    let mut stack: Vec<OpenContainer> = Vec::new();
    let mut top: Vec<Expr> = Vec::new();
    let mut pending_prefixes: Vec<(PrefixWrap, Span)> = Vec::new();
    let mut last_span: Option<Span> = None;

    for tok in tokens {
        if !matches!(
            tok.kind,
            TokKind::Comment | TokKind::CommentHeading | TokKind::ResultComment | TokKind::ErrorComment
        ) {
            last_span = Some(tok.span);
        }
        match &tok.kind {
            TokKind::LParen | TokKind::LBracket | TokKind::VecStart => {
                if stack.len() >= MAX_AST_DEPTH {
                    return Err(Diagnostic::depth_limit(tok.span, MAX_AST_DEPTH));
                }
                // Detect adjacent math call syntax `f(x)` / `hyp(a, b)` or `2sin(x)` (zero whitespace before `(`)
                let math_call_head = if allow_math_syntax
                    && tok.kind == TokKind::LParen
                    && pending_prefixes.is_empty()
                {
                    let target_items = stack.last_mut().map_or(&mut top, |f| &mut f.items);
                    let adj_kind = target_items.last().and_then(|prev| {
                        if prev.span.end() != tok.span.off {
                            return None;
                        }
                        match &prev.kind {
                            ExprKind::Sym(s) if is_math_call_ident(s) => Some(0u8),
                            ExprKind::Num(s)
                                if split_num_ident_suffix(s)
                                    .is_some_and(|(_, id)| is_math_call_ident(id)) =>
                            {
                                Some(1u8)
                            }
                            _ => None,
                        }
                    });
                    match adj_kind {
                        Some(0) => {
                            let prev = target_items.pop().unwrap();
                            if let ExprKind::Sym(name) = prev.kind {
                                Some((name, prev.span))
                            } else {
                                None
                            }
                        }
                        Some(1) => {
                            let prev = target_items.pop().unwrap();
                            if let ExprKind::Num(raw) = prev.kind
                                && let Some((num_part, id_part)) = split_num_ident_suffix(&raw)
                            {
                                let split_len = num_part.len().min(prev.span.len);
                                let num_span = Span::new(
                                    prev.span.off,
                                    split_len,
                                    prev.span.line,
                                    prev.span.col,
                                );
                                let id_span = Span::new(
                                    prev.span.off + split_len,
                                    prev.span.len.saturating_sub(split_len),
                                    prev.span.line,
                                    prev.span.col + split_len as u32,
                                );
                                target_items.push(Expr::new(
                                    ExprKind::Num(num_part.to_string()),
                                    num_span,
                                ));
                                Some((id_part.to_string(), id_span))
                            } else {
                                None
                            }
                        }
                        _ => None,
                    }
                } else {
                    None
                };

                let (kind, open_span) = if let Some((name, name_span)) = math_call_head {
                    (ContainerKind::MathCall { name, name_span }, name_span)
                } else {
                    let k = match tok.kind {
                        TokKind::LParen => ContainerKind::Paren,
                        TokKind::LBracket => ContainerKind::Bracket,
                        _ => ContainerKind::LitVec,
                    };
                    (k, tok.span)
                };
                let saved = std::mem::take(&mut pending_prefixes);
                let parent_qq = stack.last().is_some_and(|f| f.in_quasiquote);
                let this_qq = parent_qq
                    || saved.iter().any(|(w, _)| matches!(w, PrefixWrap::Quasiquote));
                stack.push(OpenContainer {
                    kind,
                    open_span,
                    items: Vec::new(),
                    arg_groups: Vec::new(),
                    dot_pos: None,
                    pending_prefixes: saved,
                    in_quasiquote: this_qq,
                });
            }
            TokKind::RParen | TokKind::RBracket => {
                if !pending_prefixes.is_empty() {
                    if tolerant_preview {
                        pending_prefixes.clear();
                    } else {
                        let (_, sp) = pending_prefixes[0];
                        return Err(Diagnostic::syntax(sp, "Dangling quote/unquote before closing delimiter"));
                    }
                }
                let Some(frame) = stack.pop() else {
                    let ch = if tok.kind == TokKind::RParen { ')' } else { ']' };
                    return Err(Diagnostic::syntax(
                        tok.span,
                        format!("Unexpected closing '{ch}' with no matching opener"),
                    ));
                };
                let expected_rparen = matches!(
                    frame.kind,
                    ContainerKind::Paren | ContainerKind::LitVec | ContainerKind::MathCall { .. }
                );
                let got_rparen = tok.kind == TokKind::RParen;
                if expected_rparen != got_rparen {
                    let open_ch = match frame.kind {
                        ContainerKind::Paren | ContainerKind::MathCall { .. } => "(",
                        ContainerKind::Bracket => "[",
                        ContainerKind::LitVec => "#(",
                    };
                    let close_ch = if got_rparen { ")" } else { "]" };
                    return Err(Diagnostic::syntax(
                        tok.span,
                        format!(
                            "Mismatched delimiter: opened with '{open_ch}' at line {}, col {} but closed with '{close_ch}'",
                            frame.open_span.line, frame.open_span.col
                        ),
                    )
                    .with_secondary(frame.open_span));
                }
                let full_span = Span::new(
                    frame.open_span.off,
                    tok.span.end().saturating_sub(frame.open_span.off),
                    frame.open_span.line,
                    frame.open_span.col,
                );
                let can_math = allow_math_syntax && frame.pending_prefixes.is_empty();
                let mut expr = build_container_expr(
                    frame.kind,
                    frame.items,
                    frame.arg_groups,
                    frame.dot_pos,
                    full_span,
                    can_math,
                    tolerant_preview,
                )?;
                expr = apply_prefixes(expr, frame.pending_prefixes);
                push_expr(&mut stack, &mut top, expr)?;
            }
            TokKind::Dot => {
                if !pending_prefixes.is_empty() {
                    return Err(Diagnostic::syntax(tok.span, "Unexpected '.' after quote/unquote"));
                }
                let Some(frame) = stack.last_mut() else {
                    return Err(Diagnostic::syntax(tok.span, "Unexpected '.' outside a list"));
                };
                if frame.kind != ContainerKind::Paren || frame.items.is_empty() || frame.dot_pos.is_some() {
                    return Err(Diagnostic::syntax(tok.span, "Misplaced '.' in dotted pair"));
                }
                frame.dot_pos = Some(frame.items.len());
            }
            TokKind::Quote => pending_prefixes.push((PrefixWrap::Quote, tok.span)),
            TokKind::Quasiquote => pending_prefixes.push((PrefixWrap::Quasiquote, tok.span)),
            TokKind::Unquote => {
                // Inside math call `f(a, b)` or math vector `[x + y = 10, 2*x - y = 5]` (outside quasiquote),
                // `,` separates elements/arguments instead of Lisp unquote!
                if let Some(frame) = stack.last_mut()
                    && pending_prefixes.is_empty()
                    && !frame.in_quasiquote
                    && (matches!(frame.kind, ContainerKind::MathCall { .. })
                        || (allow_math_syntax && frame.kind == ContainerKind::Bracket))
                {
                    let grp = std::mem::take(&mut frame.items);
                    frame.arg_groups.push(grp);
                } else {
                    pending_prefixes.push((PrefixWrap::Unquote, tok.span));
                }
            }
            TokKind::UnquoteSplice => pending_prefixes.push((PrefixWrap::UnquoteSplice, tok.span)),
            TokKind::Bool(b) => {
                let expr = apply_prefixes(Expr::new(ExprKind::Bool(*b), tok.span), std::mem::take(&mut pending_prefixes));
                push_expr(&mut stack, &mut top, expr)?;
            }
            TokKind::Num(s) => {
                let expr = apply_prefixes(Expr::new(ExprKind::Num(s.clone()), tok.span), std::mem::take(&mut pending_prefixes));
                push_expr(&mut stack, &mut top, expr)?;
            }
            TokKind::Str(s) => {
                let expr = apply_prefixes(Expr::new(ExprKind::Str(s.clone()), tok.span), std::mem::take(&mut pending_prefixes));
                push_expr(&mut stack, &mut top, expr)?;
            }
            TokKind::Sym(s) => {
                let expr = apply_prefixes(Expr::new(ExprKind::Sym(s.clone()), tok.span), std::mem::take(&mut pending_prefixes));
                push_expr(&mut stack, &mut top, expr)?;
            }
            TokKind::Comment | TokKind::CommentHeading | TokKind::ResultComment | TokKind::ErrorComment => {}
        }
    }

    if !pending_prefixes.is_empty() {
        if tolerant_preview {
            pending_prefixes.clear();
        } else {
            let (_, sp) = pending_prefixes[0];
            return Err(Diagnostic::syntax(sp, "Dangling quote/unquote at end of input"));
        }
    }

    if !stack.is_empty() {
        if !auto_close {
            let unclosed = stack.pop().unwrap();
            let open_ch = match unclosed.kind {
                ContainerKind::Paren | ContainerKind::MathCall { .. } => "(",
                ContainerKind::Bracket => "[",
                ContainerKind::LitVec => "#(",
            };
            return Err(Diagnostic::syntax(
                unclosed.open_span,
                format!(
                    "Unclosed '{open_ch}' opened at line {}, col {}",
                    unclosed.open_span.line, unclosed.open_span.col
                ),
            ));
        }
        // Ergonomic auto-close for unbalanced `(` / `[` on eval & preview
        let end_off = last_span.map_or(0, Span::end);
        while let Some(frame) = stack.pop() {
            // In preview mode, ignore a dangling empty `(` right after a binary op like `2 + (`
            if tolerant_preview
                && frame.kind == ContainerKind::Paren
                && frame.items.is_empty()
                && frame.pending_prefixes.is_empty()
            {
                let parent_items = stack.last().map_or(&top, |p| &p.items);
                let after_op = parent_items.last().is_some_and(|e| {
                    matches!(&e.kind, ExprKind::Sym(s) if infix_prec(s).is_some())
                });
                if after_op {
                    continue;
                }
            }
            let full_span = Span::new(
                frame.open_span.off,
                end_off.max(frame.open_span.end()).saturating_sub(frame.open_span.off),
                frame.open_span.line,
                frame.open_span.col,
            );
            let can_math = allow_math_syntax && frame.pending_prefixes.is_empty();
            let mut expr = build_container_expr(
                frame.kind,
                frame.items,
                frame.arg_groups,
                frame.dot_pos,
                full_span,
                can_math,
                tolerant_preview,
            )?;
            expr = apply_prefixes(expr, frame.pending_prefixes);
            push_expr(&mut stack, &mut top, expr)?;
        }
    }

    Ok(top)
}

fn push_expr(stack: &mut [OpenContainer], top: &mut Vec<Expr>, expr: Expr) -> EvalResult<()> {
    if let Some(frame) = stack.last_mut() {
        if let Some(dot_idx) = frame.dot_pos
            && frame.items.len() > dot_idx
        {
            return Err(Diagnostic::syntax(
                expr.span,
                "Expected exactly one expression after '.' in dotted pair",
            ));
        }
        frame.items.push(expr);
    } else {
        top.push(expr);
    }
    Ok(())
}

fn apply_prefixes(mut expr: Expr, mut prefixes: Vec<(PrefixWrap, Span)>) -> Expr {
    while let Some((wrap, pspan)) = prefixes.pop() {
        let span = Span::new(
            pspan.off,
            expr.span.end().saturating_sub(pspan.off),
            pspan.line,
            pspan.col,
        );
        let kind = match wrap {
            PrefixWrap::Quote => ExprKind::Quote(Box::new(expr)),
            PrefixWrap::Quasiquote => ExprKind::Quasiquote(Box::new(expr)),
            PrefixWrap::Unquote => ExprKind::Unquote(Box::new(expr)),
            PrefixWrap::UnquoteSplice => ExprKind::UnquoteSplice(Box::new(expr)),
        };
        expr = Expr::new(kind, span);
    }
    expr
}

fn build_container_expr(
    kind: ContainerKind,
    mut items: Vec<Expr>,
    mut arg_groups: Vec<Vec<Expr>>,
    dot_pos: Option<usize>,
    span: Span,
    allow_math_syntax: bool,
    tolerant_preview: bool,
) -> EvalResult<Expr> {
    match kind {
        ContainerKind::Bracket => {
            if arg_groups.is_empty() {
                Ok(Expr::new(ExprKind::EvalVec(items), span))
            } else {
                arg_groups.push(items);
                let mut finalized = Vec::with_capacity(arg_groups.len());
                for grp in arg_groups {
                    if grp.is_empty() {
                        continue;
                    }
                    let g_span = Span::new(
                        grp[0].span.off,
                        grp[grp.len() - 1].span.end().saturating_sub(grp[0].span.off),
                        grp[0].span.line,
                        grp[0].span.col,
                    );
                    finalized.push(finalize_math_expr_slice(&grp, g_span, tolerant_preview));
                }
                Ok(Expr::new(ExprKind::EvalVec(finalized), span))
            }
        }
        ContainerKind::LitVec => Ok(Expr::new(ExprKind::LitVec(items), span)),
        ContainerKind::MathCall { name, name_span } => {
            let mut call = Vec::new();
            call.push(Expr::new(ExprKind::Sym(name), name_span));
            if arg_groups.is_empty() {
                // No commas: `f()`, `f(5)`, `f(x + 1)`, `f(x^2 + 1)`, or space-separated `hyp(a b)`
                if !items.is_empty() {
                    let expanded = expand_math_sequence(&items, tolerant_preview);
                    if expanded.len() == 1 {
                        call.push(expanded[0].clone());
                    } else if is_algebraic_infix(&expanded)
                        && let Some(converted) = shunting_yard_infix(&expanded, span)
                    {
                        call.push(converted);
                    } else {
                        call.extend(expanded);
                    }
                }
            } else {
                // Comma-separated arguments: `hyp(3, 4)`, `integrate(f, 0, 1)`, `f(x + 1, y * 2)`
                arg_groups.push(items);
                for grp in arg_groups {
                    if grp.is_empty() {
                        continue;
                    }
                    let g_span = Span::new(
                        grp[0].span.off,
                        grp[grp.len() - 1].span.end().saturating_sub(grp[0].span.off),
                        grp[0].span.line,
                        grp[0].span.col,
                    );
                    call.push(finalize_math_expr_slice(&grp, g_span, tolerant_preview));
                }
            }
            Ok(Expr::new(ExprKind::List(call), span))
        }
        ContainerKind::Paren => {
            if let Some(dot_idx) = dot_pos {
                if items.len() != dot_idx + 1 {
                    return Err(Diagnostic::syntax(span, "Expected one tail expression after '.'"));
                }
                let tail = items.pop().unwrap();
                return Ok(Expr::new(ExprKind::DottedList(items, Box::new(tail)), span));
            }
            // Check for inline unit conversion (`5ft + 18in -> cm`), algebraic PEMDAS grouping, etc.
            if allow_math_syntax && !starts_with_unit_or_lisp_form(&items) {
                if let Some(conv_expr) = try_parse_inline_conversion(&items, span, tolerant_preview) {
                    return Ok(conv_expr);
                }
                let expanded = expand_math_sequence(&items, tolerant_preview);
                if expanded.len() == 1 && (items.len() > 1 || expanded[0] != items[0]) {
                    return Ok(expanded.into_iter().next().unwrap());
                }
                if is_algebraic_infix(&expanded)
                    && let Some(converted) = shunting_yard_infix(&expanded, span)
                {
                    return Ok(converted);
                }
                // Preserve Lisp prefix forms like `(+ 2 3)` and `(f x)` while still expanding
                // compact math arguments like `(+ 2pi 1)` or `(+ 10-5 2)`.
                if items.len() >= 2 && matches!(items[0].kind, ExprKind::Sym(_)) {
                    let rewritten = expand_lisp_call_args(&items, tolerant_preview);
                    return Ok(Expr::new(ExprKind::List(rewritten), span));
                }
            }
            // Unwrap single-number math grouping `(5)` -> `5`
            if items.len() == 1 && matches!(items[0].kind, ExprKind::Num(_)) {
                return Ok(items.pop().unwrap());
            }
            Ok(Expr::new(ExprKind::List(items), span))
        }
    }
}

fn starts_with_unit_or_lisp_form(items: &[Expr]) -> bool {
    let Some(Expr { kind: ExprKind::Sym(s), .. }) = items.first() else {
        return false;
    };
    matches!(
        s.as_str(),
        "u" | "qty" | "to" | "convert" | "conv" | "cv" | "mag" | "defunit" | "quote" | "defun"
        | "define" | "lambda" | "fn" | "λ" | "let" | "let*" | "setq" | "set!" | "undef"
        | "reset!" | "cond" | "if" | "when" | "unless" | "begin" | "progn" | "and" | "or"
        | "doc" | "apropos" | "const-info" | "element" | "env"
        | "__num-suffix" | "__num-unit-or-math" | "__duration"
        | "__pct" | "__add_pct" | "__sub_pct" | "__unc_pct"
    )
}

/// Group bare top-level forms on the same line:
/// - `f(x) = x^2 + 2*x + 1` -> `(defun f (x) (+ (+ (expt x 2) (* 2 x)) 1))`
/// - `x = 5 + 3` -> `(define x (+ 5 3))`
/// - `* 5 6` -> `(* 5 6)` (operator first, no outer parens needed!)
/// - `conv 100 fpm m/s` -> `(conv 100 fpm m/s)`
/// - `2 + 3 * 4` -> `(+ 2 (* 3 4))` (PEMDAS!)
/// - `(2 + 3) * 4` -> `(* (+ 2 3) 4)` (PEMDAS!)
/// - `2(3+4)` / `(2+3)(4+5)` / `2pi` / `10-5` -> implicit multiplication & compact subtraction!
/// - `(* 5 6)` stays `(* 5 6)` untouched.
fn group_top_level_lines(forms: &[Expr], tolerant_preview: bool) -> Vec<Expr> {
    let mut out = Vec::with_capacity(forms.len());
    let mut idx = 0;

    while idx < forms.len() {
        let start_line = forms[idx].span.line;
        // Collect contiguous top-level forms that start on the same line
        let mut end = idx + 1;
        while end < forms.len() && forms[end].span.line == start_line {
            end += 1;
        }
        let slice = &forms[idx..end];
        let count = slice.len();
        let first = &slice[0];
        let last = &slice[count - 1];
        let line_span = Span::new(
            first.span.off,
            last.span.end().saturating_sub(first.span.off),
            first.span.line,
            first.span.col,
        );

        if count == 1 {
            // Also support compact single-token algebraic lines like `2^10`, `2*3+4`, `pi/2`, `10-5`, `2pi`
            let expanded = expand_math_sequence(slice, tolerant_preview);
            if expanded.len() >= 3
                && is_algebraic_infix(&expanded)
                && let Some(expr) = shunting_yard_infix(&expanded, line_span)
            {
                out.push(expr);
            } else if expanded.len() == 1 {
                out.push(expanded.into_iter().next().unwrap());
            } else {
                out.push(first.clone());
            }
        } else if let Some(def_expr) = try_parse_equation_def(slice, line_span, tolerant_preview) {
            out.push(def_expr);
        } else if starts_with_unit_or_lisp_form(slice) {
            out.push(Expr::new(ExprKind::List(slice.to_vec()), line_span));
        } else if let Some(conv_expr) = try_parse_inline_conversion(slice, line_span, tolerant_preview) {
            out.push(conv_expr);
        } else {
            let expanded = expand_math_sequence(slice, tolerant_preview);
            if expanded.len() == 1 {
                out.push(expanded.into_iter().next().unwrap());
            } else if is_algebraic_infix(&expanded) {
                if let Some(expr) = shunting_yard_infix(&expanded, line_span) {
                    out.push(expr);
                } else {
                    out.extend_from_slice(slice);
                }
            } else if should_wrap_bare_prefix(slice) {
                let rewritten = expand_lisp_call_args(slice, tolerant_preview);
                out.push(Expr::new(ExprKind::List(rewritten), line_span));
            } else {
                // Multiple independent parenthesized forms on one line: `(* 2 3) (+ 4 5)`
                out.extend_from_slice(slice);
            }
        }
        idx = end;
    }
    out
}

/// Detect algebraic equation definitions on a top-level line:
/// - `f(x) = x^2 + 2*x + 1` -> `(defun f (x) (+ (+ (expt x 2) (* 2 x)) 1))`
/// - `hyp(a, b) = sqrt(a^2 + b^2)` -> `(defun hyp (a b) (sqrt (+ (expt a 2) (expt b 2))))`
/// - `r = 5` -> `(define r 5)`
fn try_parse_equation_def(
    slice: &[Expr],
    line_span: Span,
    tolerant_preview: bool,
) -> Option<Expr> {
    if slice.len() < 3 {
        return None;
    }
    let ExprKind::Sym(eq_sym) = &slice[1].kind else {
        return None;
    };
    if eq_sym != "=" && eq_sym != ":=" {
        return None;
    }
    let rhs = &slice[2..];
    let rhs_span = Span::new(
        rhs[0].span.off,
        rhs[rhs.len() - 1].span.end().saturating_sub(rhs[0].span.off),
        rhs[0].span.line,
        rhs[0].span.col,
    );
    let body = finalize_math_expr_slice(rhs, rhs_span, tolerant_preview);

    // Case 1: Function equation `f(x, y) = rhs`
    if let ExprKind::List(lhs_items) = &slice[0].kind
        && !lhs_items.is_empty()
        && let ExprKind::Sym(fname) = &lhs_items[0].kind
        && is_math_call_ident(fname)
        && lhs_items[1..].iter().all(|p| matches!(&p.kind, ExprKind::Sym(ps) if is_math_call_ident(ps)))
    {
        let params_list = Expr::new(ExprKind::List(lhs_items[1..].to_vec()), slice[0].span);
        return Some(Expr::new(
            ExprKind::List(vec![
                Expr::new(ExprKind::Sym("defun".to_string()), slice[0].span),
                lhs_items[0].clone(),
                params_list,
                body,
            ]),
            line_span,
        ));
    }

    // Case 2: Variable equation `r = 5` / `v = 2 * pi * r`
    if let ExprKind::Sym(vname) = &slice[0].kind
        && is_math_call_ident(vname)
    {
        return Some(Expr::new(
            ExprKind::List(vec![
                Expr::new(ExprKind::Sym("define".to_string()), slice[0].span),
                slice[0].clone(),
                body,
            ]),
            line_span,
        ));
    }

    None
}

/// Convert an expression slice (from an equation RHS or a `f(arg1, arg2)` argument) into a single `Expr`,
/// supporting compact PEMDAS (`x^2 + 2*x + 1`), spaced PEMDAS (`2 + 3 * 4`), implicit multiplication,
/// and bare prefix (`* x x`).
fn finalize_math_expr_slice(items: &[Expr], span: Span, tolerant_preview: bool) -> Expr {
    if items.is_empty() {
        return Expr::new(ExprKind::List(Vec::new()), span);
    }
    if starts_with_unit_or_lisp_form(items) {
        return if items.len() == 1 {
            items[0].clone()
        } else {
            Expr::new(ExprKind::List(items.to_vec()), span)
        };
    }
    if let Some(conv_expr) = try_parse_inline_conversion(items, span, tolerant_preview) {
        return conv_expr;
    }
    let expanded = expand_math_sequence(items, tolerant_preview);
    if expanded.len() == 1 {
        return expanded[0].clone();
    }
    if is_algebraic_infix(&expanded)
        && let Some(expr) = shunting_yard_infix(&expanded, span)
    {
        return expr;
    }
    Expr::new(ExprKind::List(expand_lisp_call_args(items, tolerant_preview)), span)
}

/// Detect inline unit conversion arrows (`5ft + 18in -> cm`, `120V * 12.5A -> kW`,
/// `60mph -> m/s`, `30mpg -> L/100km`, `5ft -> in -> cm`) while keeping the RHS unit
/// expression intact (never algebraically splitting `m/s` or `L/100km`).
fn try_parse_inline_conversion(
    items: &[Expr],
    full_span: Span,
    tolerant_preview: bool,
) -> Option<Expr> {
    if items.len() < 2 || starts_with_unit_or_lisp_form(items) {
        return None;
    }
    let arrow_idx = items
        .iter()
        .rposition(|e| matches!(&e.kind, ExprKind::Sym(s) if s == "->"))?;
    if arrow_idx == 0 {
        return None;
    }
    let lhs_slice = &items[..arrow_idx];
    let lhs_span = Span::new(
        lhs_slice[0].span.off,
        lhs_slice[lhs_slice.len() - 1]
            .span
            .end()
            .saturating_sub(lhs_slice[0].span.off),
        lhs_slice[0].span.line,
        lhs_slice[0].span.col,
    );
    let lhs = finalize_math_expr_slice(lhs_slice, lhs_span, tolerant_preview);
    let rhs_slice = &items[arrow_idx + 1..];
    if rhs_slice.is_empty() {
        return tolerant_preview.then_some(lhs);
    }
    let rhs_expr = if rhs_slice.len() == 1 {
        rhs_slice[0].clone()
    } else {
        let mut joined = String::new();
        let mut all_atom = true;
        for part in rhs_slice {
            match &part.kind {
                ExprKind::Sym(s) | ExprKind::Num(s) | ExprKind::Str(s) => joined.push_str(s),
                _ => {
                    all_atom = false;
                    break;
                }
            }
        }
        let rhs_span = Span::new(
            rhs_slice[0].span.off,
            rhs_slice[rhs_slice.len() - 1]
                .span
                .end()
                .saturating_sub(rhs_slice[0].span.off),
            rhs_slice[0].span.line,
            rhs_slice[0].span.col,
        );
        if all_atom {
            Expr::new(ExprKind::Str(joined), rhs_span)
        } else {
            finalize_math_expr_slice(rhs_slice, rhs_span, tolerant_preview)
        }
    };
    let to_span = items[arrow_idx].span;
    Some(Expr::new(
        ExprKind::List(vec![Expr::new(ExprKind::Sym("to".to_string()), to_span), lhs, rhs_expr]),
        full_span,
    ))
}

/// Expand compact math arguments inside a prefix Lisp call (e.g. `(+ 2pi 1)`, `(+ 10-5 2)`,
/// `(+ 2(3+4) 1)`) without disturbing normal Lisp prefix calls like `(f x)` or `(+ 2 3)`.
fn expand_lisp_call_args(items: &[Expr], tolerant_preview: bool) -> Vec<Expr> {
    if items.len() < 2 {
        return items.to_vec();
    }
    let mut out = Vec::with_capacity(items.len());
    out.push(items[0].clone());
    let mut i = 1;
    while i < items.len() {
        // Check for adjacent value group starting at `i` (e.g. `2(3+4)`, `(2+3)(4+5)`, `√9`)
        let mut j = i + 1;
        while j < items.len() && is_adjacent_math_pair(&items[j - 1], &items[j]) {
            j += 1;
        }
        let group = &items[i..j];
        let g_span = Span::new(
            group[0].span.off,
            group[group.len() - 1].span.end().saturating_sub(group[0].span.off),
            group[0].span.line,
            group[0].span.col,
        );
        let expanded = expand_math_sequence(group, tolerant_preview);
        if expanded.len() == 1 {
            out.push(expanded.into_iter().next().unwrap());
        } else if is_algebraic_infix(&expanded)
            && let Some(expr) = shunting_yard_infix(&expanded, g_span)
        {
            out.push(expr);
        } else {
            out.extend_from_slice(group);
        }
        i = j;
    }
    out
}

fn is_adjacent_math_pair(prev: &Expr, next: &Expr) -> bool {
    if prev.span.end() != next.span.off {
        return false;
    }
    if is_unicode_sqrt_sym(prev) && is_value_expr(next) {
        return true;
    }
    if is_phasor_op_expr(prev) && is_value_expr(next) {
        return true;
    }
    if is_value_expr(prev) && is_phasor_op_expr(next) {
        return true;
    }
    can_implicit_mul(prev, next)
}

fn is_phasor_op_expr(e: &Expr) -> bool {
    matches!(&e.kind, ExprKind::Sym(s) if s == "∠" || s == "@")
}

fn is_unicode_sqrt_sym(e: &Expr) -> bool {
    matches!(&e.kind, ExprKind::Sym(s) if s == "sqrt" && e.span.len == 3)
}

fn is_bitnot_sym(e: &Expr) -> bool {
    matches!(&e.kind, ExprKind::Sym(s) if s == "~")
}

fn is_pure_int_literal(s: &str) -> bool {
    let body = s.strip_prefix('-').or_else(|| s.strip_prefix('+')).unwrap_or(s);
    !body.is_empty() && body.bytes().all(|b| b.is_ascii_digit())
}

fn is_unsigned_rational_literal(s: &str) -> bool {
    let Some((num, den)) = s.split_once('/') else {
        return false;
    };
    !num.is_empty()
        && !den.is_empty()
        && num.bytes().all(|b| b.is_ascii_digit())
        && den.bytes().all(|b| b.is_ascii_digit())
}

fn make_unit_attach_expr(val_expr: Expr, unit_sym: &str, span: Span) -> Expr {
    Expr::new(
        ExprKind::List(vec![
            Expr::new(ExprKind::Sym("u".to_string()), span),
            val_expr,
            Expr::new(ExprKind::Sym(unit_sym.to_string()), span),
        ]),
        span,
    )
}

fn is_unit_attach_of(e: &Expr, unit_sym: &str) -> bool {
    matches!(
        &e.kind,
        ExprKind::List(xs)
            if xs.len() == 3
                && matches!(&xs[0].kind, ExprKind::Sym(h) if h == "u")
                && matches!(&xs[2].kind, ExprKind::Sym(u) if u == unit_sym)
    )
}

fn unit_attach_is_negative(e: &Expr) -> bool {
    let ExprKind::List(xs) = &e.kind else {
        return false;
    };
    if xs.len() != 3 {
        return false;
    }
    match &xs[1].kind {
        ExprKind::Num(s) => s.starts_with('-'),
        ExprKind::List(inner) if inner.len() == 3 && matches!(&inner[0].kind, ExprKind::Sym(op) if op == "-") => {
            matches!(&inner[1].kind, ExprKind::Num(s) if s.starts_with('-'))
        }
        _ => false,
    }
}

fn is_infix_op_expr(e: &Expr) -> bool {
    matches!(&e.kind, ExprKind::Sym(s) if infix_prec(s).is_some())
}

fn is_value_expr(e: &Expr) -> bool {
    !is_infix_op_expr(e)
        && !is_bitnot_sym(e)
        && !matches!(&e.kind, ExprKind::Sym(s) if s == "'" || s == "\"")
        && matches!(
            e.kind,
            ExprKind::Num(_) | ExprKind::Sym(_) | ExprKind::List(_) | ExprKind::EvalVec(_)
        )
}

/// True when two immediately adjacent (`prev.span.end() == next.span.off`) expressions
/// represent implicit multiplication: `2(3+4)`, `(2+3)(4+5)`, `(2+3)x`, `(2+3)2`, `2sin(x)`, `2√9`.
/// Never triggers when whitespace separates items (so `(f x)` and `(+ 2 3)` stay untouched!).
fn can_implicit_mul(prev: &Expr, next: &Expr) -> bool {
    if prev.span.end() != next.span.off
        || is_infix_op_expr(prev)
        || is_infix_op_expr(next)
        || is_bitnot_sym(prev)
        || is_bitnot_sym(next)
        || matches!(&prev.kind, ExprKind::Sym(s) if s == "'" || s == "\"")
        || matches!(&next.kind, ExprKind::Sym(s) if s == "'" || s == "\"")
    {
        return false;
    }
    matches!(
        (&prev.kind, &next.kind),
        (ExprKind::Num(_), ExprKind::List(_) | ExprKind::Sym(_))
            | (ExprKind::List(_), ExprKind::List(_) | ExprKind::Num(_) | ExprKind::Sym(_))
    )
}

/// Full algebraic expansion pipeline for an expression sequence:
/// 1. Collapses mixed numbers (`2 1/2`, `7 3/8`), feet-inches (`3' 7 3/8"`), and spaced `<num> <unit>`.
/// 2. Splits compact algebraic atoms (`x^2`, `2*x`, `10-5`, `2pi`, `3x`, `15%`, `1<<4`, `10k||10k`).
/// 3. Collapses postfix `%` after parenthesized exprs, unary `√`, and unary `~`.
/// 4. Inserts implicit `*` between immediately adjacent expressions (`2(3+4)`, `(2+3)(4+5)`).
/// 5. In preview mode, strips dangling trailing binary operators (`2 + `, `sin(3 +`).
fn expand_math_sequence(items: &[Expr], tolerant_preview: bool) -> Vec<Expr> {
    let mut flat = Vec::with_capacity(items.len());
    let mut idx = 0;
    while idx < items.len() {
        // 1. Mixed number (`2 1/2`, `-2 1/2`, `7 3/8`) — ONLY at start, after binary infix op (idx>=2), or after foot mark `'`
        let can_start_mixed = idx == 0
            || (idx >= 2 && is_infix_op_expr(&items[idx - 1]))
            || matches!(&items[idx - 1].kind, ExprKind::Sym(s) if s == "'");
        if can_start_mixed
            && idx + 1 < items.len()
            && let ExprKind::Num(ref whole_s) = items[idx].kind
            && is_pure_int_literal(whole_s)
            && let ExprKind::Num(ref frac_s) = items[idx + 1].kind
            && is_unsigned_rational_literal(frac_s)
        {
            let mixed_sp = Span::new(
                items[idx].span.off,
                items[idx + 1].span.end().saturating_sub(items[idx].span.off),
                items[idx].span.line,
                items[idx].span.col,
            );
            let op_sym = if whole_s.starts_with('-') { "-" } else { "+" };
            let mixed_expr = Expr::new(
                ExprKind::List(vec![
                    Expr::new(ExprKind::Sym(op_sym.to_string()), mixed_sp),
                    items[idx].clone(),
                    items[idx + 1].clone(),
                ]),
                mixed_sp,
            );
            // Check immediately following foot/inch mark (`7 3/8"`, `3 1/2'`)
            if idx + 2 < items.len()
                && let ExprKind::Sym(ref mark) = items[idx + 2].kind
                && (mark == "'" || mark == "\"")
                && items[idx + 1].span.end() == items[idx + 2].span.off
            {
                let full_sp = Span::new(
                    items[idx].span.off,
                    items[idx + 2].span.end().saturating_sub(items[idx].span.off),
                    items[idx].span.line,
                    items[idx].span.col,
                );
                let unit_sym = if mark == "'" { "ft" } else { "in" };
                flat.push(make_unit_attach_expr(mixed_expr, unit_sym, full_sp));
                idx += 3;
                continue;
            }
            // Check immediately following spaced unit (`2 1/2 cup * 1.5`)
            if idx + 2 < items.len()
                && let ExprKind::Sym(ref u_raw) = items[idx + 2].kind
                && infix_prec(u_raw).is_none()
                && u_raw != "->"
                && u_raw != ":="
                && !u_raw.starts_with('@')
                && crate::engine::units::is_valid_unit_str(u_raw)
            {
                let full_sp = Span::new(
                    items[idx].span.off,
                    items[idx + 2].span.end().saturating_sub(items[idx].span.off),
                    items[idx].span.line,
                    items[idx].span.col,
                );
                flat.push(Expr::new(
                    ExprKind::List(vec![
                        Expr::new(ExprKind::Sym("u".to_string()), full_sp),
                        mixed_expr,
                        Expr::new(ExprKind::Str(u_raw.clone()), items[idx + 2].span),
                    ]),
                    full_sp,
                ));
                idx += 3;
                continue;
            }
            flat.push(mixed_expr);
            idx += 2;
            continue;
        }

        // 2. Foot/inch mark directly following a numeric literal (`3'`, `7"`, `3/8"`, `5.5'`)
        if idx + 1 < items.len()
            && matches!(items[idx].kind, ExprKind::Num(_))
            && let ExprKind::Sym(ref mark) = items[idx + 1].kind
            && (mark == "'" || mark == "\"")
            && items[idx].span.end() == items[idx + 1].span.off
        {
            let full_sp = Span::new(
                items[idx].span.off,
                items[idx + 1].span.end().saturating_sub(items[idx].span.off),
                items[idx].span.line,
                items[idx].span.col,
            );
            let unit_sym = if mark == "'" { "ft" } else { "in" };
            flat.push(make_unit_attach_expr(items[idx].clone(), unit_sym, full_sp));
            idx += 2;
            continue;
        }

        // 3. Support spaced `<num> <unit>` literals (e.g. `-40 degF`, `24000 BTU/h`, `100 USD`, `5 ft + 18 in -> cm`)
        // while letting user variables shadow units and never touching infix operators.
        if idx + 1 < items.len()
            && let ExprKind::Num(ref num_s) = items[idx].kind
            && !should_split_compact_math(num_s)
            && let ExprKind::Sym(ref u_raw) = items[idx + 1].kind
            && infix_prec(u_raw).is_none()
            && u_raw != "->"
            && u_raw != ":="
            && u_raw != "'"
            && u_raw != "\""
            && !u_raw.starts_with('@')
            && crate::engine::units::is_valid_unit_str(u_raw)
        {
            let sp = Span::new(
                items[idx].span.off,
                items[idx + 1].span.end().saturating_sub(items[idx].span.off),
                items[idx].span.line,
                items[idx].span.col,
            );
            if u_raw.contains('/') || u_raw.contains('^') || u_raw.contains('*') {
                flat.push(Expr::new(
                    ExprKind::List(vec![
                        Expr::new(ExprKind::Sym("u".to_string()), sp),
                        items[idx].clone(),
                        Expr::new(ExprKind::Str(u_raw.clone()), items[idx + 1].span),
                    ]),
                    sp,
                ));
            } else {
                flat.push(Expr::new(
                    ExprKind::List(vec![
                        Expr::new(ExprKind::Sym("__num-suffix".to_string()), sp),
                        items[idx].clone(),
                        items[idx + 1].clone(),
                    ]),
                    sp,
                ));
            }
            idx += 2;
            continue;
        }
        let item = &items[idx];
        match &item.kind {
            ExprKind::Sym(s) | ExprKind::Num(s) if should_split_compact_math(s) => {
                split_compact_math_atom(s, item.span, &mut flat);
            }
            _ => flat.push(item.clone()),
        }
        idx += 1;
    }

    // Combine adjacent feet + inches literals (`3' 7 3/8"` -> `(+ (u 3 ft) (u (+ 7 3/8) in))`)
    let mut ft_in_merged: Vec<Expr> = Vec::with_capacity(flat.len());
    let mut fi = 0;
    while fi < flat.len() {
        if fi + 1 < flat.len()
            && is_unit_attach_of(&flat[fi], "ft")
            && is_unit_attach_of(&flat[fi + 1], "in")
        {
            let sp = Span::new(
                flat[fi].span.off,
                flat[fi + 1].span.end().saturating_sub(flat[fi].span.off),
                flat[fi].span.line,
                flat[fi].span.col,
            );
            let op = if unit_attach_is_negative(&flat[fi]) { "-" } else { "+" };
            ft_in_merged.push(Expr::new(
                ExprKind::List(vec![
                    Expr::new(ExprKind::Sym(op.to_string()), sp),
                    flat[fi].clone(),
                    flat[fi + 1].clone(),
                ]),
                sp,
            ));
            fi += 2;
        } else {
            ft_in_merged.push(flat[fi].clone());
            fi += 1;
        }
    }

    // Collapse postfix `%` right after a value expression (e.g. `(10 + 5)%`, `15 %` at end or before `of`/op)
    // while keeping spaced binary modulo (`10 % 3`) completely intact!
    let mut pct_folded: Vec<Expr> = Vec::with_capacity(ft_in_merged.len());
    let mut pi = 0;
    while pi < ft_in_merged.len() {
        if let Some(prev) = pct_folded.last()
            && matches!(&ft_in_merged[pi].kind, ExprKind::Sym(s) if s == "%")
            && is_value_expr(prev)
        {
            let next_is_val = ft_in_merged
                .get(pi + 1)
                .is_some_and(|nx| is_value_expr(nx) || is_bitnot_sym(nx) || is_unicode_sqrt_sym(nx));
            let adjacent_group =
                prev.span.end() == ft_in_merged[pi].span.off && matches!(prev.kind, ExprKind::List(_));
            if !next_is_val || adjacent_group {
                let lhs = pct_folded.pop().unwrap();
                let sp = Span::new(
                    lhs.span.off,
                    ft_in_merged[pi].span.end().saturating_sub(lhs.span.off),
                    lhs.span.line,
                    lhs.span.col,
                );
                pct_folded.push(Expr::new(
                    ExprKind::List(vec![Expr::new(ExprKind::Sym("__pct".to_string()), sp), lhs]),
                    sp,
                ));
                pi += 1;
                continue;
            }
        }
        pct_folded.push(ft_in_merged[pi].clone());
        pi += 1;
    }

    // Collapse unary Unicode `√` (adjacent) and unary bitwise NOT `~` right-to-left:
    // `√9` -> `(sqrt 9)`, `~0x0F` -> `(bit-not 0x0F)`, `~ 0x0F` -> `(bit-not 0x0F)`
    let mut collapsed: Vec<Expr> = Vec::with_capacity(pct_folded.len());
    for (rev_idx, item) in pct_folded.iter().enumerate().rev() {
        if is_unicode_sqrt_sym(item)
            && let Some(arg) = collapsed.last()
            && item.span.end() == arg.span.off
            && is_value_expr(arg)
        {
            let arg = collapsed.pop().unwrap();
            let sp = Span::new(
                item.span.off,
                arg.span.end().saturating_sub(item.span.off),
                item.span.line,
                item.span.col,
            );
            collapsed.push(Expr::new(ExprKind::List(vec![item.clone(), arg]), sp));
        } else if is_bitnot_sym(item)
            && let Some(arg) = collapsed.last()
            && is_value_expr(arg)
            && (rev_idx == 0
                || is_infix_op_expr(&pct_folded[rev_idx - 1])
                || is_bitnot_sym(&pct_folded[rev_idx - 1])
                || item.span.end() == arg.span.off)
        {
            let arg = collapsed.pop().unwrap();
            let sp = Span::new(
                item.span.off,
                arg.span.end().saturating_sub(item.span.off),
                item.span.line,
                item.span.col,
            );
            collapsed.push(Expr::new(
                ExprKind::List(vec![Expr::new(ExprKind::Sym("bit-not".to_string()), item.span), arg]),
                sp,
            ));
        } else {
            collapsed.push(item.clone());
        }
    }
    collapsed.reverse();

    // Insert implicit `*` between immediately adjacent expressions (`2(3+4)`, `(2+3)(4+5)`, `2√9`)
    let mut out: Vec<Expr> = Vec::with_capacity(collapsed.len());
    for item in collapsed {
        if let Some(prev) = out.last()
            && can_implicit_mul(prev, &item)
        {
            let mul_span = Span::new(item.span.off, 0, item.span.line, item.span.col);
            out.push(Expr::new(ExprKind::Sym("*".to_string()), mul_span));
        }
        out.push(item);
    }

    // In tolerant preview mode, strip dangling trailing binary operators (e.g. `2 + `, `5 * `)
    if tolerant_preview {
        let is_hof_head = matches!(out.first().map(|e| &e.kind), Some(ExprKind::Sym(s)) if is_hof_symbol(s));
        if !is_hof_head {
            while out.len() >= 2
                && matches!(
                    out.last().map(|e| &e.kind),
                    Some(ExprKind::Sym(s)) if infix_prec(s).is_some() || s == "=" || s == ":="
                )
            {
                out.pop();
            }
        }
    }

    out
}

/// Split a leading numeric literal glued directly to an identifier (e.g. `2pi` -> `("2", "pi")`,
/// `3x` -> `("3", "x")`, `2.5π` -> `("2.5", "π")`, `2e` -> `("2", "e")`), while returning `None`
/// for pure numbers, radix literals (`0xff`), scientific notation (`1e-5`), and complex literals (`3i`).
fn split_num_ident_suffix(s: &str) -> Option<(&str, &str)> {
    if s.len() < 2 || s.starts_with('#') || s.starts_with("phys:") {
        return None;
    }
    let bytes = s.as_bytes();
    let mut pos = 0;
    if bytes[0] == b'+' || bytes[0] == b'-' {
        pos = 1;
        if pos >= bytes.len() {
            return None;
        }
    }
    // Never split radix literals: `0x...`, `0b...`, `0o...`
    if pos + 1 < bytes.len()
        && bytes[pos] == b'0'
        && matches!(bytes[pos + 1], b'x' | b'X' | b'b' | b'B' | b'o' | b'O')
    {
        return None;
    }
    let mut has_digit = false;
    while pos < bytes.len() && (bytes[pos].is_ascii_digit() || bytes[pos] == b'_') {
        if bytes[pos].is_ascii_digit() {
            has_digit = true;
        }
        pos += 1;
    }
    if pos < bytes.len() && bytes[pos] == b'.' {
        pos += 1;
        while pos < bytes.len() && (bytes[pos].is_ascii_digit() || bytes[pos] == b'_') {
            if bytes[pos].is_ascii_digit() {
                has_digit = true;
            }
            pos += 1;
        }
    }
    if !has_digit {
        return None;
    }
    // Optional scientific exponent (`e5`, `E-5`, `e+10`), ONLY when digits follow!
    if pos < bytes.len() && matches!(bytes[pos], b'e' | b'E') {
        let mut exp_pos = pos + 1;
        if exp_pos < bytes.len() && matches!(bytes[exp_pos], b'+' | b'-') {
            exp_pos += 1;
        }
        let exp_digits_start = exp_pos;
        while exp_pos < bytes.len() && bytes[exp_pos].is_ascii_digit() {
            exp_pos += 1;
        }
        if exp_pos > exp_digits_start {
            pos = exp_pos;
        }
    }
    if pos >= bytes.len() {
        return None;
    }
    let num_part = &s[..pos];
    let rest = &s[pos..];
    // Preserve imaginary unit literals (`3i`, `2.5i`)
    if rest == "i" {
        return None;
    }
    let first_ch = rest.chars().next()?;
    if first_ch.is_alphabetic() || first_ch == '_' || first_ch == '°' {
        Some((num_part, rest))
    } else {
        None
    }
}

/// Parse a compound duration literal such as `2h30m`, `1h15m30s`, `15m30s`, `1d12h`, `-2h30m`
/// into an internal `(__duration sign num1 unit1 num2 unit2 ...)` AST node.
/// Requires >= 2 contiguous time components in strictly descending unit order (`wk > d > h > m/min > s > ms`).
fn try_parse_compound_duration(s: &str, span: Span) -> Option<Expr> {
    if s.len() < 4 || s.starts_with('#') || s.starts_with('@') {
        return None;
    }
    let (sign, body) = if let Some(r) = s.strip_prefix('-') {
        ("-1", r)
    } else if let Some(r) = s.strip_prefix('+') {
        ("1", r)
    } else {
        ("1", s)
    };
    let bytes = body.as_bytes();
    if bytes.is_empty() || !bytes[0].is_ascii_digit() {
        return None;
    }
    // Reject radix prefixes (`0x`, `0b`, `0o`)
    if bytes.len() >= 2 && bytes[0] == b'0' && matches!(bytes[1], b'x' | b'X' | b'b' | b'B' | b'o' | b'O') {
        return None;
    }
    let mut pos = 0usize;
    let mut prev_rank: u8 = u8::MAX;
    let mut parts: Vec<(&str, &'static str)> = Vec::new();
    for _ in 0..8 {
        if pos >= bytes.len() {
            break;
        }
        let num_start = pos;
        let mut has_digit = false;
        while pos < bytes.len() && bytes[pos].is_ascii_digit() {
            has_digit = true;
            pos += 1;
        }
        if pos < bytes.len() && bytes[pos] == b'.' {
            pos += 1;
            while pos < bytes.len() && bytes[pos].is_ascii_digit() {
                has_digit = true;
                pos += 1;
            }
        }
        if !has_digit || pos >= bytes.len() {
            return None;
        }
        let num_str = &body[num_start..pos];
        let unit_start = pos;
        while pos < bytes.len() && bytes[pos].is_ascii_alphabetic() {
            pos += 1;
        }
        let unit_raw = &body[unit_start..pos];
        let (rank, canon) = match unit_raw {
            "wk" | "w" => (5u8, "wk"),
            "d" | "day" => (4u8, "day"),
            "h" | "hr" => (3u8, "h"),
            "m" | "min" => (2u8, "min"),
            "s" | "sec" => (1u8, "s"),
            "ms" => (0u8, "ms"),
            _ => return None,
        };
        if rank >= prev_rank {
            return None;
        }
        prev_rank = rank;
        parts.push((num_str, canon));
    }
    if pos != bytes.len() || parts.len() < 2 {
        return None;
    }
    let mut items = Vec::with_capacity(2 + parts.len() * 2);
    items.push(Expr::new(ExprKind::Sym("__duration".to_string()), span));
    items.push(Expr::new(ExprKind::Num(sign.to_string()), span));
    for (num_s, unit_s) in parts {
        items.push(Expr::new(ExprKind::Num(num_s.to_string()), span));
        items.push(Expr::new(ExprKind::Sym(unit_s.to_string()), span));
    }
    Some(Expr::new(ExprKind::List(items), span))
}

/// Detect whether `slice` is a leading number directly attached to a valid compound unit
/// containing `/` or `^` (e.g. `25m/s`, `9.8m/s^2`, `100km/h`, `10m^2`, `20L/100km`).
fn split_num_compound_unit(slice: &str) -> Option<(&str, &str)> {
    if slice.len() < 4 || slice.starts_with('#') || slice.starts_with('@') || slice.starts_with("phys:") {
        return None;
    }
    let (num_part, rest) = split_num_ident_suffix(slice)?;
    if !rest.contains('/') && !rest.contains('^') {
        return None;
    }
    if crate::engine::units::is_valid_unit_str(rest) {
        Some((num_part, rest))
    } else {
        None
    }
}

fn is_binary_minus_in_atom(s: &str, idx: usize, seg_start: usize, has_other_op: bool) -> bool {
    let bytes = s.as_bytes();
    if idx <= seg_start || idx + 1 >= bytes.len() {
        return false;
    }
    // Preserve arrow identifiers (`deg->rad`, `list->vec`, `c->k`)
    if bytes[idx + 1] == b'>' {
        return false;
    }
    let prev = bytes[idx - 1];
    // Preserve scientific notation exponents (`1e-5`, `2.5E-10`)
    if matches!(prev, b'e' | b'E')
        && idx >= seg_start + 2
        && (bytes[idx - 2].is_ascii_digit() || bytes[idx - 2] == b'.')
        && bytes[idx + 1].is_ascii_digit()
    {
        return false;
    }
    // Digit immediately before `-` is always subtraction (`10-5`, `10-x`, `x^2-1`, `3.5-1.2`)
    if prev.is_ascii_digit() {
        return true;
    }
    let seg = &s[seg_start..idx];
    let next = bytes[idx + 1];
    // Single variable or math constant minus a number (`x-1`, `pi-1`, `2*x-1`) while preserving `sym-deriv-1`
    if (next.is_ascii_digit() || next == b'.')
        && !seg.contains('-')
        && (seg.len() == 1
            || matches!(seg, "pi" | "tau" | "phi" | "ans" | "π" | "τ" | "φ")
            || has_other_op)
    {
        return true;
    }
    // Single-letter algebraic difference inside a compound math token (`2*a-b`, `x*y-z`)
    // while preserving kebab-case identifiers (`euler-gamma*2`, `sym-deriv`)
    if has_other_op
        && seg.len() == 1
        && seg.as_bytes()[0].is_ascii_alphabetic()
        && next.is_ascii_alphabetic()
    {
        return true;
    }
    false
}

fn should_split_compact_math(s: &str) -> bool {
    if s.len() < 2 || s.starts_with("phys:") || s.starts_with('#') || s.starts_with('@') {
        return false;
    }
    let bytes = s.as_bytes();
    if !bytes.iter().any(u8::is_ascii_alphanumeric) {
        return false;
    }
    // Preserve exact rational literals like `1/2`, `-3/4`
    if is_exact_rational_literal(s) {
        return false;
    }
    // Preserve rectangular complex literals like `3+4i`, `1-2i`, `3.5+4.2i`
    if s.ends_with('i') && !s.contains('*') && !s.contains('^') && !s.contains('/') && !s.contains('=') {
        let body = &s[..s.len() - 1];
        if body.bytes().all(|b| b.is_ascii_digit() || matches!(b, b'.' | b'+' | b'-' | b'e' | b'E')) {
            return false;
        }
    }
    if split_num_ident_suffix(s).is_some() {
        return true;
    }
    // Check if there is a real binary/postfix math operator (`^`, `*`, `/`, `%`, `|`, `&`, `<<`, `>>`, `=`, non-exponent `+`, or binary `-`)
    let mut has_other_op = false;
    for (idx, &b) in bytes.iter().enumerate() {
        if matches!(b, b'^' | b'*' | b'/' | b'%' | b'|') {
            has_other_op = true;
            break;
        }
        if b == b'&' && idx > 0 && idx + 1 < bytes.len() {
            has_other_op = true;
            break;
        }
        if (b == b'<' || b == b'>')
            && idx > 0
            && idx + 2 < bytes.len()
            && bytes[idx + 1] == b
        {
            has_other_op = true;
            break;
        }
        if b == b'='
            && idx > 0
            && idx + 1 < bytes.len()
            && !matches!(bytes[idx - 1], b'!' | b'/' | b'<' | b'>' | b':' | b'=')
            && !matches!(bytes[idx + 1], b'=' | b'>')
        {
            has_other_op = true;
            break;
        }
        if b == b'+' && idx > 0 {
            let prev = bytes[idx - 1];
            let is_sci_exp = matches!(prev, b'e' | b'E')
                && idx >= 2
                && (bytes[idx - 2].is_ascii_digit() || bytes[idx - 2] == b'.');
            if !is_sci_exp {
                has_other_op = true;
                break;
            }
        }
    }
    if has_other_op {
        return true;
    }
    for (idx, &b) in bytes.iter().enumerate() {
        if b == b'-' && is_binary_minus_in_atom(s, idx, 0, false) {
            return true;
        }
    }
    false
}

fn is_exact_rational_literal(s: &str) -> bool {
    let Some((num, den)) = s.split_once('/') else {
        return false;
    };
    let num_body = num.strip_prefix('-').or_else(|| num.strip_prefix('+')).unwrap_or(num);
    !num_body.is_empty()
        && !den.is_empty()
        && num_body.bytes().all(|b| b.is_ascii_digit())
        && den.bytes().all(|b| b.is_ascii_digit())
}

fn split_compact_math_atom(s: &str, base_span: Span, out: &mut Vec<Expr>) {
    split_compact_math_atom_inner(s, base_span, out, true);
}

fn split_compact_math_atom_inner(
    s: &str,
    base_span: Span,
    out: &mut Vec<Expr>,
    allow_compound_unit: bool,
) {
    if allow_compound_unit
        && let Some(dur) = try_parse_compound_duration(s, base_span)
    {
        out.push(dur);
        return;
    }
    if allow_compound_unit
        && let Some((num_part, unit_part)) = split_num_compound_unit(s)
    {
        let mut fallback_tokens = Vec::new();
        split_compact_math_atom_inner(s, base_span, &mut fallback_tokens, false);
        let fallback_expr = if fallback_tokens.len() == 1 {
            fallback_tokens.pop().unwrap()
        } else if is_algebraic_infix(&fallback_tokens)
            && let Some(e) = shunting_yard_infix(&fallback_tokens, base_span)
        {
            e
        } else {
            Expr::new(ExprKind::List(fallback_tokens), base_span)
        };
        out.push(Expr::new(
            ExprKind::List(vec![
                Expr::new(ExprKind::Sym("__num-unit-or-math".to_string()), base_span),
                Expr::new(ExprKind::Num(num_part.to_string()), base_span),
                Expr::new(ExprKind::Str(unit_part.to_string()), base_span),
                fallback_expr,
            ]),
            base_span,
        ));
        return;
    }

    let bytes = s.as_bytes();
    let exact_byte_len = s.len() == base_span.len;
    let has_other_op = bytes.iter().enumerate().any(|(idx, &b)| {
        matches!(b, b'^' | b'*' | b'/')
            || (b == b'='
                && idx > 0
                && idx + 1 < bytes.len()
                && !matches!(bytes[idx - 1], b'!' | b'/' | b'<' | b'>' | b':' | b'=')
                && !matches!(bytes[idx + 1], b'=' | b'>'))
            || (b == b'+'
                && idx > 0
                && !(matches!(bytes[idx - 1], b'e' | b'E')
                    && idx >= 2
                    && (bytes[idx - 2].is_ascii_digit() || bytes[idx - 2] == b'.')))
    });
    let mut i = 0;
    let mut seg_start = 0;

    let make_span = |off_delta: usize, len: usize| -> Span {
        if exact_byte_len {
            Span::new(
                base_span.off + off_delta,
                len,
                base_span.line,
                base_span.col + off_delta as u32,
            )
        } else {
            base_span
        }
    };

    let push_seg = |slice: &str, off_delta: usize, followed_by_pow: bool, out: &mut Vec<Expr>| {
        if slice.is_empty() {
            return;
        }
        let sp = make_span(off_delta, slice.len());
        if allow_compound_unit
            && let Some(dur) = try_parse_compound_duration(slice, sp)
        {
            out.push(dur);
            return;
        }
        if allow_compound_unit
            && let Some((num_part, unit_part)) = split_num_compound_unit(slice)
        {
            let mut fb_toks = Vec::new();
            split_compact_math_atom_inner(slice, sp, &mut fb_toks, false);
            let fb_expr = if fb_toks.len() == 1 {
                fb_toks.pop().unwrap()
            } else if is_algebraic_infix(&fb_toks)
                && let Some(e) = shunting_yard_infix(&fb_toks, sp)
            {
                e
            } else {
                Expr::new(ExprKind::List(fb_toks), sp)
            };
            out.push(Expr::new(
                ExprKind::List(vec![
                    Expr::new(ExprKind::Sym("__num-unit-or-math".to_string()), sp),
                    Expr::new(ExprKind::Num(num_part.to_string()), sp),
                    Expr::new(ExprKind::Str(unit_part.to_string()), sp),
                    fb_expr,
                ]),
                sp,
            ));
            return;
        }
        if let Some((num_part, id_part)) = split_num_ident_suffix(slice) {
            let num_sp = make_span(off_delta, num_part.len());
            let mul_sp = make_span(off_delta + num_part.len(), 0);
            let id_sp = make_span(off_delta + num_part.len(), id_part.len());
            if followed_by_pow || !allow_compound_unit {
                // Keep `2x^2` as `2 * (x^2)` when `^` binds to the identifier
                out.push(Expr::new(ExprKind::Num(num_part.to_string()), num_sp));
                out.push(Expr::new(ExprKind::Sym("*".to_string()), mul_sp));
                out.push(Expr::new(ExprKind::Sym(id_part.to_string()), id_sp));
            } else {
                // Defer unit vs variable vs SI-suffix resolution to runtime so user vars shadow units/SI!
                out.push(Expr::new(
                    ExprKind::List(vec![
                        Expr::new(ExprKind::Sym("__num-suffix".to_string()), sp),
                        Expr::new(ExprKind::Num(num_part.to_string()), num_sp),
                        Expr::new(ExprKind::Sym(id_part.to_string()), id_sp),
                    ]),
                    sp,
                ));
            }
            return;
        }
        let kind = if crate::engine::lexer::looks_like_number(slice) {
            ExprKind::Num(slice.to_string())
        } else {
            ExprKind::Sym(slice.to_string())
        };
        out.push(Expr::new(kind, sp));
    };

    while i < bytes.len() {
        let b = bytes[i];
        // When scanning a segment that starts with a number followed by a compound unit (`25m/s+10m/s`),
        // skip splitting on `/` and `^` inside that valid compound unit segment!
        if allow_compound_unit && matches!(b, b'/' | b'^') && i > seg_start {
            // Find end of current term (next `+`, binary `-`, `*`, `=`)
            let mut term_end = i;
            while term_end < bytes.len() {
                let tb = bytes[term_end];
                if tb == b'*'
                    || tb == b'='
                    || (tb == b'+' && term_end > seg_start)
                    || (tb == b'-'
                        && term_end > seg_start
                        && bytes[term_end - 1] != b'^'
                        && is_binary_minus_in_atom(s, term_end, seg_start, has_other_op))
                {
                    break;
                }
                term_end += 1;
            }
            if split_num_compound_unit(&s[seg_start..term_end]).is_some() {
                i = term_end;
                continue;
            }
        }
        let is_op = match b {
            b'^' | b'*' | b'/' | b'|' => true,
            b'&' if i > seg_start && i + 1 < bytes.len() => true,
            b'<' | b'>' if i > seg_start && i + 2 < bytes.len() && bytes[i + 1] == b => true,
            b'%' if i > seg_start => true,
            b'=' if i > seg_start
                && i + 1 < bytes.len()
                && !matches!(bytes[i - 1], b'!' | b'/' | b'<' | b'>' | b':' | b'=')
                && !matches!(bytes[i + 1], b'=' | b'>') =>
            {
                true
            }
            b'+' if i > seg_start => {
                let prev = bytes[i - 1];
                !(matches!(prev, b'e' | b'E')
                    && i >= seg_start + 2
                    && (bytes[i - 2].is_ascii_digit() || bytes[i - 2] == b'.'))
            }
            b'-' => is_binary_minus_in_atom(s, i, seg_start, has_other_op),
            _ => false,
        };
        if is_op {
            if b == b'%' {
                let next_is_op_or_end = i + 1 >= bytes.len()
                    || matches!(
                        bytes[i + 1],
                        b'+' | b'-' | b'*' | b'/' | b'^' | b'|' | b'&' | b'=' | b'<' | b'>'
                    );
                if next_is_op_or_end {
                    let before_len = out.len();
                    push_seg(&s[seg_start..i], seg_start, false, out);
                    if out.len() > before_len {
                        let inner = out.pop().unwrap();
                        let pct_sp = make_span(seg_start, i + 1 - seg_start);
                        out.push(Expr::new(
                            ExprKind::List(vec![
                                Expr::new(ExprKind::Sym("__pct".to_string()), pct_sp),
                                inner,
                            ]),
                            pct_sp,
                        ));
                    }
                    i += 1;
                    seg_start = i;
                    continue;
                }
            }
            let op_len = if (b == b'*' && i + 1 < bytes.len() && bytes[i + 1] == b'*')
                || (b == b'|' && i + 1 < bytes.len() && bytes[i + 1] == b'|')
                || (b == b'<' && i + 1 < bytes.len() && bytes[i + 1] == b'<')
                || (b == b'>' && i + 1 < bytes.len() && bytes[i + 1] == b'>')
                || (b == b'+' && i + 1 < bytes.len() && bytes[i + 1] == b'-')
            {
                2
            } else {
                1
            };
            let is_pow_op = b == b'^' || (b == b'*' && op_len == 2);
            push_seg(&s[seg_start..i], seg_start, is_pow_op, out);
            let op_sp = make_span(i, op_len);
            out.push(Expr::new(ExprKind::Sym(s[i..i + op_len].to_string()), op_sp));
            i += op_len;
            seg_start = i;
        } else {
            i += 1;
        }
    }
    push_seg(&s[seg_start..], seg_start, false, out);
}

/// True when a bare line starts with a symbol/operator followed by arguments (not starting with `(`):
/// e.g. `* 5 6`, `+ 1 2 (* 3 4)`, `sin 30`, `convert 100 km/h m/s`, `define x 10`.
fn should_wrap_bare_prefix(items: &[Expr]) -> bool {
    if items.len() < 2 {
        return false;
    }
    matches!(items[0].kind, ExprKind::Sym(_))
}

const fn infix_prec(sym: &str) -> Option<(u8, bool)> {
    // Returns (precedence, right_associative)
    match sym.as_bytes() {
        b"=" => Some((0, false)),
        b"|" => Some((1, false)),
        b"xor" => Some((2, false)),
        b"&" => Some((3, false)),
        b"<<" | b">>" => Some((4, false)),
        b"+-" => Some((5, false)),
        b"+" | b"-" => Some((6, false)),
        b"||" => Some((7, false)),
        b"*" | b"/" | b"%" | b"of" => Some((8, false)),
        b"^" | b"**" => Some((9, true)),
        b"@" | [0xE2, 0x88, 0xA0] => Some((10, false)),
        _ => None,
    }
}

fn is_hof_symbol(sym: &str) -> bool {
    matches!(
        sym,
        "map" | "filter" | "fold" | "foldl" | "reduce" | "apply" | "zip" | "sort" | "doc" | "apropos" | "u" | "qty" | "to" | "convert" | "conv" | "cv" | "mag"
    )
}

/// Detects strict alternating algebraic infix sequences like:
/// `2 + 3 * 4`, `(2 + 3) * 4`, `x ^ 2 + 1`, `10 / 2 - 3`.
/// Never triggers on prefix calls (`* 5 6`, `+ 1 2`, `map + [1 2] [3 4]`).
fn is_algebraic_infix(items: &[Expr]) -> bool {
    if items.len() < 3 || items.len().is_multiple_of(2) {
        return false;
    }
    // Never treat prefix operator calls (`+ 1 2`) or HOFs (`map + xs ys`) as infix
    if let ExprKind::Sym(s) = &items[0].kind
        && (infix_prec(s).is_some() || is_hof_symbol(s))
    {
        return false;
    }
    // Odd indices must ALL be binary infix operators, even indices must NOT be bare infix ops
    for (idx, item) in items.iter().enumerate() {
        if idx % 2 == 1 {
            match &item.kind {
                ExprKind::Sym(s) if infix_prec(s).is_some() => {}
                _ => return false,
            }
        } else if let ExprKind::Sym(s) = &item.kind
            && infix_prec(s).is_some()
        {
            return false;
        }
    }
    true
}

/// Iterative shunting-yard converter for PEMDAS infix slices into standard Lisp AST nodes.
fn shunting_yard_infix(items: &[Expr], full_span: Span) -> Option<Expr> {
    let mut vals: Vec<Expr> = Vec::with_capacity(items.len() / 2 + 1);
    let mut ops: Vec<(String, Span, u8, bool)> = Vec::new();

    for (idx, item) in items.iter().enumerate() {
        if idx % 2 == 0 {
            vals.push(item.clone());
        } else if let ExprKind::Sym(op) = &item.kind {
            let (prec, right_assoc) = infix_prec(op)?;
            while let Some((_, _, top_prec, _)) = ops.last() {
                let pop = if right_assoc { *top_prec > prec } else { *top_prec >= prec };
                if !pop {
                    break;
                }
                let (pop_op, pop_span, _, _) = ops.pop()?;
                apply_infix_op(&mut vals, pop_op, pop_span)?;
            }
            ops.push((op.clone(), item.span, prec, right_assoc));
        } else {
            return None;
        }
    }

    while let Some((pop_op, pop_span, _, _)) = ops.pop() {
        apply_infix_op(&mut vals, pop_op, pop_span)?;
    }

    if vals.len() == 1 {
        let mut res = vals.pop()?;
        res.span = full_span;
        Some(res)
    } else {
        None
    }
}

fn unwrap_pct_expr(e: &Expr) -> Option<Expr> {
    if let ExprKind::List(xs) = &e.kind
        && xs.len() == 2
        && matches!(&xs[0].kind, ExprKind::Sym(s) if s == "__pct")
    {
        return Some(xs[1].clone());
    }
    None
}

fn apply_infix_op(vals: &mut Vec<Expr>, op: String, op_span: Span) -> Option<()> {
    let rhs = vals.pop()?;
    let lhs = vals.pop()?;
    let span = Span::new(
        lhs.span.off,
        rhs.span.end().saturating_sub(lhs.span.off),
        lhs.span.line,
        lhs.span.col,
    );
    if op == "+" && let Some(p) = unwrap_pct_expr(&rhs) {
        vals.push(Expr::new(
            ExprKind::List(vec![Expr::new(ExprKind::Sym("__add_pct".to_string()), op_span), lhs, p]),
            span,
        ));
        return Some(());
    }
    if op == "-" && let Some(p) = unwrap_pct_expr(&rhs) {
        vals.push(Expr::new(
            ExprKind::List(vec![Expr::new(ExprKind::Sym("__sub_pct".to_string()), op_span), lhs, p]),
            span,
        ));
        return Some(());
    }
    if op == "+-" && let Some(p) = unwrap_pct_expr(&rhs) {
        vals.push(Expr::new(
            ExprKind::List(vec![Expr::new(ExprKind::Sym("__unc_pct".to_string()), op_span), lhs, p]),
            span,
        ));
        return Some(());
    }
    if op == "of" {
        if let Some(p) = unwrap_pct_expr(&lhs) {
            let frac = Expr::new(
                ExprKind::List(vec![
                    Expr::new(ExprKind::Sym("/".to_string()), op_span),
                    p,
                    Expr::new(ExprKind::Num("100".to_string()), op_span),
                ]),
                lhs.span,
            );
            vals.push(Expr::new(
                ExprKind::List(vec![Expr::new(ExprKind::Sym("*".to_string()), op_span), frac, rhs]),
                span,
            ));
        } else {
            vals.push(Expr::new(
                ExprKind::List(vec![Expr::new(ExprKind::Sym("*".to_string()), op_span), lhs, rhs]),
                span,
            ));
        }
        return Some(());
    }
    let fn_sym = match op.as_str() {
        "^" | "**" => "expt".to_string(),
        "%" => "mod".to_string(),
        "∠" | "@" => "polar".to_string(),
        "<<" => "bit-shl".to_string(),
        ">>" => "bit-shr".to_string(),
        "&" => "bit-and".to_string(),
        "|" => "bit-or".to_string(),
        "xor" => "bit-xor".to_string(),
        "||" => "par".to_string(),
        _ => op,
    };
    vals.push(Expr::new(
        ExprKind::List(vec![Expr::new(ExprKind::Sym(fn_sym), op_span), lhs, rhs]),
        span,
    ));
    Some(())
}

// ---------------------------------------------------------------------------
// Headless Emacs Structural Editor Helpers (100% unit-testable without GTK!)
// ---------------------------------------------------------------------------

/// Byte range `[start, end)` inside the buffer text.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ByteRange {
    pub start: usize,
    pub end: usize,
}

/// Returns true if `line` (trimmed of leading spaces) is a managed result/error comment line.
pub fn is_managed_result_header(line: &str) -> bool {
    let t = line.trim_start();
    t.starts_with("; =>") || t.starts_with("; !!")
}

pub fn is_managed_continuation(line: &str) -> bool {
    line.trim_start().starts_with(";    ")
}

/// Find an immediately following managed result block (`; => ` / `; !! ` + contiguous `;    ` lines)
/// starting on the line right after `after_off`.
pub fn find_managed_result_block(src: &str, after_off: usize) -> Option<ByteRange> {
    let bytes = src.as_bytes();
    let mut pos = after_off.min(bytes.len());
    // Move to end of current line
    while pos < bytes.len() && bytes[pos] != b'\n' {
        pos += 1;
    }
    if pos >= bytes.len() {
        return None;
    }
    let block_start = pos + 1;
    let mut line_end = block_start;
    while line_end < bytes.len() && bytes[line_end] != b'\n' {
        line_end += 1;
    }
    if !is_managed_result_header(&src[block_start..line_end]) {
        return None;
    }
    let mut block_end = line_end;
    loop {
        if block_end >= bytes.len() {
            break;
        }
        let next_start = block_end + 1;
        if next_start >= bytes.len() {
            break;
        }
        let mut next_end = next_start;
        while next_end < bytes.len() && bytes[next_end] != b'\n' {
            next_end += 1;
        }
        if is_managed_continuation(&src[next_start..next_end]) {
            block_end = next_end;
        } else {
            break;
        }
    }
    Some(ByteRange { start: block_start, end: block_end })
}

/// Find the expression to evaluate before byte offset `cursor_off` (`C-j` / `C-x C-e`).
/// Skips backward over managed `; => ` / `; !! ` blocks so pressing `C-j` twice re-evaluates.
/// Supports BOTH parenthesized forms `(* 5 6)` AND bare-line prefix/infix `* 5 6` / `2 + 3 * 4`!
pub fn find_sexp_before_off(src: &str, cursor_off: usize) -> Option<ByteRange> {
    let clamped = cursor_off.min(src.len());
    // Step 1: if cursor is on or right after a managed result block, step back to the line above it.
    let effective_off = skip_back_over_managed_block(src, clamped);
    let prefix = &src[..effective_off];
    if prefix.trim().is_empty() {
        return None;
    }

    // Check current line slice up to `effective_off`
    let line_start = prefix.rfind('\n').map_or(0, |p| p + 1);
    let line_prefix = &src[line_start..effective_off];
    let trimmed_line = strip_inline_comment(line_prefix).trim();

    // If current line before cursor is blank, check if we only skipped whitespace on a blank line
    if trimmed_line.is_empty() {
        return None;
    }

    // Try parsing top-level forms in `prefix` to find the exact last top-level form ending <= effective_off!
    if let Ok(forms) = parse_program(prefix)
        && let Some(last) = forms.last()
    {
        // Only match if the last top-level form ends on the current line (or we skipped a managed block)
        let last_end = last.span.end();
        if last_end >= line_start {
            return Some(ByteRange { start: last.span.off, end: last_end });
        }
    }

    // Fallback: cursor might be INSIDE an enclosing parenthesized form (e.g. `(+ (* 2 3)| 4)`).
    // Scan tokens in `prefix` to find the complete sub-expression right before cursor!
    let tokens = tokenize(prefix, false).ok()?;
    let last_tok = tokens.last()?;
    if last_tok.span.off < line_start {
        return None;
    }
    match last_tok.kind {
        TokKind::RParen | TokKind::RBracket => {
            let mut depth: i32 = 0;
            for tok in tokens.iter().rev() {
                match tok.kind {
                    TokKind::RParen | TokKind::RBracket => depth += 1,
                    TokKind::LParen | TokKind::LBracket | TokKind::VecStart => {
                        depth -= 1;
                        if depth == 0 {
                            return Some(ByteRange {
                                start: tok.span.off,
                                end: last_tok.span.end(),
                            });
                        }
                    }
                    _ => {}
                }
            }
            None
        }
        TokKind::Num(_) | TokKind::Sym(_) | TokKind::Str(_) | TokKind::Bool(_) => {
            Some(ByteRange {
                start: last_tok.span.off,
                end: last_tok.span.end(),
            })
        }
        _ => None,
    }
}

fn skip_back_over_managed_block(src: &str, cursor_off: usize) -> usize {
    let mut off = cursor_off.min(src.len());
    // If point rests on a blank trailing line right after a managed result block
    // (where C-j leaves point after inserting `\n; => ...\n`), step onto that result line.
    if off > 0 && src.as_bytes()[off - 1] == b'\n' {
        let line_end = src[off..].find('\n').map_or(src.len(), |p| off + p);
        if src[off..line_end].trim().is_empty() {
            let prev_end = off - 1;
            let prev_start = src[..prev_end].rfind('\n').map_or(0, |p| p + 1);
            let prev_line = &src[prev_start..prev_end];
            if is_managed_result_header(prev_line) || is_managed_continuation(prev_line) {
                off = prev_end;
            }
        }
    }
    for _ in 0..64 {
        let line_start = src[..off].rfind('\n').map_or(0, |p| p + 1);
        let line_end = src[line_start..].find('\n').map_or(src.len(), |p| line_start + p);
        let line = &src[line_start..line_end];
        if is_managed_result_header(line) || is_managed_continuation(line) {
            if line_start == 0 {
                return 0;
            }
            off = line_start - 1;
        } else {
            break;
        }
    }
    off
}

fn strip_inline_comment(line: &str) -> &str {
    let bytes = line.as_bytes();
    let mut in_str = false;
    let mut esc = false;
    let mut i = 0;
    while i < bytes.len() {
        let b = bytes[i];
        if in_str {
            if esc {
                esc = false;
            } else if b == b'\\' {
                esc = true;
            } else if b == b'"' {
                in_str = false;
            }
            i += 1;
        } else if b == b'"' {
            in_str = true;
            i += 1;
        } else if b == b';' || (b == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'/') {
            return &line[..i];
        } else if b == b'#' {
            let at_word_start = i == 0 || matches!(bytes[i - 1], b' ' | b'\t' | b'(' | b'[');
            let is_hash_comment = i + 1 >= bytes.len()
                || matches!(bytes[i + 1], b' ' | b'\t' | b'\r' | b'\n' | b'#');
            if at_word_start && is_hash_comment {
                return &line[..i];
            }
            i += 1;
        } else {
            i += 1;
        }
    }
    line
}

/// If `trimmed` begins with a user comment leader (`;`, `#` comment, or `//`) — strictly excluding
/// managed `; => ` / `; !! ` / `;    ` lines and Lisp `#t`/`#f`/`#x`/`#(`/etc. dispatch —
/// returns the byte length of the leader plus optional single trailing space.
pub fn user_comment_leader_len(trimmed: &str) -> Option<usize> {
    if is_managed_result_header(trimmed) || is_managed_continuation(trimmed) {
        return None;
    }
    let b = trimmed.as_bytes();
    if b.is_empty() {
        return None;
    }
    if b[0] == b';' {
        let mut n = 1;
        while n < b.len() && b[n] == b';' {
            n += 1;
        }
        if n < b.len() && b[n] == b' ' {
            n += 1;
        }
        return Some(n);
    }
    if b[0] == b'/' && b.len() >= 2 && b[1] == b'/' {
        let mut n = 2;
        while n < b.len() && b[n] == b'/' {
            n += 1;
        }
        if n < b.len() && b[n] == b' ' {
            n += 1;
        }
        return Some(n);
    }
    if b[0] == b'#' && (b.len() == 1 || matches!(b[1], b' ' | b'\t' | b'#')) {
        let mut n = 1;
        while n < b.len() && b[n] == b'#' {
            n += 1;
        }
        if n < b.len() && b[n] == b' ' {
            n += 1;
        }
        return Some(n);
    }
    None
}

/// Result of toggling line/region comments (`M-;` / `C-c ;`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CommentToggleEdit {
    pub replace_start: usize,
    pub replace_end: usize,
    pub replacement: String,
    pub cursor_byte: usize,
    pub commented: bool,
    pub only_managed: bool,
}

/// Authentic Emacs `M-;` (`comment-dwim`) toggle for a cursor position or selection `[sel_start, sel_end)`.
/// Never modifies managed `; => ` / `; !! ` / `;    ` result blocks; handles `;`, `#`, and `//` cleanly.
pub fn toggle_comment_lines(src: &str, sel_start: usize, sel_end: usize) -> CommentToggleEdit {
    let raw_s = sel_start.min(sel_end).min(src.len());
    let raw_e = sel_start.max(sel_end).min(src.len());
    let has_sel = raw_s < raw_e;
    let s = src.floor_char_boundary(raw_s);
    let mut e = if has_sel { src.ceil_char_boundary(raw_e) } else { s };
    // Exclude trailing line if selection ends cleanly at column 0 of the next line
    if has_sel && e > s && src.as_bytes()[e - 1] == b'\n' {
        e -= 1;
    }

    let block_start = src[..s].rfind('\n').map_or(0, |p| p + 1);
    let block_end = src[e..].find('\n').map_or(src.len(), |p| e + p);
    let slice = &src[block_start..block_end];
    let lines: Vec<&str> = slice.split('\n').collect();

    // Blank single line without selection -> indent and insert `; ` ready for note typing
    if !has_sel && lines.len() == 1 && lines[0].trim().is_empty() {
        let indent = lisp_indent_col(src, block_start);
        let repl = format!("{}; ", " ".repeat(indent));
        let cursor_byte = block_start + repl.len();
        return CommentToggleEdit {
            replace_start: block_start,
            replace_end: block_end,
            replacement: repl,
            cursor_byte,
            commented: true,
            only_managed: false,
        };
    }

    // Inspect target non-blank, non-managed lines to decide comment vs uncomment
    let mut target_count = 0usize;
    let mut all_commented = true;
    let mut min_indent = usize::MAX;

    for &line in &lines {
        let trimmed = line.trim_start();
        if trimmed.is_empty() || is_managed_result_header(line) || is_managed_continuation(line) {
            continue;
        }
        target_count += 1;
        let indent = line.len() - trimmed.len();
        min_indent = min_indent.min(indent);
        if user_comment_leader_len(trimmed).is_none() {
            all_commented = false;
        }
    }

    if target_count == 0 {
        return CommentToggleEdit {
            replace_start: block_start,
            replace_end: block_end,
            replacement: slice.to_string(),
            cursor_byte: e,
            commented: false,
            only_managed: true,
        };
    }

    let mut out_lines = Vec::with_capacity(lines.len());
    let common_indent = if min_indent == usize::MAX { 0 } else { min_indent };

    for &line in &lines {
        let trimmed = line.trim_start();
        if trimmed.is_empty() || is_managed_result_header(line) || is_managed_continuation(line) {
            out_lines.push(line.to_string());
        } else if all_commented {
            let lead = line.len() - trimmed.len();
            let strip_n = user_comment_leader_len(trimmed).unwrap_or(0);
            out_lines.push(format!("{}{}", &line[..lead], &trimmed[strip_n..]));
        } else {
            let split_at = common_indent.min(line.len());
            out_lines.push(format!("{}; {}", &line[..split_at], &line[split_at..]));
        }
    }

    let replacement = out_lines.join("\n");
    let cursor_byte = block_start + replacement.len();
    CommentToggleEdit {
        replace_start: block_start,
        replace_end: block_end,
        replacement,
        cursor_byte,
        commented: !all_commented,
        only_managed: false,
    }
}

/// Find the enclosing top-level form around `cursor_off` (`C-M-x` `eval-defun`).
pub fn find_enclosing_top_form(src: &str, cursor_off: usize) -> Option<ByteRange> {
    let eff = skip_back_over_managed_block(src, cursor_off);
    let forms = parse_program(src).ok()?;
    let mut best: Option<ByteRange> = None;
    for form in &forms {
        let r = ByteRange { start: form.span.off, end: form.span.end() };
        if eff >= r.start && eff <= r.end {
            return Some(r);
        }
        if r.end <= eff {
            best = Some(r);
        }
    }
    best
}

/// Find the blank-line-delimited block enclosing `cursor_off` (used by `C-c C-r` when no selection).
pub fn find_paragraph_block(src: &str, cursor_off: usize) -> Option<ByteRange> {
    if src.trim().is_empty() {
        return None;
    }
    let off = src.floor_char_boundary(cursor_off.min(src.len()));
    let mut start = src[..off].rfind('\n').map_or(0, |p| p + 1);
    while start > 0 {
        let prev_end = start - 1;
        let prev_start = src[..prev_end].rfind('\n').map_or(0, |p| p + 1);
        if src[prev_start..prev_end].trim().is_empty() {
            break;
        }
        start = prev_start;
    }
    let mut end = src[off..].find('\n').map_or(src.len(), |p| off + p);
    while end < src.len() {
        let next_start = end + 1;
        let next_end = src[next_start..].find('\n').map_or(src.len(), |p| next_start + p);
        if src[next_start..next_end].trim().is_empty() {
            break;
        }
        end = next_end;
    }
    if src[start..end].trim().is_empty() {
        None
    } else {
        Some(ByteRange { start, end })
    }
}

/// Find the matching `()` or `[]` delimiter for `show-paren-mode`.
/// Returns `(open_off, close_off)` if cursor is on or immediately after a delimiter.
pub fn find_matching_paren(src: &str, cursor_off: usize) -> Option<(usize, usize)> {
    let tokens = tokenize(src, false).ok()?;
    let mut target_idx: Option<usize> = None;
    for (idx, tok) in tokens.iter().enumerate() {
        let is_delim = matches!(
            tok.kind,
            TokKind::LParen | TokKind::RParen | TokKind::LBracket | TokKind::RBracket | TokKind::VecStart
        );
        if !is_delim {
            continue;
        }
        if tok.span.off == cursor_off || tok.span.end() == cursor_off {
            target_idx = Some(idx);
            // Prefer closing delimiter immediately before cursor (authentic Emacs `show-paren-mode`)
            if tok.span.end() == cursor_off && matches!(tok.kind, TokKind::RParen | TokKind::RBracket) {
                break;
            }
        }
    }
    let idx = target_idx?;
    match tokens[idx].kind {
        TokKind::LParen | TokKind::LBracket | TokKind::VecStart => {
            let mut depth = 0i32;
            for tok in &tokens[idx..] {
                match tok.kind {
                    TokKind::LParen | TokKind::LBracket | TokKind::VecStart => depth += 1,
                    TokKind::RParen | TokKind::RBracket => {
                        depth -= 1;
                        if depth == 0 {
                            return Some((tokens[idx].span.off, tok.span.off));
                        }
                    }
                    _ => {}
                }
            }
            None
        }
        TokKind::RParen | TokKind::RBracket => {
            let mut depth = 0i32;
            for tok in tokens[..=idx].iter().rev() {
                match tok.kind {
                    TokKind::RParen | TokKind::RBracket => depth += 1,
                    TokKind::LParen | TokKind::LBracket | TokKind::VecStart => {
                        depth -= 1;
                        if depth == 0 {
                            return Some((tok.span.off, tokens[idx].span.off));
                        }
                    }
                    _ => {}
                }
            }
            None
        }
        _ => None,
    }
}

/// Compute authentic Lisp indentation column for the line starting at `line_start`.
pub fn lisp_indent_col(src: &str, line_start: usize) -> usize {
    let prefix = &src[..line_start.min(src.len())];
    let Ok(tokens) = tokenize(prefix, false) else {
        return 0;
    };
    let mut opens: Vec<(usize, usize, Option<&str>, Option<usize>)> = Vec::new();
    for (idx, tok) in tokens.iter().enumerate() {
        match &tok.kind {
            TokKind::LParen | TokKind::LBracket | TokKind::VecStart => {
                let open_col = tok.span.col.saturating_sub(1) as usize;
                let head = tokens.get(idx + 1).and_then(|t| match &t.kind {
                    TokKind::Sym(s) if t.span.line == tok.span.line => Some(s.as_str()),
                    _ => None,
                });
                let first_arg_col = tokens.get(idx + 2).and_then(|t| {
                    if t.span.line == tok.span.line {
                        Some(t.span.col.saturating_sub(1) as usize)
                    } else {
                        None
                    }
                });
                opens.push((open_col, idx, head, first_arg_col));
            }
            TokKind::RParen | TokKind::RBracket => {
                opens.pop();
            }
            _ => {}
        }
    }
    let Some((open_col, _, head, first_arg_col)) = opens.last().copied() else {
        return 0;
    };
    let body_form = head.is_some_and(|h| {
        matches!(
            h,
            "defun" | "define" | "lambda" | "fn" | "λ" | "let" | "let*" | "if" | "cond" | "when" | "unless" | "begin" | "progn"
        )
    });
    if body_form {
        open_col + 2
    } else if let Some(arg_col) = first_arg_col {
        arg_col
    } else {
        open_col + 2
    }
}

/// Find the enclosing function/special-form name around `cursor_off` for live Eldoc in Echo Bar.
pub fn find_enclosing_call_head(src: &str, cursor_off: usize) -> Option<String> {
    let prefix = &src[..cursor_off.min(src.len())];
    let tokens = tokenize(prefix, false).ok()?;
    let mut opens: Vec<Option<String>> = Vec::new();
    for (idx, tok) in tokens.iter().enumerate() {
        match &tok.kind {
            TokKind::LParen => {
                let head = tokens.get(idx + 1).and_then(|t| match &t.kind {
                    TokKind::Sym(s) => Some(s.clone()),
                    _ => None,
                });
                opens.push(head);
            }
            TokKind::LBracket | TokKind::VecStart => opens.push(None),
            TokKind::RParen | TokKind::RBracket => {
                opens.pop();
            }
            _ => {}
        }
    }
    if let Some(Some(head)) = opens.last() {
        return Some(head.clone());
    }
    // Also support bare-line prefix Eldoc: `convert 100|` -> "convert"
    let line_start = prefix.rfind('\n').map_or(0, |p| p + 1);
    let line_tokens = tokenize(&prefix[line_start..], false).ok()?;
    if !line_tokens.is_empty()
        && let TokKind::Sym(s) = &line_tokens[0].kind
    {
        return Some(s.clone());
    }
    None
}
