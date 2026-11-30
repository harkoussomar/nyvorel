//! Read-only SSH configuration evidence for a specific connection context.
use serde::Serialize;
use serde_json::{json, Map, Value};
use std::fs;
use std::io::Read;
use std::net::{IpAddr, Ipv4Addr};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

use crate::{atomic_json, home, now, process, read_json, ssh_config_tree, sshd_effective, Flock};

const CONFIG: &str = "/etc/ssh/sshd_config";
const DROPIN: &str = "/etc/ssh/sshd_config.d/99-remote.conf";
const PROOF_MAX_AGE: f64 = 3600.0;
const FAILURE_MAX_AGE: f64 = 90.0;
const PROOF_VERSION: u8 = 2;

#[derive(Serialize)]
struct ConnectionContext<'a> {
    scope: &'static str,
    user: &'a str,
    source: IpAddr,
    destination: IpAddr,
    port: u16,
    peer_name: &'a str,
}

impl<'a> ConnectionContext<'a> {
    fn from_tailnet(user: &'a str, tailnet: &'a Value) -> Option<Self> {
        if user.is_empty()
            || !user
                .bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || b"._-".contains(&byte))
        {
            return None;
        }
        if tailnet["connected"] == true {
            let phone = &tailnet["phone"];
            for (key, ipv4) in [("ipv4", true), ("ipv6", false)] {
                let destination = tailnet[key]
                    .as_str()
                    .and_then(|ip| ip.parse::<IpAddr>().ok());
                let source = phone["addresses"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|ip| ip.as_str()?.parse::<IpAddr>().ok())
                    .find(|ip| ip.is_ipv4() == ipv4 && !ip.is_unspecified() && !ip.is_loopback());
                if let (Some(source), Some(destination)) = (source, destination) {
                    if destination.is_ipv4() == ipv4
                        && !destination.is_unspecified()
                        && !destination.is_loopback()
                    {
                        return Some(Self {
                            scope: "tailnet-phone",
                            user,
                            source,
                            destination,
                            port: 22,
                            peer_name: phone["hostname"].as_str().unwrap_or(""),
                        });
                    }
                }
            }
        }
        let loopback = IpAddr::V4(Ipv4Addr::LOCALHOST);
        Some(Self {
            scope: "loopback",
            user,
            source: loopback,
            destination: loopback,
            port: 22,
            peer_name: "",
        })
    }

    fn argument(&self) -> String {
        format!(
            "user={},host={},addr={},laddr={},lport={}",
            self.user, self.source, self.source, self.destination, self.port
        )
    }
}

