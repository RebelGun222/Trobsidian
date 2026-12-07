//! Internal, read-only snapshot of one already-authorized directory.
//! Does not access the filesystem or confer permission to access a path.
use std::collections::BTreeSet;
use std::sync::Arc;

const MAX_SCANNED: usize = 20_000;
pub const MAX_PAGE: usize = 128;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind { Directory, File, LinkOrOther }

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Entry {
    pub name: String,
    pub kind: Kind,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Error { Cancelled, TooManyEntries, DuplicateName, StaleCursor, InvalidPageSize }

#[derive(Clone, Debug)]
pub struct Cursor {
    snapshot: Arc<()>,
    offset: usize,
}

#[derive(Debug)]
pub struct Page<'a> {
    pub entries: &'a [Entry],
    pub next: Option<Cursor>,
}

pub struct Listing {
    snapshot: Arc<()>,
    entries: Vec<Entry>,
}

// One component from the native enumerator, never user-supplied path text.
fn displayable(name: &str) -> bool {
    !name.is_empty() && name.len() <= 1024 && name != "." && name != ".." &&
        !name.chars().any(|c| c.is_control() || matches!(c, '/' | '\\' | ':')) &&
        ![".obsidian", ".git", ".trash"].iter().any(|hidden| name.eq_ignore_ascii_case(hidden))
}

fn markdown(name: &str) -> bool {
    name.rsplit_once('.').is_some_and(|(stem, ext)|
        !stem.is_empty() && ["md", "markdown"].iter().any(|x| ext.eq_ignore_ascii_case(x)))
}

impl Listing {
    pub fn from_entries<E>(
        input: impl IntoIterator<Item = Result<Entry, E>>,
        cancelled: impl Fn() -> bool,
    ) -> Result<Self, BuildError<E>> {
        let local = |error| BuildError::Policy(error);
        let mut entries = Vec::new();
        let mut seen = BTreeSet::new();
        let mut items = input.into_iter();
        for n in 0..=MAX_SCANNED {
            // Check before reading another item from the native enumerator.
            if cancelled() { return Err(local(Error::Cancelled)); }
            let Some(entry) = items.next() else { break; };
            if n == MAX_SCANNED { return Err(local(Error::TooManyEntries)); }
            let entry = entry.map_err(BuildError::Enumeration)?;
            if !displayable(&entry.name) ||
                !(entry.kind == Kind::Directory || entry.kind == Kind::File && markdown(&entry.name)) {
                continue;
            }
            if !seen.insert(entry.name.clone()) { return Err(local(Error::DuplicateName)); }
            entries.push(entry);
        }
        // Stable across native inventory order. Preserve exact Unicode names.
        entries.sort_unstable_by(|a,b| {
            (a.kind != Kind::Directory).cmp(&(b.kind != Kind::Directory))
                .then_with(|| a.name.cmp(&b.name))
        });
        if cancelled() { return Err(local(Error::Cancelled)); }
        Ok(Self { snapshot: Arc::new(()), entries })
    }

    pub fn page(&self, cursor: Option<&Cursor>, count: usize) -> Result<Page<'_>, Error> {
        if count == 0 || count > MAX_PAGE { return Err(Error::InvalidPageSize); }
        let offset = match cursor {
            None => 0,
            Some(c) if Arc::ptr_eq(&self.snapshot, &c.snapshot) => c.offset,
            Some(_) => return Err(Error::StaleCursor),
        };
        let end = (offset + count).min(self.entries.len());
        let next = (end < self.entries.len()).then(|| Cursor {
            snapshot: Arc::clone(&self.snapshot), offset: end,
        });
        Ok(Page { entries: &self.entries[offset..end], next })
    }
}

