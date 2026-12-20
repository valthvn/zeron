//! The focused editor's caret box, for Zeron's optional smooth caret overlay.
//!
//! zgx draws the editor's own caret. While Settings → Appearance → Smooth
//! typing is on, the composer makes that caret transparent and draws a small
//! overlay that glides to each new place; it asks this host function where the
//! caret is, relative to the editor's own box.

use crate::plugins::json_value;
use serde_json::json;
use zgx::widgets::WeakUi;
use zgx_script::{ScriptHost, Value};

pub fn install(host: &ScriptHost, ui: WeakUi) {
    host.function("composer.caret_box", move |_| {
        let Some(ui) = ui.upgrade() else {
            return Value::Nil;
        };
        let Some(editor) = ui.focused_editor() else {
            return Value::Nil;
        };
        let (anchor, focus) = editor.selection();
        if anchor != focus || editor.editor.borrow().preedit().is_some() {
            return Value::Nil;
        }
        let scene = ui.scene.borrow();
        if !scene.contains(editor.node) || !scene.contains(editor.caret) {
            return Value::Nil;
        }
        let root = scene.transformed_bounds(editor.node);
        let caret = scene.transformed_bounds(editor.caret);
        if caret.height <= 0. || caret.width <= 0. {
            return Value::Nil;
        }
        json_value(&json!({
            "x": caret.x - root.x,
            "y": caret.y - root.y,
            "width": caret.width,
            "height": caret.height,
        }))
    });
}
