mod tree;
pub use tree::{MAX_TREE_ENTRIES, MAX_TREE_JSON_BYTES, NoteTree, NoteTreeItem};
use cap_fs_ext::{DirExt, FollowSymlinks, MetadataExt, OpenOptionsFollowExt};
#[cfg(unix)]
use cap_fs_ext::OpenOptionsSyncExt;
use cap_std::fs::{Dir, File, Metadata, OpenOptions};
use std::io::{self, Read};

pub const MAX_NOTE_BYTES: usize = 512 * 1024;
const MAX_NOTE_PATH_BYTES: usize = 3800;
const MAX_VAULT_DEPTH: usize = 12;

#[derive(Debug)]
pub enum ReadError {
    InvalidPath,
    TooLarge,
    InvalidUtf8,
    Io(io::Error),
}

pub struct VaultRead(Dir);

impl VaultRead {
    pub fn from_selected_directory(root: Dir) -> Self {
        Self(root)
    }

    pub fn read_markdown(&self, relative: &str) -> Result<String, ReadError> {
        let segments = note_path(relative)?;
        let (file, parents) = segments.split_last().ok_or(ReadError::InvalidPath)?;
        let mut current = self.0.try_clone().map_err(ReadError::Io)?;
        for part in parents {
            current = open_child_directory(&current, part).map_err(ReadError::Io)?;
        }
        let (opened, metadata) = open_note_handle(&current, file).map_err(ReadError::Io)?;
        if metadata.len() > MAX_NOTE_BYTES as u64 {
            return Err(ReadError::TooLarge);
        }
        let mut bytes = Vec::with_capacity(metadata.len() as usize);
        opened.take(MAX_NOTE_BYTES as u64 + 1).read_to_end(&mut bytes).map_err(ReadError::Io)?;
        if bytes.len() > MAX_NOTE_BYTES {
            return Err(ReadError::TooLarge);
        }
        String::from_utf8(bytes).map_err(|_| ReadError::InvalidUtf8)
    }
}

fn not_regular() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidInput, "expected ordinary vault entry")
}

fn open_child_directory(parent: &Dir, part: &str) -> io::Result<Dir> {
    let metadata = parent.symlink_metadata(part)?;
    if !metadata.is_dir() || is_link(&metadata) {
        return Err(not_regular());
    }
    let dir = parent.open_dir_nofollow(part)?;
    if is_link(&dir.dir_metadata()?) {
        return Err(not_regular());
    }
    Ok(dir)
}

fn open_note_handle(parent: &Dir, file: &str) -> io::Result<(File, Metadata)> {
    let metadata = parent.symlink_metadata(file)?;
    if !metadata.is_file() || is_link(&metadata) {
        return Err(not_regular());
    }
    let mut options = OpenOptions::new();
    options.read(true).follow(FollowSymlinks::No);
    #[cfg(unix)]
    options.nonblock(true);
    let opened = parent.open_with(file, &options)?;
    let metadata = opened.metadata()?;
    if !metadata.is_file() || is_link(&metadata) || metadata.nlink() != 1 {
        return Err(not_regular());
    }
    Ok((opened, metadata))
}

fn is_link(meta: &Metadata) -> bool {
    if meta.is_symlink() {
        return true;
    }
    #[cfg(windows)]
    {
        use cap_fs_ext::OsMetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        if meta.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return true;
        }
    }
    false
}

