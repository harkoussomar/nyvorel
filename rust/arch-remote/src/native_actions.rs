//! Recovery-aware one-shot actions. No Python controller participates.
use serde_json::{json, Value};
use std::thread;
use std::time::{Duration, Instant};

use crate::{
    activity, find_exe, lockdown_stop, native_snapshot, phone_selection, runtime_dir, serve_funnel,
    ssh_policy, system_service_action, user_service_action, Flock,
};

fn fail(message: impl AsRef<str>, state: &str) -> Value {
    json!({"error": true, "ok": false, "message": message.as_ref(), "state": state})
}

fn snapshot() -> Result<Value, Value> {
    let state = native_snapshot::run(false);
    if state.get("error") == Some(&Value::Bool(true)) {
        Err(state)
    } else {
        Ok(state)
    }
}

fn text(value: &Value) -> &str {
    value.as_str().unwrap_or("")
}

fn verify_stop(state: &Value, service: &Value) -> Result<(), (&'static str, &'static str)> {
    if service["loaded"] != true || service["active_state"] != "inactive" {
        return Err((
            "stop-unverified",
            "systemd did not confirm that the service is inactive",
        ));
    }
    if state["exposure"]["listener_evidence"]["available"] != true {
        return Err(("stop-unverified", "local listener evidence is unavailable"));
    }
    match service["listeners"].as_array() {
        Some(listeners) if listeners.is_empty() => Ok(()),
        Some(_) => Err((
            "stopped-listener-present",
            "the service is inactive but its expected port still has a listener",
        )),
        None => Err(("stop-unverified", "the expected port was not checked")),
    }
}

fn unsafe_sharing(name: &str, state: &Value, service: &Value) -> bool {
    let scope = if name == "lan-share" {
        "loopback"
    } else {
        "tailnet"
    };
    let unexpected = service["listeners"]
        .as_array()
        .is_some_and(|items| items.iter().any(|listener| listener["bind_scope"] != scope));
    unexpected || (name == "lan-share" && state["tailscale"]["funnel"]["is_public"] == true)
}

fn user_service(name: &str, action: &str) -> Value {
    if !matches!(name, "lan-share" | "wayvnc-remote")
        || !matches!(action, "start" | "stop" | "restart")
    {
        return fail("Unsupported user-service operation.", "invalid");
    }
    let label = if name == "lan-share" {
        "LAN Share"
    } else {
        "WayVNC"
    };
    let phase = format!("{action}ing");
    let mut stages = vec![json!({"phase": phase, "status": "running",
        "detail": format!("systemctl --user {action} {name}")})];
    if name == "lan-share" && matches!(action, "stop" | "restart") {
        activity::record(
            "pairing",
            "Private Share pairing cleared",
            "LAN Share stop/restart invalidates pending pairing credentials.",
            "info",
        );
    }
    let current = match snapshot() {
        Ok(state) => state,
        Err(_) => return fail("Could not verify current service state.", "failed"),
    };
    if name == "lan-share" && matches!(action, "start" | "restart") {
        if let Some(blocker) = serve_funnel::share_start_blocker(&current["tailscale"]) {
            return fail(blocker, "share-exposure-unverified");
        }
    }
    let Some(systemctl) = find_exe("systemctl") else {
        return fail("systemctl is unavailable.", "failed");
    };
    let input = json!({"name": name, "action": action, "systemctl": systemctl.to_string_lossy(),
        "hyprland_available": current["graphical"]["hyprland_available"],
        "wayland_display": current["graphical"]["wayland_display"],
        "tailscale_connected": current["tailscale"]["connected"],
        "vnc_security_ok": current["wayvnc_security"]["ok"],
        "vnc_security_reason": current["wayvnc_security"]["reason"]});
    let command = user_service_action::derive(&input);
    if command["ok"] != true {
        let message = text(&command["message"]);
        activity::record(
            "failure",
            &format!("{label} {action} failed"),
            message,
            "warning",
        );
        return json!({"error": true, "ok": false, "message": format!("{label}: {message}"),
            "state": "failed", "stages": stages});
    }
    stages.push(json!({"phase": "runtime", "status": "checking", "detail": "Waiting for systemd runtime state"}));
    thread::sleep(Duration::from_millis(350));
    let post = match snapshot() {
        Ok(state) => state,
        Err(_) => return fail("Could not verify service after action.", "failed"),
    };
    let key = if name == "lan-share" {
        "lan_share"
    } else {
        "wayvnc"
    };
    let domain = &post["services"][key];
    if action != "stop" {
        stages.push(json!({"phase": "listener", "status": "checking", "detail": "Verifying expected listener and policy"}));
        if unsafe_sharing(name, &post, domain) {
            let stopped = user_service_action::derive(&json!({
                "name": name, "action": "stop", "systemctl": systemctl.to_string_lossy()
            }));
            let verified = stopped["ok"] == true
                && snapshot()
                    .is_ok_and(|state| verify_stop(&state, &state["services"][key]).is_ok());
            let (state, detail) = if verified {
                (
                    "unsafe-sharing-stopped",
                    "unexpected exposure detected; share stopped and port cleared",
                )
            } else {
                (
                    "unsafe-sharing-unverified",
                    "unexpected exposure detected; could not verify that sharing stopped",
                )
            };
            activity::record(
                "failure",
                &format!("{label} exposure check failed"),
                detail,
                "error",
            );
            return fail(format!("{label}: {detail}."), state);
        }
        if domain["ready"] != true {
            let reason = text(&domain["readiness_reason"]);
            activity::record(
                "failure",
                &format!("{label} verification failed"),
                reason,
                "warning",
            );
            return json!({"error": true, "ok": false,
                "message": format!("{label}: running but not ready — {reason}"),
                "state": "running-not-ready", "service": domain, "stages": stages});
        }
        stages.push(
            json!({"phase": "ready", "status": "pass", "detail": domain["readiness_reason"]}),
        );
        activity::record(
            "operator",
            &format!("{label} {action} verified"),
            text(&domain["readiness_reason"]),
            "success",
        );
        return json!({"ok": true, "message": format!("{label}: Ready"), "state": "ready",
            "service": domain, "stages": stages});
    }
    stages.push(
        json!({"phase": "listener", "status": "checking", "detail": "Verifying listener removal"}),
    );
    if let Err((state, reason)) = verify_stop(&post, domain) {
        activity::record(
            "failure",
            &format!("{label} stop verification failed"),
            reason,
            "warning",
        );
        return json!({"error": true, "ok": false,
            "message": format!("{label}: {reason}"),
            "state": state, "service": domain, "stages": stages});
    }
    stages.push(json!({"phase": "stopped", "status": "pass", "detail": "Service inactive and expected listener absent"}));
    activity::record(
        "operator",
        &format!("{label} stopped"),
        "Service inactive; expected listener absent.",
        "info",
    );
    json!({"ok": true, "message": format!("{label}: stopped and verified"), "state": "stopped",
        "service": domain, "stages": stages})
}

