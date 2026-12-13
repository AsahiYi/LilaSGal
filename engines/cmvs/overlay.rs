//! [Codex 2026-12-14] Per-session cache for read-only game content.
//! Keep original canonical paths for sandbox and save identity checks.
use cmvs_core::host::filesystem::{File, HostFs, Metadata, OpenOptions, StdFs};
use std::{io, path::{Path, PathBuf}};

pub struct Overlay {
    pub root: PathBuf,
    pub cache: PathBuf,
}

impl Overlay {
    fn mapped<'a>(&self, path: &'a Path) -> std::borrow::Cow<'a, Path> {
        if let Ok(rel) = path.strip_prefix(&self.root)
            && (rel == Path::new("data/pack/start.ps3") || rel == Path::new("data/pack/script.cpz")) {
            return self.cache.join(rel.file_name().unwrap()).into();
        }
        path.into()
    }
}

impl HostFs for Overlay {
    fn aria_cache(&self) -> Option<&Path> { Some(&self.cache) }
    fn open(&self, path: &Path, options: &OpenOptions) -> io::Result<File> {
        if options.write || options.create || options.create_new || options.truncate {
            if path.starts_with(&self.root) { return Err(io::ErrorKind::PermissionDenied.into()); }
            return StdFs.open(path, options);
        }
        StdFs.open(&self.mapped(path), options)
    }
    fn metadata(&self, path: &Path) -> io::Result<Metadata> { StdFs.metadata(&self.mapped(path)) }
    fn symlink_metadata(&self, path: &Path) -> io::Result<Metadata> { StdFs.symlink_metadata(path) }
    fn try_exists(&self, path: &Path) -> io::Result<bool> { StdFs.try_exists(path) }
    fn canonicalize(&self, path: &Path) -> io::Result<PathBuf> { StdFs.canonicalize(path) }
    fn absolute(&self, path: &Path) -> io::Result<PathBuf> { StdFs.absolute(path) }
    fn create_dir_all(&self, path: &Path) -> io::Result<()> {
        if path.starts_with(&self.root) { return Err(io::ErrorKind::PermissionDenied.into()); }
        StdFs.create_dir_all(path)
    }
    fn remove_file(&self, path: &Path) -> io::Result<()> {
        if path.starts_with(&self.root) { return Err(io::ErrorKind::PermissionDenied.into()); }
        StdFs.remove_file(path)
    }
    fn rename(&self, from: &Path, to: &Path) -> io::Result<()> {
        if from.starts_with(&self.root) || to.starts_with(&self.root) { return Err(io::ErrorKind::PermissionDenied.into()); }
        StdFs.rename(from, to)
    }
    fn session_id(&self) -> u32 { StdFs.session_id() }
    fn read_dir_names(&self, path: &Path) -> io::Result<Option<Vec<std::ffi::OsString>>> {
        StdFs.read_dir_names(path)
    }
}
