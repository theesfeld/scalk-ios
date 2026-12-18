#![forbid(unsafe_code)]

//! Unified single-source Help & Reference registry powering the lazy `?` / `F1` / `C-h ?`
//! Help overlay with zero duplicated tables and zero stubs.

use crate::engine::builtins::{BUILTIN_DOCS, DocCat};
use crate::engine::chem::PERIODIC_TABLE;
use crate::engine::constants::CODATA_TABLE;
use crate::engine::eval::Engine;
use crate::engine::units::UNIT_TABLE;

#[derive(Debug, Clone)]
pub struct HelpEntry {
    pub title: String,
    pub sig: String,
    pub summary: String,
    pub insert_snippet: String,
    pub cat: DocCat,
    pub badge: &'static str,
}

pub const KEYBIND_DOCS: &[(&str, &str, &str)] = &[
    ("C-j / Ctrl+Return", "eval-print-last-sexp", "Evaluate line or sexp before cursor and print/update '; => ' result"),
    ("C-x C-e", "eval-last-sexp", "Evaluate sexp before cursor and show dual preview in Echo Bar"),
    ("C-u C-x C-e", "eval-splice-last-sexp", "Evaluate sexp before cursor and splice bare value at point"),
    ("C-M-x", "eval-defun", "Evaluate enclosing top-level form or block in live session"),
    ("C-c C-r / Ctrl+Shift+Return", "eval-region", "Evaluate selected region or blank-line block around cursor"),
    ("C-c C-b / Ctrl+Alt+Return", "eval-buffer", "Clean-slate top-to-bottom evaluation of entire buffer"),
    ("C-c C-w / C-u C-c C-w", "copy-last-result", "Copy last result (ASCII) or bare scalar (with C-u) to clipboard"),
    ("C-c C-d", "cycle-display-format", "Cycle float notation: Auto -> Fixed -> Sci -> Eng"),
    ("C-c C-a", "toggle-angle-mode", "Toggle global Rad / Deg angle mode"),
    ("C-c C-m", "toggle-exact-mode", "Toggle Exact Rational / Float division mode"),
    ("C-c C-l", "clear-buffer", "Undoably clear scratchpad and reset session environment"),
    ("C-c C-z", "reset-env", "Reset session bindings without clearing buffer"),
    ("C-x C-s", "save-scratchpad", "Atomically save scratchpad to XDG state file"),
    ("C-x C-f", "open-file", "Import / open a .scalk, .lisp, or .txt file (1-step undoable)"),
    ("C-x i", "insert-file", "Insert a .scalk, .lisp, or .csv file at cursor"),
    ("C-x C-w", "export-file", "Export / save scratchpad as .scalk script"),
    ("C-c C-i", "import-csv", "Import an RFC 4180 CSV/TSV dataset into the scratchpad"),
    ("Ctrl+, / C-c C-t", "appearance-menu", "Open Appearance & File menu (themes, output colors, fonts, import/export)"),
    ("M-; / C-c ;", "comment-dwim", "Toggle comment lines (; / # / //) protecting managed '; => ' results"),
    ("C-f/b/n/p, C-a/e, M-f/b", "emacs-navigation", "Move char, line, line start/end, and word"),
    ("C-M-f / C-M-b", "sexp-navigation", "Jump forward / backward over balanced S-expression"),
    ("C-Space / C-x h", "mark-and-select", "Set transient mark or select entire buffer"),
    ("C-k / C-w / M-w / C-y / M-y", "kill-ring", "Kill line, kill/copy region, yank & cycle 16-slot kill ring"),
    ("C-/ / C-_ / Ctrl+Z / Ctrl+Shift+Z", "undo-redo", "Atomic undo and redo"),
    ("Tab / C-M-i", "indent-and-complete", "Lisp auto-indent or inline symbol completion"),
    ("M-p / M-n", "eval-history", "Recall previous/next evaluated expression on empty line"),
    ("Ctrl+= / Ctrl+- / Ctrl+0", "font-zoom", "Zoom editor & gutter font size in / out / reset"),
    ("F1 / C-h ? / C-h f / C-h a", "help-and-describe", "Open searchable Help overlay or describe symbol at point"),
    ("F6 / Ctrl+Tab", "focus-cycle", "Cycle keyboard focus between Editor, Header, and Echo Bar"),
    ("C-g", "cancel-quit", "Cancel active prefix/Help/mark (never hides popup)"),
    ("Esc / C-c C-k / C-x 0", "hide-popup", "Hide floating popup while keeping buffer & session alive"),
    ("C-x C-c", "save-and-quit", "Save scratchpad and quit (or hide in --daemon mode)"),
];

/// Build the unified, data-driven help catalog from all live core registries.
pub fn build_help_catalog(engine: &Engine) -> Vec<HelpEntry> {
    let mut entries = Vec::with_capacity(550);

    for &(keys, cmd, desc) in KEYBIND_DOCS {
        entries.push(HelpEntry {
            title: keys.to_string(),
            sig: cmd.to_string(),
            summary: desc.to_string(),
            insert_snippet: String::new(),
            cat: DocCat::Keys,
            badge: "Key",
        });
    }

    for d in BUILTIN_DOCS {
        let badge = match d.cat {
            DocCat::Keys => "Key",
            DocCat::Math => "Math",
            DocCat::SymStats => "Sym",
            DocCat::Eng => "Eng",
            DocCat::Units => "Unit",
            DocCat::ConstElem => "Sci",
        };
        entries.push(HelpEntry {
            title: d.name.to_string(),
            sig: d.sig.to_string(),
            summary: d.summary.to_string(),
            insert_snippet: format!("({} )", d.name),
            cat: d.cat,
            badge,
        });
    }

    for (name, full_doc, cat) in engine.prelude_docs() {
        let (sig, summary) = match full_doc.split_once(" — ") {
            Some((s, d)) => (s.to_string(), d.to_string()),
            None => (full_doc, String::new()),
        };
        let badge = match cat {
            DocCat::SymStats => "Sym",
            DocCat::Eng => "Eng",
            DocCat::ConstElem => "Sci",
            _ => "Math",
        };
        entries.push(HelpEntry {
            title: name.clone(),
            sig,
            summary,
            insert_snippet: format!("({name} )"),
            cat,
            badge,
        });
    }

    for u in UNIT_TABLE {
        entries.push(HelpEntry {
            title: u.pretty.to_string(),
            sig: format!("(u 1 {})  [{}]", u.sym, u.dim.format_signature()),
            summary: format!("{} (ASCII: {})", u.name, u.sym),
            insert_snippet: format!("(u 1 {})", u.sym),
            cat: DocCat::Units,
            badge: "Unit",
        });
    }

    for c in CODATA_TABLE {
        entries.push(HelpEntry {
            title: c.sym.to_string(),
            sig: if c.unit_pretty.is_empty() {
                format!("({})", c.uncertainty)
            } else {
                format!("[{}] ({})", c.unit_pretty, c.uncertainty)
            },
            summary: c.name.to_string(),
            insert_snippet: c.sym.to_string(),
            cat: DocCat::ConstElem,
            badge: "Const",
        });
    }

    for e in PERIODIC_TABLE {
        entries.push(HelpEntry {
            title: format!("{} ({})", e.sym, e.z),
            sig: format!("{} · {} g/mol", e.name, e.mass_u),
            summary: format!("{} · Group {} Period {} — (element '{}) / (molar-mass \"...\")", e.category, e.group, e.period, e.sym),
            insert_snippet: format!("(element '{})", e.sym),
            cat: DocCat::ConstElem,
            badge: "Elem",
        });
    }

    entries
}
