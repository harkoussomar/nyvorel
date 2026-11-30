//! Derive the phone setup model from a supplied snapshot. No system calls.
use serde_json::{json, Value};
use std::io::{self, Read};
use std::net::IpAddr;

fn yes(value: &Value) -> bool {
    crate::py_truthy(Some(value))
}

fn text(value: &Value) -> &str {
    value.as_str().unwrap_or("")
}

fn chosen<'a>(values: impl IntoIterator<Item = &'a Value>) -> &'a str {
    values
        .into_iter()
        .map(text)
        .find(|value| !value.is_empty())
        .unwrap_or("")
}

fn tailnet_host(tailscale: &Value) -> &str {
    if tailscale["connected"] != true {
        return "";
    }
    if let Some(dns) = tailscale["dns_name"].as_str().filter(|name| {
        tailscale["magic_dns"] == true
            && name.ends_with(".ts.net")
            && name
                .bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || b"-.".contains(&byte))
    }) {
        return dns;
    }
    ["ipv4", "ipv6"]
        .into_iter()
        .find_map(|key| {
            tailscale[key]
                .as_str()
                .filter(|value| value.parse::<IpAddr>().is_ok())
        })
        .unwrap_or("")
}

fn recent_phone_login(state: &Value, phone: &Value, auth: &Value) -> f64 {
    let checked = state["generated_at"].as_f64().unwrap_or_default();
    if auth["readable"] != true {
        return 0.0;
    }
    phone["addresses"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|entry| entry.as_str()?.parse::<IpAddr>().ok())
        .filter_map(|ip| auth["recent_success_by_address"][ip.to_canonical().to_string()].as_f64())
        .filter(|stamp| *stamp > 0.0 && (0.0..=86_400.0).contains(&(checked - stamp)))
        .fold(0.0, f64::max)
}

