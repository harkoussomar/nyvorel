use nyvorel_backup_recovery::{actions, root_common::{Lock, Paths}};
use serde_json::{json, Value};
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

fn command(dir: &Path, name: &str, body: &str) {
    let path = dir.join(name);
    fs::write(&path, format!("#!/bin/sh\n{body}\n")).unwrap();
    fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
}

#[test]
fn eject_distinguishes_unknown_from_unmounted() {
    let root = std::env::temp_dir().join(format!("nyvorel-eject-test-{}", std::process::id()));
    let bin = root.join("bin");
    let mountpoint = root.join("drive");
    fs::create_dir_all(&bin).unwrap();
    fs::create_dir_all(&mountpoint).unwrap();
    let original_path = std::env::var_os("PATH").unwrap_or_default();
    let path = std::env::join_paths(
        std::iter::once(bin.clone()).chain(std::env::split_paths(&original_path)),
    ).unwrap();
    std::env::set_var("PATH", path);
    std::env::set_var("NYVOREL_BACKUP_TEST_ROOT", &root);
    let paths = Paths::new();
    fs::create_dir_all(paths.config().parent().unwrap()).unwrap();
    fs::write(paths.config(), serde_json::to_vec(&json!({
        "user": "test", "backup_uuid": "test-disk", "mountpoint": mountpoint,
        "notifications": {"enabled": false},
    })).unwrap()).unwrap();
    let uuid_dir = paths.at("/dev/disk/by-uuid");
    fs::create_dir_all(&uuid_dir).unwrap();
    fs::write(uuid_dir.join("test-disk"), "").unwrap();

    let unmount_log = root.join("unmount-called");
    std::env::set_var("NYVOREL_TEST_UNMOUNT_LOG", &unmount_log);
    command(&bin, "systemctl", r#"
        case "$1" in
          is-active) printf 'inactive\n'; exit 3 ;;
          show)
            case "$NYVOREL_TEST_EJECT" in
              unknown-job) exit 1 ;;
              queued-job) printf 'LoadState=loaded\nActiveState=inactive\nJob=12\n' ;;
              *) printf 'LoadState=loaded\nActiveState=inactive\nJob=\n' ;;
            esac ;;
          *) exit 1 ;;
        esac
    "#);
    command(&bin, "mountpoint", r#"
        case "$NYVOREL_TEST_EJECT" in
          probe-error) exit 1 ;;
          probe-timeout) exit 124 ;;
          already-unmounted) exit 32 ;;
          post-error) [ ! -f "$NYVOREL_TEST_UNMOUNT_LOG" ] || exit 1 ;;
          mounted) [ ! -f "$NYVOREL_TEST_UNMOUNT_LOG" ] || exit 32 ;;
        esac
        exit 0
    "#);
    command(&bin, "findmnt", "printf 'test-disk\n'");
    command(&bin, "lsblk", "printf 'test-parent\\n'");
    command(&bin, "smartctl", "printf 'Self-test execution status: completed\n'");
    command(&bin, "sync", "exit 0");
    command(&bin, "umount", r#": > "$NYVOREL_TEST_UNMOUNT_LOG""#);

    for (scenario, expected_error, unmount_called) in [
        ("probe-error", "mountpoint exit 1", false),
        ("probe-timeout", "mountpoint exit 124", false),
        ("unknown-job", "Could not verify the state", false),
        ("queued-job", "queued work", false),
        ("already-unmounted", "", false),
        ("post-error", "mountpoint exit 1", true),
        ("mounted", "", true),
    ] {
        let _ = fs::remove_file(&unmount_log);
        std::env::set_var("NYVOREL_TEST_EJECT", scenario);
        let result = actions::run_action(&paths, "eject");
        assert_eq!(unmount_log.exists(), unmount_called, "{scenario}: {result:?}");
        let outcome: Value = serde_json::from_slice(&fs::read(paths.state("action-eject.json")).unwrap()).unwrap();
        assert_eq!(outcome["action"], "eject");
        assert!(outcome["started_usec"].as_u64().unwrap_or(0) > 0);
        if expected_error.is_empty() {
            assert!(result.is_ok(), "{scenario}: {result:?}");
            assert_eq!(outcome["state"], "success");
        } else {
            assert!(result.unwrap_err().contains(expected_error), "{scenario}");
            assert_eq!(outcome["state"], "failed");
            assert!(outcome["message"].as_str().unwrap().contains(expected_error));
        }
    }
    let _storage = Lock::acquire(&paths.at("/run/backup-recovery/storage.lock"), true).unwrap();
    assert!(actions::hold_scheduled_storage(&paths).unwrap_err().contains("Cannot lock backup storage"));
    assert!(actions::run_action(&paths, "eject").unwrap_err().contains("cannot lock backup storage"));

    std::env::set_var("PATH", original_path);
    for name in ["NYVOREL_BACKUP_TEST_ROOT", "NYVOREL_TEST_UNMOUNT_LOG", "NYVOREL_TEST_EJECT"] {
        std::env::remove_var(name);
    }
    fs::remove_dir_all(&root).unwrap();
}