#[derive(PartialEq, Eq, Debug)]
pub enum BuildError<E> { Policy(Error), Enumeration(E) }

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    fn entry(name: &str, kind: Kind) -> Entry { Entry { name: name.into(), kind } }
    fn listing(vertices: Vec<Entry>) -> Listing {
        Listing::from_entries(vertices.into_iter().map(Ok::<_, ()>), || false).ok().unwrap()
    }
    fn names<'a>(page: &'a Page<'a>) -> Vec<&'a str> {
        page.entries.iter().map(|item| item.name.as_str()).collect()
    }

    #[test]
    fn folders_first_and_only_markdown_files_visible() {
        let l = listing(vec![
            entry("Идея.markdown", Kind::File), entry("Папка А", Kind::Directory),
            entry("План.MD", Kind::File), entry("index.php", Kind::File),
            entry("Ссылка.md", Kind::LinkOrOther), entry(".OBSIDIAN", Kind::Directory),
            entry("../Снаружи.md", Kind::File), entry(".md", Kind::File),
        ]);
        assert_eq!(names(&l.page(None, 10).unwrap()), ["Папка А", "Идея.markdown", "План.MD"]);
    }

    #[test]
    fn stable_pages_preserve_names_without_gaps_or_duplicates() {
        let data = vec![entry("ё.md", Kind::File), entry("е\u{308}.md", Kind::File), entry("Z", Kind::Directory)];
        let l = listing(data.clone());
        let reverse = listing(data.into_iter().rev().collect());
        let first = l.page(None, 2).unwrap();
        let rest = l.page(first.next.as_ref(), 2).unwrap();
        assert_eq!(names(&first), ["Z", "е\u{308}.md"]);
        assert_eq!(names(&rest), ["ё.md"]);
        assert!(rest.next.is_none());
        assert_eq!(names(&first), names(&reverse.page(None, 2).unwrap()));
    }

    #[test]
    fn cursor_cannot_be_reused_in_a_different_directory_or_after_refresh() {
        let files = vec![entry("A.md", Kind::File), entry("B.md", Kind::File)];
        let l = listing(files.clone());
        let another = listing(files);
        let first = l.page(None, 1).unwrap();
        assert_eq!(another.page(first.next.as_ref(), 1).unwrap_err(), Error::StaleCursor);
        assert_eq!(names(&l.page(first.next.as_ref(), 1).unwrap()), ["B.md"]);
    }

    #[test]
    fn empty_directory_has_no_cursor_and_bad_page_sizes_fail() {
        let l = listing(vec![]);
        assert!(l.page(None, 1).unwrap().next.is_none());
        assert!(l.page(None, 1).unwrap().entries.is_empty());
        for n in [0, MAX_PAGE + 1, usize::MAX] {
            assert_eq!(l.page(None, n).unwrap_err(), Error::InvalidPageSize);
        }
    }

    #[test]
    fn cancellation_stops_before_reading_another_entry() {
        let reads = Cell::new(0);
        let input = std::iter::from_fn(|| {
            reads.set(reads.get() + 1);
            Some(Ok::<_, ()>(entry("ignored.php", Kind::File)))
        });
        let result = Listing::from_entries(input, || reads.get() == 3);
        assert_eq!(reads.get(), 3);
        assert_eq!(result.err(), Some(BuildError::Policy(Error::Cancelled)));
    }

    #[test]
    fn listing_never_publishes_partial_data_on_error_or_limit() {
        let data = [Ok(entry("A.md", Kind::File)), Err("native read failed")];
        assert_eq!(Listing::from_entries(data, || false).err(),
            Some(BuildError::Enumeration("native read failed")));
        let too_many = (0..=MAX_SCANNED).map(|_| Ok::<_, ()>(entry("ignored.php", Kind::File)));
        assert_eq!(Listing::from_entries(too_many, || false).err(),
            Some(BuildError::Policy(Error::TooManyEntries)));
        let duplicate = [Ok::<_, ()>(entry("A.md", Kind::File)), Ok(entry("A.md", Kind::File))];
        assert_eq!(Listing::from_entries(duplicate, || false).err(),
            Some(BuildError::Policy(Error::DuplicateName)));
    }
}