fn trusted_binary(paths: &[&'static str]) -> &'static str {
    paths
        .iter()
        .copied()
        .find(|path| {
            fs::metadata(path).is_ok_and(|meta| {
                meta.is_file()
                    && meta.uid() == 0
                    && meta.mode() & 0o022 == 0
                    && meta.mode() & 0o111 != 0
            })
        })
        .unwrap_or("")
}

fn runtime_signature(binary: &str, context: &ConnectionContext) -> Option<Value> {
    let tree = ssh_config_tree::fingerprint(Path::new(CONFIG), Path::new("/etc/ssh"))?;
    let metadata = fs::metadata(binary).ok()?;
    let boot = fs::read_to_string("/proc/sys/kernel/random/boot_id").ok()?;
    let output = process::run(Command::new("systemctl").args([
        "show", "sshd.service", "--no-pager",
        "--property=MainPID,ActiveEnterTimestampMonotonic,ExecMainStartTimestampMonotonic,FragmentPath,DropInPaths,ExecStart,LoadState,ActiveState",
    ]), Duration::from_secs(4)).ok().flatten()?;
    if !output.status.success() || !output.stdout.lines().any(|line| line == "LoadState=loaded") {
        return None;
    }
    let identity = (
        metadata.dev(),
        metadata.ino(),
        metadata.len(),
        metadata.ctime(),
        metadata.ctime_nsec(),
    );
    // Store no systemd command-line data in the proof cache.
    use std::hash::{Hash, Hasher};
    let mut service = std::collections::hash_map::DefaultHasher::new();
    output.stdout.hash(&mut service);
    Some(
        json!({"tree": tree, "binary": identity, "boot": boot.trim(),
        "service": service.finish(), "context": context}),
    )
}

fn parse_config(path: &Path) -> Map<String, Value> {
    let mut values = Map::new();
    if let Ok(content) = fs::read_to_string(path) {
        for line in content.lines() {
            let line = line.split('#').next().unwrap_or("").trim();
            let boundary = line.find(|ch: char| ch.is_whitespace() || ch == '=');
            if let Some(index) = boundary {
                let value = line[index..].trim_start();
                let value = value.strip_prefix('=').unwrap_or(value).trim();
                values.insert(line[..index].to_ascii_lowercase(), json!(value));
            }
        }
    }
    values
}

fn view(values: &Value) -> Value {
    let get = |key: &str, default: &'static str| {
        values.get(key).and_then(Value::as_str).unwrap_or(default)
    };
    json!({"permit_root_login": get("permitrootlogin", "unknown"),
        "pubkey_authentication": get("pubkeyauthentication", "unknown"),
        "password_authentication": get("passwordauthentication", "unknown"),
        "kbd_interactive_authentication": get("kbdinteractiveauthentication", "unknown"),
        "allow_users": get("allowusers", "")})
}

fn key_only(values: &Value) -> bool {
    if values["pubkeyauthentication"] != "yes"
        || values["passwordauthentication"] != "no"
        || values["kbdinteractiveauthentication"] != "no"
    {
        return false;
    }
    match values["authenticationmethods"].as_str() {
        Some("any") => {
            values["hostbasedauthentication"] == "no" && values["gssapiauthentication"] != "yes"
        }
        Some(methods) if !methods.is_empty() => methods
            .split_whitespace()
            .all(|list| list.split(',').all(|method| method == "publickey")),
        _ => false,
    }
}

fn cache_path() -> PathBuf {
    home().join(".cache/nyvorel/arch-remote/ssh-effective.json")
}

fn authorized_key_configured(path: &Path) -> bool {
    let Ok(file) = fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(path)
    else {
        return false;
    };
    if !file.metadata().is_ok_and(|meta| {
        meta.is_file() && meta.uid() == unsafe { libc::getuid() } && meta.mode() & 0o022 == 0
    }) {
        return false;
    }
    let mut text = String::new();
    file.take(1 << 20).read_to_string(&mut text).is_ok()
        && text.lines().any(|line| {
            let line = line.trim_start();
            if line.is_empty() || line.starts_with('#') {
                return false;
            }
            let mut words = line.split_ascii_whitespace();
            words
                .find(|word| {
                    word.starts_with("ssh-")
                        || word.starts_with("ecdsa-")
                        || word.starts_with("sk-")
                })
                .is_some()
                && words.next().is_some_and(|blob| {
                    blob.len() >= 16
                        && blob
                            .bytes()
                            .all(|byte| byte.is_ascii_alphanumeric() || b"+/=".contains(&byte))
                })
        })
}

fn read_cache(payload: Value, signature: &Value, checked_now: f64) -> Option<Value> {
    let checked = payload["checked_at"].as_f64()?;
    let max_age = if payload["proof"]["ok"] == true {
        PROOF_MAX_AGE
    } else {
        FAILURE_MAX_AGE
    };
    if payload["version"] != PROOF_VERSION
        || &payload["signature"] != signature
        || !(0.0..=max_age).contains(&(checked_now - checked))
        || !payload["proof"]["ok"].is_boolean()
    {
        return None;
    }
    Some(payload)
}

fn proof(binary: &str, pkexec: &str, context: &ConnectionContext, privileged: bool) -> Value {
    let mut attempt = sshd_effective::evaluate(binary, pkexec, &context.argument(), privileged);
    if let Some(values) = attempt["values"].as_object_mut() {
        values.retain(|key, _| {
            matches!(
                key.as_str(),
                "permitrootlogin"
                    | "pubkeyauthentication"
                    | "passwordauthentication"
                    | "kbdinteractiveauthentication"
                    | "allowusers"
                    | "authenticationmethods"
                    | "hostbasedauthentication"
                    | "gssapiauthentication"
                    | "usedns"
            )
        });
    }
    attempt
}

fn save_cache(signature: &Value, checked: f64, proof: &Value) -> bool {
    let path = cache_path();
    let Some(parent) = path.parent() else {
        return false;
    };
    if fs::create_dir_all(parent).is_err() {
        return false;
    }
    let Ok(_lock) = Flock::acquire(&parent.join("ssh-proof.lock")) else {
        return false;
    };
    let previous = read_json(&path).and_then(|cached| read_cache(cached, signature, now()));
    if previous.is_some_and(|cached| {
        cached["checked_at"].as_f64().unwrap_or_default() > checked
            || (cached["proof"]["ok"] == true && proof["ok"] != true)
    }) {
        return true;
    }
    atomic_json(
        &path,
        &json!({"version": PROOF_VERSION, "checked_at": checked,
        "signature": signature, "proof": proof}),
    )
    .is_ok()
}

fn proof_error(attempt: &Value) -> &str {
    attempt["error"]
        .as_str()
        .filter(|message| !message.is_empty())
        .or_else(|| attempt["message"].as_str())
        .unwrap_or("SSH check could not be completed.")
}

pub fn verify(tailnet: &Value, user: &str) -> Value {
    let Some(context) = ConnectionContext::from_tailnet(user, tailnet) else {
        return json!({"error": true, "message": "Could not identify the local account for SSH verification."});
    };
    let binary = trusted_binary(&["/usr/bin/sshd", "/usr/sbin/sshd"]);
    let pkexec = trusted_binary(&["/usr/bin/pkexec"]);
    let signature = runtime_signature(binary, &context);
    let mut attempt = proof(binary, pkexec, &context, false);
    if attempt["ok"] != true && !binary.is_empty() && !pkexec.is_empty() {
        attempt = proof(binary, pkexec, &context, true);
    }
    if attempt["ok"] != true {
        return json!({"error": true, "ok": false,
            "message": format!("Could not check SSH configuration. {}", proof_error(&attempt))});
    }
    if let Some(signature) =
        signature.filter(|value| runtime_signature(binary, &context).as_ref() == Some(value))
    {
        let saved = save_cache(&signature, now(), &attempt);
        if saved {
            return json!({"ok": true, "message": if context.scope == "tailnet-phone" {
                "Checked SSH configuration for the selected phone’s tailnet address."
            } else {
                "Checked SSH configuration for a connection from this computer."
            }, "scope": context.scope});
        }
    }
    json!({"error": true, "message": "SSH configuration was read, but Arch Remote could not confirm that the inputs stayed the same. Try again."})
}

pub fn run(tailnet: &Value, user: &str) -> Value {
    let configured = Value::Object(parse_config(Path::new(DROPIN)));
    let context = ConnectionContext::from_tailnet(user, tailnet);
    let binary = trusted_binary(&["/usr/bin/sshd", "/usr/sbin/sshd"]);
    let pkexec = trusted_binary(&["/usr/bin/pkexec"]);
    let signature = context
        .as_ref()
        .and_then(|context| runtime_signature(binary, context));
    let cached = signature
        .as_ref()
        .and_then(|signature| read_cache(read_json(&cache_path())?, signature, now()));
    let checked;
    let attempt;
    if let Some(cache) = cached {
        checked = cache["checked_at"].as_f64().unwrap_or_default();
        attempt = cache["proof"].clone();
    } else {
        let mut fresh = context
            .as_ref()
            .map(|context| proof(binary, pkexec, context, false))
            .unwrap_or_else(
                || json!({"ok": false, "error": "Could not identify the local SSH account."}),
            );
        checked = now();
        if let Some(context) = context.as_ref() {
            let after = runtime_signature(binary, context);
            if signature != after && fresh["ok"] == true {
                fresh = json!({"ok": false, "error": "SSH configuration changed during the check. Try again."});
            } else if let Some(signature) = signature.as_ref() {
                save_cache(signature, checked, &fresh);
            }
        }
        attempt = fresh;
    }
    let verified = attempt["ok"] == true;
    let effective_view = view(&attempt["values"]);
    let configured_view = view(&configured);
    let selected = if verified {
        &effective_view
    } else {
        &configured_view
    };
    let authorized = home().join(".ssh/authorized_keys");
    let mode = fs::metadata(&authorized)
        .map(|meta| format!("0o{:o}", meta.permissions().mode() & 0o7777))
        .unwrap_or_default();
    let root_disabled = selected["permit_root_login"] == "no";
    let key_only = verified && key_only(&attempt["values"]);
    let intended_account = selected["allow_users"]
        .as_str()
        .is_some_and(|users| users.split_whitespace().eq([user]));
    let secure = verified && key_only && root_disabled && intended_account;
    let source = if verified {
        attempt["source"].as_str().unwrap_or("sshd -T")
    } else {
        "hardened SSH drop-in (configured state only)"
    };
    json!({"source": source, "effective_verified": verified, "effective_error": if verified { "" } else { proof_error(&attempt) },
        "effective_checked_at": if verified { checked } else { 0.0 }, "verification_available": !binary.is_empty() && (!pkexec.is_empty() || verified),
        "configuration_context": context, "configured": configured_view, "effective": effective_view, "dropin_path": DROPIN,
        "dropin_exists": Path::new(DROPIN).is_file(), "permit_root_login": selected["permit_root_login"],
        "pubkey_authentication": selected["pubkey_authentication"], "password_authentication": selected["password_authentication"],
        "kbd_interactive_authentication": selected["kbd_interactive_authentication"], "allow_users": selected["allow_users"],
        "authorized_keys_exists": authorized.is_file(), "authorized_keys_mode": mode,
        "authorized_key_configured": authorized_key_configured(&authorized),
        "key_only": key_only, "root_disabled": root_disabled, "secure": secure})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn selected_phone_sets_both_connection_addresses() {
        let tailnet = json!({"connected": true, "ipv4": "100.64.0.2",
            "phone": {"hostname": "Phone", "addresses": ["fd7a:115c:a1e0::2", "100.64.0.3"]}});
        let context = ConnectionContext::from_tailnet("test", &tailnet).unwrap();
        assert_eq!(context.scope, "tailnet-phone");
        assert_eq!(
            context.argument(),
            "user=test,host=100.64.0.3,addr=100.64.0.3,laddr=100.64.0.2,lport=22"
        );
        assert!(ConnectionContext::from_tailnet("bad,user=root", &tailnet).is_none());
    }

    #[test]
    fn cache_rejects_changed_context_expired_proof_and_future_date() {
        let signature = json!({"tree": 1, "context": "first"});
        let cache = json!({"version": PROOF_VERSION, "signature": signature, "checked_at": 120.0,
            "proof": {"ok": true}});
        assert!(read_cache(cache.clone(), &signature, 120.0).is_some());
        assert!(read_cache(cache.clone(), &signature, 119.0).is_none());
        assert!(read_cache(cache.clone(), &signature, 121.0 + PROOF_MAX_AGE).is_none());
        assert!(read_cache(cache, &json!({"tree": 1, "context": "second"}), 120.0).is_none());
    }

    #[test]
    fn password_disabled_alone_is_insufficient_for_key_only() {
        let mut options = json!({"pubkeyauthentication":"yes", "passwordauthentication":"no",
            "kbdinteractiveauthentication":"no", "authenticationmethods":"any", "hostbasedauthentication":"yes"});
        assert!(!key_only(&options));
        options["hostbasedauthentication"] = json!("no");
        assert!(key_only(&options));
        options["authenticationmethods"] = json!("publickey,password");
        assert!(!key_only(&options));
    }
}