fn system_service(name: &str, action: &str) -> Value {
    if name != "tailscaled" || !matches!(action, "start" | "restart") {
        return fail(
            "Only safe Tailscale start/restart is exposed here.",
            "invalid",
        );
    }
    let (Some(pkexec), Some(systemctl)) = (find_exe("pkexec"), find_exe("systemctl")) else {
        return fail("Polkit/systemctl is unavailable.", "failed");
    };
    let command = system_service_action::derive(&json!({"name": name, "action": action,
        "pkexec": pkexec.to_string_lossy(), "systemctl": systemctl.to_string_lossy()}));
    if command["ok"] != true {
        let message = text(&command["message"]);
        activity::record(
            "failure",
            &format!("Tailscale {action} failed"),
            message,
            "warning",
        );
        return fail(format!("Tailscale: {message}"), "failed");
    }
    let deadline = Instant::now() + Duration::from_secs(7);
    let mut last = Value::Null;
    loop {
        if let Ok(state) = snapshot() {
            last = state;
            if last["services"]["tailscaled"]["ready"] == true {
                activity::record(
                    "operator",
                    &format!("Tailscale {action} verified"),
                    "Daemon active and tailnet connected.",
                    "success",
                );
                return json!({"ok": true, "message": "Tailscale: connected and verified", "state": "ready",
                    "service": last["services"]["tailscaled"]});
            }
            if last["services"]["tailscaled"]["running"] == true {
                let setup = match last["tailscale"]["backend_state"].as_str() {
                    Some("NeedsLogin" | "Stopped") => Some((
                        "sign-in-required",
                        "Tailscale is running. Sign in to connect this computer.",
                    )),
                    Some("NeedsMachineAuth") => Some((
                        "approval-required",
                        "Tailscale is running. This computer is awaiting tailnet approval.",
                    )),
                    _ => None,
                };
                if let Some((state, message)) = setup {
                    activity::record("operator", "Tailscale running", message, "info");
                    return json!({"ok": true, "message": message, "state": state,
                        "service": last["services"]["tailscaled"]});
                }
            }
        }
        if Instant::now() >= deadline {
            break;
        }
        thread::sleep(Duration::from_millis(500));
    }
    let reason = last["services"]["tailscaled"]["readiness_reason"]
        .as_str()
        .unwrap_or("Tailnet did not become ready");
    fail(
        format!("Tailscale: running but not ready — {reason}"),
        "running-not-ready",
    )
}

