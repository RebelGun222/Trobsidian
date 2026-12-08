use super::{MAX_NOTE_PATH_BYTES, MAX_VAULT_DEPTH, VaultRead, markdown_name, open_child_directory,
    open_note_handle, valid_segment};
use cap_std::fs::Dir;
use serde::Serialize;
use std::io;

pub const MAX_TREE_ENTRIES: usize = 512;
pub const MAX_TREE_JSON_BYTES: usize = 128 * 1024;

#[derive(Debug, Serialize)]
pub struct NoteTree {
    pub items: Vec<NoteTreeItem>,
    pub partial: bool,
}

#[derive(Debug, Serialize)]
pub struct NoteTreeItem {
    pub id: String,
    pub label: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub children: Option<Vec<NoteTreeItem>>,
}

impl VaultRead {
    pub fn list_notes(&self) -> io::Result<NoteTree> {
        let mut budget = Budget {
            entries_left: MAX_TREE_ENTRIES,
            wire_left: MAX_TREE_JSON_BYTES - 64,
            partial: false,
        };
        let items = walk(&self.0, "", 0, &mut budget)?;
        Ok(NoteTree { items, partial: budget.partial })
    }
}

struct Budget {
    entries_left: usize,
    wire_left: usize,
    partial: bool,
}

fn walk(dir: &Dir, prefix: &str, depth: usize, budget: &mut Budget) -> io::Result<Vec<NoteTreeItem>> {
    let mut candidates = Vec::new();
    for entry in dir.entries()? {
        if budget.entries_left == 0 || budget.wire_left <= 64 {
            budget.partial = true;
            break;
        }
        budget.entries_left -= 1;
        let Ok(entry) = entry else { budget.partial = true; continue };
        let Ok(name) = entry.file_name().into_string() else { continue };
        if !valid_segment(&name) {
            continue;
        }
        let Ok(kind) = entry.file_type() else { budget.partial = true; continue };
        if kind.is_symlink() || !(kind.is_dir() || kind.is_file() && markdown_name(&name)) {
            continue;
        }
        candidates.push((!kind.is_dir(), name.to_lowercase(), name));
    }
    candidates.sort_unstable();
    let mut items = Vec::new();
    for (is_file, _, name) in candidates {
        let relative = format!("{prefix}{name}");
        // Names exclude characters that require JSON escaping. This leaves 64 bytes
        // per entry for brackets, keys, id prefix, whitespace-free punctuation, etc.
        let charge = relative.len() + name.len() + 64;
        if relative.len() > MAX_NOTE_PATH_BYTES || charge > budget.wire_left
            || (!is_file && depth == MAX_VAULT_DEPTH)
        {
            budget.partial = true;
            continue;
        }
        if is_file {
            match open_note_handle(dir, &name) {
                Ok(_) => {}
                Err(e) if e.kind() == io::ErrorKind::InvalidInput => continue,
                Err(_) => { budget.partial = true; continue; }
            }
            budget.wire_left -= charge;
            items.push(NoteTreeItem { id: format!("n:{relative}"), label: name, children: None });
        } else {
            let child = match open_child_directory(dir, &name) {
                Ok(child) => child,
                Err(e) if e.kind() == io::ErrorKind::InvalidInput => continue,
                Err(_) => { budget.partial = true; continue; }
            };
            budget.wire_left -= charge;
            let children = walk(&child, &format!("{relative}/"), depth + 1, budget)
                .unwrap_or_else(|_| { budget.partial = true; Vec::new() });
            items.push(NoteTreeItem { id: format!("d:{relative}"), label: name, children: Some(children) });
        }
    }
    Ok(items)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tests::select;
    use serde_json::json;
    use std::fs;
    use tempfile::TempDir;

    #[test]
    fn tree_uses_selected_folder_and_preserves_exact_relative_paths() {
        let project = TempDir::new().unwrap();
        let vault = TempDir::new().unwrap();
        fs::write(project.path().join("Только проект.md"), "# wrong root").unwrap();
        for folder in ["Папка А", "Папка Б", "пустая", ".obsidian"] {
            fs::create_dir(vault.path().join(folder)).unwrap();
        }
        for file in ["Папка А/Заметка.MD", "Папка Б/Заметка.MD",
            "начало.markdown", "image.png", ".obsidian/settings.md", ".private.md"] {
            fs::write(vault.path().join(file), [0xff]).unwrap();
        }
        let notes = select(vault.path());
        let reply = serde_json::to_value(notes.list_notes().unwrap()).unwrap();
        assert_eq!(reply, json!({
            "items": [
                {"id":"d:Папка А","label":"Папка А","children":[{"id":"n:Папка А/Заметка.MD","label":"Заметка.MD"}]},
                {"id":"d:Папка Б","label":"Папка Б","children":[{"id":"n:Папка Б/Заметка.MD","label":"Заметка.MD"}]},
                {"id":"d:пустая","label":"пустая","children":[]},
                {"id":"n:начало.markdown","label":"начало.markdown"}
            ],
            "partial":false,
        }));
    }

    #[test]
    fn tree_stops_at_total_scan_budget_and_marks_partial() {
        let vault = TempDir::new().unwrap();
        for i in 0..MAX_TREE_ENTRIES + 6 {
            fs::write(vault.path().join(format!("{i:04}.md")), "").unwrap();
        }
        let tree = select(vault.path()).list_notes().unwrap();
        assert!(tree.partial);
        assert!(tree.items.len() > 0 && tree.items.len() <= MAX_TREE_ENTRIES);
        assert!(tree.items.windows(2).all(|pair| pair[0].label < pair[1].label));
    }

    #[test]
    fn tree_uses_shared_depth_limit_and_keeps_discoverable_parent() {
        let vault = TempDir::new().unwrap();
        let mut path = vault.path().to_owned();
        for _ in 0..12 {
            path.push("д");
            fs::create_dir(&path).unwrap();
        }
        fs::write(path.join("At limit.md"), "").unwrap();
        let beyond = path.join("more");
        fs::create_dir(&beyond).unwrap();
        fs::write(beyond.join("Too deep.md"), "").unwrap();
        let tree = select(vault.path()).list_notes().unwrap();
        let wire = serde_json::to_string(&tree).unwrap();
        assert!(tree.partial);
        assert!(wire.contains("At limit.md"));
        assert!(!wire.contains("Too deep.md"));
    }

    #[test]
    fn tree_keeps_wire_budget_with_long_unicode_names() {
        let vault = TempDir::new().unwrap();
        for i in 0..MAX_TREE_ENTRIES - 2 {
            fs::write(vault.path().join(format!("{i:04}-{}.md", "ъ".repeat(90))), "").unwrap();
        }
        let tree = select(vault.path()).list_notes().unwrap();
        assert!(tree.partial);
        assert!(tree.items.len() > 0);
        assert!(serde_json::to_vec(&tree).unwrap().len() <= MAX_TREE_JSON_BYTES);
    }

    #[test]
    fn empty_tree_is_not_partial() {
        let vault = TempDir::new().unwrap();
        let tree = select(vault.path()).list_notes().unwrap();
        assert!(!tree.partial);
        assert!(tree.items.is_empty());
    }
}