pub fn derive(input: &Value) -> Value {
    let state = &input["state"];
    let slow = &input["slow"];
    let support = &input["support"];
    let tailscale = &state["tailscale"];
    let services = &state["services"];
    let sshd = &services["sshd"];
    let wayvnc = &services["wayvnc"];
    let share = &services["lan_share"];
    let serve = &tailscale["serve"];
    let native = tailscale["phone_selection"].is_object();
    let host = if native {
        tailnet_host(tailscale)
    } else {
        chosen([
            &tailscale["dns_name"],
            &tailscale["hostname"],
            &state["host"]["hostname"],
        ])
    };
    let user = text(&input["user"]);
    let root_path = text(&input["home"]);
    let phone = &tailscale["phone"];
    let phone_present = yes(phone);
    let phone_addresses = phone["addresses"].as_array();
    let auth = &slow["ssh_auth"];
    let success_ip = text(&auth["last_success_ip"]);
    let legacy_observed = !success_ip.is_empty()
        && phone_addresses
            .is_some_and(|addresses| addresses.iter().any(|ip| text(ip) == success_ip));
    let observed_at = if native {
        recent_phone_login(state, phone, auth)
    } else {
        auth["last_success_at"].as_f64().unwrap_or_default()
    };
    let ssh_observed = if native {
        observed_at > 0.0
    } else {
        legacy_observed
    };
    let (ssh_state, ssh_confidence) = if ssh_observed {
        ("observed", "observed")
    } else if slow["ssh"]["authorized_key_configured"]
        .as_bool()
        .unwrap_or(yes(&slow["ssh"]["authorized_keys_exists"]))
        && yes(&sshd["ready"])
    {
        ("configured", "configured-not-tested")
    } else {
        ("unavailable", "unverified")
    };
    let avnc_state = if yes(&wayvnc["ready"]) {
        "ready"
    } else if yes(&wayvnc["running"]) {
        "degraded"
    } else if !yes(&wayvnc["graphical_ready"]) {
        "unavailable"
    } else {
        "off"
    };
    let pairing = crate::pairing_readiness::derive(input);
    let safe_share_url = text(&pairing["serve_url"]);
    let private_verified = yes(&pairing["checks"]["private_exposure_verified"]);
    let share_available = yes(&share["reachable"]) && !safe_share_url.is_empty();
    let vnc_start_available = (!native || wayvnc["loaded"] == true)
        && yes(&wayvnc["graphical_ready"])
        && yes(&tailscale["connected"])
        && yes(&wayvnc["auth_ready"]);
    let unavailable_reason = if vnc_start_available {
        ""
    } else if native && wayvnc["loaded"] != true {
        "WayVNC service is not configured"
    } else if !yes(&wayvnc["graphical_ready"]) {
        "No active Wayland session"
    } else if !yes(&tailscale["connected"]) {
        "Tailscale is disconnected"
    } else {
        "WayVNC authentication profile needs repair"
    };
    let tail_state = if phone_present {
        if yes(&phone["online"]) {
            "connected"
        } else {
            "offline"
        }
    } else {
        "not-detected"
    };
    let valid_user = !user.starts_with('-')
        && !user.is_empty()
        && user
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || b"._-".contains(&byte));
    let ssh_config = if native && (host.is_empty() || !valid_user) {
        String::new()
    } else {
        format!(
        "Host arch-pc\n    HostName {host}\n    User {user}\n    IdentityFile ~/.ssh/id_ed25519\n    IdentitiesOnly yes\n    ServerAliveInterval 30\n    ServerAliveCountMax 3"
    )
    };
    let endpoint = if host.is_empty() {
        String::new()
    } else if native && host.contains(':') {
        format!("[{host}]:5900")
    } else {
        format!("{host}:5900")
    };
    let fingerprint = slow["ssh_host_fingerprint"].clone();
    let mut guide = json!({
        "host": host, "user": user, "ssh_command": "ssh arch-pc",
        "ssh_config": ssh_config, "commands": "ssh arch-pc\narchctl status\narchctl shell",
        "fingerprint": fingerprint, "device": if phone_present { phone.clone() } else { json!({}) },
        "readiness": {
            "tailscale": {"state": tail_state, "confidence": if phone_present { "observed" } else { "unverified" }},
            "ssh": {"state": ssh_state, "confidence": ssh_confidence,
                    "last_observed_at": auth.get("last_success_at").cloned().unwrap_or(json!(0))},
            "sftp": {"state": if yes(&sshd["ready"]) { "available" } else { "unavailable" },
                     "confidence": if yes(&sshd["ready"]) { "inferred-from-ssh" } else { "unverified" }},
            "avnc": {"state": avnc_state, "confidence": if yes(&wayvnc["ready"]) { "verified" } else { "configured" }},
            "share": {"state": if share_available { "available" } else { "unavailable" },
                      "confidence": if share_available { "verified" } else { "configured" }},
        },
        "sftp": {"host": host, "port": 22, "user": user, "root_path": root_path,
                 "fingerprint": slow["ssh_host_fingerprint"]["fingerprint"]},
        "vnc": {"endpoint": endpoint,
                "service_active": wayvnc["running"], "running": wayvnc["running"],
                "ready": wayvnc.get("ready").cloned().unwrap_or(json!(false)),
                "transport_ready": wayvnc.get("transport_ready").cloned().unwrap_or(json!(false)),
                "auth_ready": wayvnc.get("auth_ready").cloned().unwrap_or(json!(false)),
                "auth_mode": wayvnc.get("auth_mode").cloned().unwrap_or(json!("unverified")),
                "auth_username": wayvnc.get("auth_username").cloned().unwrap_or(json!("")),
                "state": avnc_state,
                "readiness_reason": wayvnc.get("readiness_reason").cloned().unwrap_or(json!("")),
                "start_available": vnc_start_available, "unavailable_reason": unavailable_reason},
        "share": {"url": safe_share_url, "service_active": share["running"],
                  "running": share["running"], "ready": share.get("ready").cloned().unwrap_or(json!(false)),
                  "configured": serve["configured"], "upstream_reachable": serve["upstream_reachable"],
                  "is_private": private_verified, "tailnet_only": private_verified,
                  "privacy_verification": if private_verified { "verified-private" } else { "unverified" },
                  "pairing_available": pairing["available"], "pairing_reason": pairing["reason"],
                  "pairing_checks": pairing["checks"], "pairing_cancel_supported": support["cancel_supported"]},
    });
    if native {
        guide["ssh_command"] = if ssh_config.is_empty() {
            json!("")
        } else {
            json!(format!("ssh {user}@{host}"))
        };
        guide["readiness"]["ssh"]["last_observed_at"] = json!(observed_at);
        guide["readiness"]["ssh"]["journal_readable"] = json!(auth["readable"] == true);
        let confirmed_login_at = &tailscale["phone_selection"]["confirmed_login_at"];
        if !ssh_observed && confirmed_login_at.as_f64().is_some_and(|stamp| stamp > 0.0) {
            guide["readiness"]["ssh"]["state"] = json!("user-confirmed");
            guide["readiness"]["ssh"]["confidence"] = json!("reported");
            guide["readiness"]["ssh"]["user_confirmed_at"] = confirmed_login_at.clone();
        }
        guide["readiness"]["sftp"] = json!({
            "state": if sshd["ready"] == true { "configured" } else { "unavailable" },
            "confidence": if sshd["ready"] == true { "connection-not-tested" } else { "unverified" }});
        guide["share"]["start_blocker"] =
            json!(crate::serve_funnel::share_start_blocker(tailscale).unwrap_or(""));
    }
    guide
}

pub fn run() -> Value {
    let mut input = Vec::new();
    if io::stdin().take(2_097_152).read_to_end(&mut input).is_err() {
        return json!({"error": true, "message": "Could not read phone-guide evidence"});
    }
    match serde_json::from_slice::<Value>(&input) {
        Ok(input) if input.get("activity_existing").is_some() => {
            let guide = derive(&input);
            let activity = crate::activity::derive(
                &input["state"],
                &input["activity_existing"],
                input["now"].as_f64().unwrap_or(0.0),
            );
            json!({"phone_guide": guide, "activity": activity})
        }
        Ok(input) => derive(&input),
        Err(_) => json!({"error": true, "message": "Invalid phone-guide evidence"}),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn observed_signin_is_device_specific_and_expires() {
        let phone = json!({"addresses": ["fd7a:115c:a1e0:0:0:0:0:3"]});
        let auth = json!({"readable": true, "recent_success_by_address": {"fd7a:115c:a1e0::3": 500.0, "100.64.0.9": 700.0}});
        assert_eq!(
            recent_phone_login(&json!({"generated_at": 750}), &phone, &auth),
            500.0
        );
        assert_eq!(
            recent_phone_login(&json!({"generated_at": 499}), &phone, &auth),
            0.0
        );
        assert_eq!(
            recent_phone_login(&json!({"generated_at": 86_901}), &phone, &auth),
            0.0
        );
    }
}