fn valid_segment(segment: &str) -> bool {
    if segment.is_empty()
        || segment.starts_with(['.', ' '])
        || segment.ends_with(['.', ' '])
        || segment.chars().any(|c| c.is_control() || r#"\:*?"<>|"#.contains(c))
    {
        return false;
    }
    let stem = segment.split('.').next().unwrap_or_default().trim_end_matches(' ').to_ascii_uppercase();
    if matches!(stem.as_str(), "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$") {
        return false;
    }
    !stem.strip_prefix("COM").or_else(|| stem.strip_prefix("LPT")).is_some_and(|suffix| {
        let mut suffix = suffix.chars();
        suffix.next().is_some_and(|c| c.is_ascii_digit() || matches!(c, '¹' | '²' | '³'))
            && suffix.next().is_none()
    })
}

fn markdown_name(name: &str) -> bool {
    name.rsplit_once('.').is_some_and(|(_, ext)| {
        ext.eq_ignore_ascii_case("md") || ext.eq_ignore_ascii_case("markdown")
    })
}

fn note_path(path: &str) -> Result<Vec<&str>, ReadError> {
    if path.len() > MAX_NOTE_PATH_BYTES {
        return Err(ReadError::InvalidPath);
    }
    let segments: Vec<_> = path.split('/').collect();
    if segments.len() > MAX_VAULT_DEPTH + 1 || !segments.iter().all(|part| valid_segment(part)) {
        return Err(ReadError::InvalidPath);
    }
    if !segments.last().is_some_and(|part| markdown_name(part)) {
        return Err(ReadError::InvalidPath);
    }
    Ok(segments)
}

#[cfg(test)]
mod tests {
    use super::*;
    use cap_std::ambient_authority;
    use std::{fs, path::Path};
    use tempfile::TempDir;

    pub(super) fn select(path: &Path) -> VaultRead {
        VaultRead::from_selected_directory(Dir::open_ambient_dir(path, ambient_authority()).unwrap())
    }

    #[test]
    fn exact_note_in_selected_folder_not_project() {
        let vault = TempDir::new().unwrap();
        let project = TempDir::new().unwrap();
        for (root, bytes) in [
            (vault.path(), "\u{feff}# Кириллица\r\n\r\nПривет 🙂\r\n"),
            (project.path(), "# Другой проект\n"),
        ] {
            fs::create_dir(root.join("Папка")).unwrap();
            fs::write(root.join("Папка/Заметка.MD"), bytes).unwrap();
        }
        let notes = select(vault.path());
        let expected = fs::read(vault.path().join("Папка/Заметка.MD")).unwrap();
        assert_eq!(notes.read_markdown("Папка/Заметка.MD").unwrap().as_bytes(), expected);
    }

    #[test]
    fn rejects_non_note_and_non_portable_paths() {
        let root = TempDir::new().unwrap();
        let notes = select(root.path());
        for path in ["../secret.md", "C:/note.md", r"C:\note.md", "/note.md",
            ".obsidian/settings.md", "file.md:stream", "dir//note.md", "dir/./note.md",
            "CON.md", "LPT¹.md", "photo.png", r"Папка\Заметка.md"] {
            assert!(matches!(notes.read_markdown(path), Err(ReadError::InvalidPath)), "{path:?}");
        }
    }

    #[test]
    fn checks_byte_limit_and_utf8_without_altering_file() {
        let root = TempDir::new().unwrap();
        fs::write(root.path().join("limit.md"), vec![b'a'; MAX_NOTE_BYTES]).unwrap();
        fs::write(root.path().join("too-big.md"), vec![b'a'; MAX_NOTE_BYTES + 1]).unwrap();
        fs::write(root.path().join("invalid.md"), [0xff, 0x0d]).unwrap();
        let notes = select(root.path());
        assert_eq!(notes.read_markdown("limit.md").unwrap().len(), MAX_NOTE_BYTES);
        assert!(matches!(notes.read_markdown("too-big.md"), Err(ReadError::TooLarge)));
        assert!(matches!(notes.read_markdown("invalid.md"), Err(ReadError::InvalidUtf8)));
        assert_eq!(fs::read(root.path().join("invalid.md")).unwrap(), [0xff, 0x0d]);
    }

    #[test]
    fn missing_and_directory_are_not_notes() {
        let root = TempDir::new().unwrap();
        fs::create_dir(root.path().join("folder.md")).unwrap();
        let notes = select(root.path());
        assert!(matches!(notes.read_markdown("missing.md"), Err(ReadError::Io(e)) if e.kind()==io::ErrorKind::NotFound));
        assert!(matches!(notes.read_markdown("folder.md"), Err(ReadError::Io(_))));
    }

    #[test]
    fn rejects_hard_linked_notes() {
        let root = TempDir::new().unwrap();
        let other = TempDir::new().unwrap();
        let original = other.path().join("elsewhere.md");
        fs::write(&original, "# other").unwrap();
        fs::hard_link(original, root.path().join("alias.md")).unwrap();
        let notes = select(root.path());
        assert!(matches!(notes.read_markdown("alias.md"), Err(ReadError::Io(_))));
        assert!(notes.list_notes().unwrap().items.is_empty());
    }

    #[cfg(unix)]
    #[test]
    fn does_not_follow_links_inside_or_outside_root() {
        use std::os::unix::fs::symlink;
        let root = TempDir::new().unwrap();
        let outside = TempDir::new().unwrap();
        fs::write(root.path().join("ordinary.md"), "# safe").unwrap();
        fs::write(outside.path().join("elsewhere.md"), "# other").unwrap();
        symlink("ordinary.md", root.path().join("same-root.md")).unwrap();
        symlink(outside.path(), root.path().join("elsewhere")).unwrap();
        let notes = select(root.path());
        assert_eq!(notes.read_markdown("ordinary.md").unwrap(), "# safe");
        assert!(matches!(notes.read_markdown("same-root.md"), Err(ReadError::Io(_))));
        assert!(matches!(notes.read_markdown("elsewhere/elsewhere.md"), Err(ReadError::Io(_))));
        let names: Vec<_> = notes.list_notes().unwrap().items.into_iter().map(|n| n.label).collect();
        assert_eq!(names, ["ordinary.md"]);
    }
    #[cfg(windows)]
    #[test]
    fn refuses_junctions_even_for_a_markdown_file() {
        let root = TempDir::new().unwrap();
        let other = TempDir::new().unwrap();
        fs::write(other.path().join("elsewhere.md"), "# other").unwrap();
        let link = root.path().join("junction");
        let status = std::process::Command::new("powershell.exe")
            .args(["-NoProfile", "-NonInteractive", "-Command",
                "$ErrorActionPreference='Stop'; New-Item -ItemType Junction -Path $env:TROB_TEST_LINK -Target $env:TROB_TEST_TARGET | Out-Null"])
            .env("TROB_TEST_LINK", &link)
            .env("TROB_TEST_TARGET", other.path())
            .status().unwrap();
        assert!(status.success(), "could not create the synthetic junction");
        let notes = select(root.path());
        assert!(matches!(notes.read_markdown("junction/elsewhere.md"), Err(ReadError::Io(_))));
        assert!(notes.list_notes().unwrap().items.is_empty());
    }
}
