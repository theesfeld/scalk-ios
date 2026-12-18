#![forbid(unsafe_code)]

//! Byte-span tracking and natural-language diagnostics (zero opaque internal error codes).

use std::fmt;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Span {
    pub off: usize,
    pub len: usize,
    pub line: u32,
    pub col: u32,
}

impl Span {
    pub const fn new(off: usize, len: usize, line: u32, col: u32) -> Self {
        Self { off, len, line, col }
    }

    pub const fn end(self) -> usize {
        self.off.saturating_add(self.len)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiagKind {
    Syntax,
    Unbound,
    Arity,
    Type,
    Domain,
    DivZero,
    Dimension,
    Shape,
    Singular,
    Overflow,
    Convergence,
    StepLimit,
    DepthLimit,
    Internal,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Diagnostic {
    pub kind: DiagKind,
    pub primary: Span,
    pub secondary: Option<Span>,
    pub message: String,
    pub trace: Vec<String>,
}

impl Diagnostic {
    pub fn new(kind: DiagKind, span: Span, message: impl Into<String>) -> Self {
        Self {
            kind,
            primary: span,
            secondary: None,
            message: message.into(),
            trace: Vec::new(),
        }
    }

    #[must_use]
    pub fn with_secondary(mut self, span: Span) -> Self {
        self.secondary = Some(span);
        self
    }

    pub fn syntax(span: Span, msg: impl Into<String>) -> Self {
        Self::new(DiagKind::Syntax, span, msg)
    }

    pub fn unbound(span: Span, msg: impl Into<String>) -> Self {
        Self::new(DiagKind::Unbound, span, msg)
    }

    pub fn arity(span: Span, fn_name: &str, expected: &str, got: usize) -> Self {
        Self::new(
            DiagKind::Arity,
            span,
            format!("'{fn_name}' expects {expected} argument(s), got {got}"),
        )
    }

    pub fn type_err(span: Span, msg: impl Into<String>) -> Self {
        Self::new(DiagKind::Type, span, msg)
    }

    pub fn domain(span: Span, msg: impl Into<String>) -> Self {
        Self::new(DiagKind::Domain, span, msg)
    }

    pub fn div_zero(span: Span) -> Self {
        Self::new(DiagKind::DivZero, span, "Division by zero")
    }

    pub fn dimension(span: Span, msg: impl Into<String>) -> Self {
        Self::new(DiagKind::Dimension, span, msg)
    }

    pub fn shape(span: Span, msg: impl Into<String>) -> Self {
        Self::new(DiagKind::Shape, span, msg)
    }

    pub fn singular(span: Span, fn_name: &str) -> Self {
        Self::new(
            DiagKind::Singular,
            span,
            format!("'{fn_name}': matrix is singular (determinant is zero)"),
        )
    }

    pub fn overflow(span: Span, msg: impl Into<String>) -> Self {
        Self::new(DiagKind::Overflow, span, msg)
    }

    pub fn convergence(span: Span, msg: impl Into<String>) -> Self {
        Self::new(DiagKind::Convergence, span, msg)
    }

    pub fn step_limit(span: Span, limit: usize) -> Self {
        Self::new(
            DiagKind::StepLimit,
            span,
            format!("Evaluation stopped after {limit} steps (possible infinite loop)"),
        )
    }

    pub fn depth_limit(span: Span, limit: usize) -> Self {
        Self::new(
            DiagKind::DepthLimit,
            span,
            format!("Nesting depth exceeded limit of {limit}"),
        )
    }
}

impl fmt::Display for Diagnostic {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        if self.primary.line > 0 {
            write!(f, "L{}:C{}: {}", self.primary.line, self.primary.col, self.message)
        } else {
            write!(f, "{}", self.message)
        }
    }
}

pub type EvalResult<T> = Result<T, Diagnostic>;
