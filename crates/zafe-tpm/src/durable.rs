use std::{
    ffi::OsString,
    fs, io,
    path::{Path, PathBuf},
};

pub fn temp_path(path: &Path) -> PathBuf {
    let mut name = path.file_name().map(OsString::from).unwrap_or_default();
    name.push(".tmp");
    path.with_file_name(name)
}

pub fn write(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let tmp = temp_path(path);
    {
        let mut file = fs::File::create(&tmp)?;
        io::Write::write_all(&mut file, bytes)?;
        file.sync_all()?;
    }
    replace(&tmp, path)
}

pub fn create_new(path: &Path, bytes: &[u8]) -> io::Result<bool> {
    static CREATING: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = CREATING.lock().unwrap_or_else(|e| e.into_inner());
    if path.exists() {
        return Ok(false);
    }
    write(path, bytes).map(|()| true)
}

pub fn remove(path: &Path) -> io::Result<()> {
    fs::remove_file(path)?;
    sync_dir(path)
}

pub fn replace(from: &Path, to: &Path) -> io::Result<()> {
    rename_through(from, to)?;
    sync_dir(to)
}

#[cfg(not(windows))]
fn rename_through(from: &Path, to: &Path) -> io::Result<()> {
    fs::rename(from, to)
}

#[cfg(windows)]
fn rename_through(from: &Path, to: &Path) -> io::Result<()> {
    fs::rename(from, to)?;
    fs::OpenOptions::new().write(true).open(to)?.sync_all()
}

#[cfg(unix)]
pub fn sync_dir(path: &Path) -> io::Result<()> {
    match path.parent() {
        Some(dir) if !dir.as_os_str().is_empty() => fs::File::open(dir)?.sync_all(),
        _ => fs::File::open(".")?.sync_all(),
    }
}

#[cfg(not(unix))]
pub fn sync_dir(_path: &Path) -> io::Result<()> {
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::temp_path;

    #[test]
    fn writes_replace_and_removes_delete() {
        let dir = std::env::temp_dir().join(format!("zafe-durable-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("f.bin");
        super::write(&path, b"one").unwrap();
        super::write(&path, b"two").unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), b"two");
        assert!(!temp_path(&path).exists());
        assert_eq!(temp_path(&path), dir.join("f.bin.tmp"));
        assert_ne!(
            temp_path(&dir.join("anchored.bin")),
            temp_path(&dir.join("anchored.key"))
        );
        assert!(!super::create_new(&path, b"three").unwrap());
        super::remove(&path).unwrap();
        assert!(!path.exists());
        assert!(super::create_new(&path, b"four").unwrap());
        assert_eq!(std::fs::read(&path).unwrap(), b"four");
        std::fs::remove_dir_all(dir).unwrap();
    }
}