fn lockdown() -> Value {
    let before = match snapshot() {
        Ok(state) => state,
        Err(_) => return fail("Could not verify recovery before lockdown.", "refused"),
    };
    if before["services"]["lan_share"]["running"] == true {
        activity::record(
            "pairing",
            "Private Share pairing cleared",
            "Lock Sharing stops LAN Share and invalidates pending pairing credentials.",
            "info",
        );
    }
    if before["services"]["sshd"]["running"] != true || before["tailscale"]["connected"] != true {
        return fail(
            "Lockdown refused: SSH + Tailscale recovery is not currently available.",
            "refused",
        );
    }
    let Some(systemctl) = find_exe("systemctl") else {
        return fail("systemctl is unavailable.", "failed");
    };
    let needs_stop = |key: &str| {
        let service = &before["services"][key];
        service["loaded"] == true && service["active_state"] != "inactive"
    };
    let stopped = lockdown_stop::derive(&json!({"recovery_ok": true,
        "systemctl": systemctl.to_string_lossy(),
        "lan_share_running": needs_stop("lan_share"),
        "wayvnc_running": needs_stop("wayvnc")}));
    if stopped["ok"] != true {
        return fail(
            "Could not stop sharing services; inspect state.",
            "partial-lockdown",
        );
    }
    let mut results = Vec::new();
    let mut failures = Vec::<String>::new();
    let post = snapshot().ok();
    for (name, label, key) in [
        ("lan-share", "LAN Share", "lan_share"),
        ("wayvnc-remote", "WayVNC", "wayvnc"),
    ] {
        let command = &stopped["results"][name];
        if command["ok"] != true {
            failures.push(format!("{label}: {}", text(&command["message"])));
            results.push(json!({"service": label, "status": "failed"}));
            continue;
        }
        let verified = post
            .as_ref()
            .ok_or((
                "stop-unverified",
                "could not collect evidence after stopping",
            ))
            .and_then(|state| verify_stop(state, &state["services"][key]));
        if let Err((status, reason)) = verified {
            failures.push(format!("{label}: {reason}"));
            results.push(json!({"service": label, "status": status, "message": reason}));
        } else {
            results.push(json!({"service": label, "status": "stopped-verified"}));
        }
    }
    let recovery_ok = post.as_ref().is_some_and(|state| {
        state["services"]["sshd"]["running"] == true && state["tailscale"]["connected"] == true
    });
    if !failures.is_empty() || !recovery_ok {
        let detail = if failures.is_empty() {
            "Local SSH and Tailscale state could not be confirmed".into()
        } else {
            failures.join("; ")
        };
        activity::record("lockdown", "Partial lockdown", &detail, "warning");
        return json!({"error": true, "ok": false, "message": format!("Partial lockdown — {detail}"),
            "state": "partial-lockdown", "results": results, "recovery_ok": recovery_ok});
    }
    activity::record(
        "lockdown",
        "Sharing locked",
        "LAN Share and WayVNC are inactive with no expected listeners. Local SSH and Tailscale checks passed.",
        "success",
    );
    json!({"ok": true, "message": "Sharing locked and independently verified", "state": "locked",
        "results": results, "recovery_ok": true})
}

pub fn dispatch(kind: &str, args: &[String]) -> Value {
    let Ok(_lock) = Flock::try_acquire(&runtime_dir().join("action.lock")) else {
        return fail("Another Arch Remote action is already in progress.", "busy");
    };
    match (kind, args) {
        ("service", [name, action]) => user_service(name, action),
        ("system-service", [name, action]) => system_service(name, action),
        ("lockdown", []) => lockdown(),
        ("verify-ssh-effective", []) => {
            ssh_policy::verify(&phone_selection::collect(), &native_snapshot::user())
        }
        _ => fail("Unsupported operation.", "invalid"),
    }
}

#[cfg(test)]
mod tests {
    use super::{json, verify_stop};

    #[test]
    fn stop_requires_explicit_inactive_state_and_empty_port() {
        let checked = json!({"exposure": {"listener_evidence": {"available": true}}});
        let inactive = json!({"loaded": true, "active_state": "inactive", "listeners": []});
        assert!(verify_stop(&checked, &inactive).is_ok());

        let unavailable = json!({"exposure": {"listener_evidence": {"available": false}}});
        assert_eq!(
            verify_stop(&unavailable, &inactive).unwrap_err().0,
            "stop-unverified"
        );
        let listening =
            json!({"loaded": true, "active_state": "inactive", "listeners": [{"port": 5900}]});
        assert_eq!(
            verify_stop(&checked, &listening).unwrap_err().0,
            "stopped-listener-present"
        );

        for undetermined in [
            json!({"loaded": true, "active_state": "deactivating", "listeners": []}),
            json!({"loaded": false, "active_state": "inactive", "listeners": []}),
            json!({"loaded": true, "active_state": "inactive"}),
        ] {
            assert_eq!(
                verify_stop(&checked, &undetermined).unwrap_err().0,
                "stop-unverified"
            );
        }
    }
}
