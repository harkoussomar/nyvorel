//! Fingerprint the readable OpenSSH config and all current Include matches.
use std::collections::{hash_map::DefaultHasher, BTreeSet};
use std::ffi::{CStr, CString};
use std::fs;
use std::hash::{Hash, Hasher};
use std::io::Read;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

const MAX_FILES: usize = 128;
const MAX_FILE_BYTES: u64 = 1 << 20;

fn include_tokens(line: &str) -> Option<Vec<String>> {
    let line = line.trim_start();
    let boundary = line
        .find(|ch: char| ch.is_whitespace() || ch == '=')
        .unwrap_or(line.len());
    if !line[..boundary].eq_ignore_ascii_case("include") {
        return Some(Vec::new());
    }
    let args = line[boundary..].trim_start();
    let args = args.strip_prefix('=').unwrap_or(args);
    let mut tokens = Vec::new();
    let mut token = String::new();
    let mut quoted = false;
    for ch in args.chars() {
        match ch {
            '"' => quoted = !quoted,
            '#' if !quoted => break,
            '\\' | '\'' => return None,
            ch if ch.is_whitespace() && !quoted => {
                if !token.is_empty() {
                    tokens.push(std::mem::take(&mut token));
                }
            }
            ch => token.push(ch),
        }
    }
    if !token.is_empty() {
        tokens.push(token);
    }
    if quoted || tokens.is_empty() {
        return None;
    }
    Some(tokens)
}

fn matches(pattern: &Path) -> Option<Vec<PathBuf>> {
    let pattern = CString::new(pattern.as_os_str().as_bytes()).ok()?;
    let mut result: libc::glob_t = unsafe { std::mem::zeroed() };
    let status = unsafe { libc::glob(pattern.as_ptr(), libc::GLOB_ERR, None, &mut result) };
    let paths = if status == libc::GLOB_NOMATCH {
        Some(Vec::new())
    } else if status == 0 && result.gl_pathc <= MAX_FILES {
        Some(
            (0..result.gl_pathc)
                .map(|index| unsafe {
                    let value = CStr::from_ptr(*result.gl_pathv.add(index));
                    PathBuf::from(std::ffi::OsStr::from_bytes(value.to_bytes()))
                })
                .collect(),
        )
    } else {
        None
    };
    unsafe { libc::globfree(&mut result) };
    paths
}

pub fn fingerprint(config: &Path, include_base: &Path) -> Option<u64> {
    let mut seen = BTreeSet::new();
    let mut pending = vec![config.to_path_buf()];
    let mut hasher = DefaultHasher::new();
    while let Some(path) = pending.pop() {
        if !seen.insert(path.clone()) {
            continue;
        }
        if seen.len() > MAX_FILES || !path.is_file() {
            return None;
        }
        let mut data = String::new();
        fs::File::open(&path)
            .ok()?
            .take(MAX_FILE_BYTES + 1)
            .read_to_string(&mut data)
            .ok()?;
        if data.len() as u64 > MAX_FILE_BYTES {
            return None;
        }
        path.hash(&mut hasher);
        fs::canonicalize(&path).ok()?.hash(&mut hasher);
        data.hash(&mut hasher);
        for line in data.lines() {
            for pattern in include_tokens(line)? {
                if pattern.contains(['~', '%', '$']) {
                    return None;
                }
                let pattern = include_base.join(pattern);
                let mut paths = matches(&pattern)?;
                paths.sort();
                paths.hash(&mut hasher);
                pending.extend(paths.into_iter().rev());
                if pending.len() > MAX_FILES {
                    return None;
                }
            }
        }
    }
    Some(hasher.finish())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn additions_edits_and_removed_includes_invalidate_the_tree() {
        let root =
            std::env::temp_dir().join(format!("arch-remote-ssh-tree-{}", std::process::id()));
        fs::create_dir_all(root.join("drop-in")).unwrap();
        let config = root.join("sshd_config");
        fs::write(
            &config,
            "Include \"drop-in/*.conf\" # OpenSSH configuration\n",
        )
        .unwrap();
        let initial = fingerprint(&config, &root).unwrap();
        let dropin = root.join("drop-in/10-test.conf");
        fs::write(&dropin, "Include nested.conf\n").unwrap();
        let added = fingerprint(&config, &root).unwrap();
        assert_ne!(initial, added);
        fs::write(root.join("nested.conf"), "PasswordAuthentication no\n").unwrap();
        let nested = fingerprint(&config, &root).unwrap();
        assert_ne!(added, nested);
        fs::write(root.join("nested.conf"), "PasswordAuthentication yes\n").unwrap();
        assert_ne!(nested, fingerprint(&config, &root).unwrap());
        fs::remove_file(dropin).unwrap();
        assert_eq!(initial, fingerprint(&config, &root).unwrap());
        fs::remove_dir_all(root).unwrap();
    }
}
