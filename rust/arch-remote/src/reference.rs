//! On-demand operational reference. Static entries are reviewed JSON data;
//! only state-dependent fields are derived at runtime. Never include credentials.
use serde_json::{json, Value};
use std::io::{self, Read};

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
        .find(|item| !item.is_empty())
        .unwrap_or("")
}
fn python_string(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        Value::Bool(true) => "True".into(),
        Value::Bool(false) => "False".into(),
        Value::Null => "None".into(),
        _ => value.to_string(),
    }
}
fn entry<'a>(sections: &'a mut Value, id: &str) -> Option<&'a mut Value> {
    sections
        .as_array_mut()?
        .iter_mut()
        .flat_map(|section| section["entries"].as_array_mut().into_iter().flatten())
        .find(|item| item["id"] == id)
}
fn set(sections: &mut Value, id: &str, field: &str, value: Value) -> Option<()> {
    entry(sections, id)?[field] = value;
    Some(())
}
fn state_label(running: bool, ready: bool) -> &'static str {
    if ready {
        "Ready"
    } else if running {
        "Running · not ready"
    } else {
        "Expected off"
    }
}

fn native_commands(
    sections: &mut Value,
    phone: &Value,
    share_url: &str,
    allow_share: bool,
    allow_desktop: bool,
) -> Option<()> {
    let ssh = text(&phone["ssh_command"]);
    let run_remote = |command: &str| {
        if ssh.is_empty() {
            String::new()
        } else {
            format!("{ssh} '{command}'")
        }
    };
    let entries = sections
        .as_array_mut()?
        .iter_mut()
        .flat_map(|section| section["entries"].as_array_mut().into_iter().flatten());
    for item in entries {
        let command = text(&item["command"]).to_owned();
        let alias = command.strip_prefix("archctl ");
        let replacement = match alias {
            Some("shell") => ssh.into(),
            Some("files") if !ssh.is_empty() => {
                let host = text(&phone["sftp"]["host"]);
                let user = text(&phone["sftp"]["user"]);
                let host = if host.contains(':') {
                    format!("[{host}]")
                } else {
                    host.into()
                };
                format!("sftp {user}@{host}")
            }
            Some("files") => String::new(),
            Some("vnc-logs") => run_remote("journalctl --user -u wayvnc-remote -n 60 --no-pager"),
            Some("share-logs") => run_remote("journalctl --user -u lan-share -n 60 --no-pager"),
            Some("url") => share_url.into(),
            Some(action) => run_remote(&format!("nyvorel remote {action}")),
            None if command == "ssh arch-pc 'arch-remote status'" => {
                run_remote("nyvorel remote status")
            }
            None if command.starts_with("systemctl --user start lan-share") => {
                "nyvorel remote share-on".into()
            }
            None if command.starts_with("systemctl --user restart lan-share") => {
                "nyvorel remote share-restart".into()
            }
            None => continue,
        };
        let can_run = match alias {
            Some("share-on" | "share-restart") => allow_share,
            Some("desktop-on" | "desktop-restart") => allow_desktop,
            _ => true,
        };
        if !can_run {
            item["action_args"] = json!([]);
            item["action_label"] = json!("");
        }
        if alias == Some("shell") {
            item["title"] = json!("Connect over SSH");
            item["description"] = json!("Open a terminal on this computer from your phone.");
        } else if alias.is_some() && replacement.is_empty() {
            item["description"] =
                json!("Complete the connection setup on the Phone page to get this command.");
        }
        item["copyable"] = json!(can_run && !replacement.is_empty());
        item["command"] = json!(replacement);
    }
    Some(())
}

pub fn derive(input: &Value) -> Option<Value> {
    let state = &input["state"];
    let phone = &state["phone_guide"];
    let tailscale = &state["tailscale"];
    let services = &state["services"];
    let wake = &state["wake"];
    let native = tailscale["phone_selection"].is_object();
    let host = if native {
        text(&phone["host"])
    } else {
        chosen([
            &phone["host"],
            &tailscale["dns_name"],
            &tailscale["hostname"],
            &state["host"]["hostname"],
        ])
    };
    let share_url = text(&phone["share"]["url"]);
    let vnc_fallback = if host.is_empty() {
        String::new()
    } else {
        format!("{host}:5900")
    };
    let vnc_endpoint = chosen([&phone["vnc"]["endpoint"], &json!(vnc_fallback)]).to_owned();
    let fingerprint = text(&phone["sftp"]["fingerprint"]);
    let user = chosen([&phone["user"], &input["user"]]);
    let root_path = chosen([&phone["sftp"]["root_path"], &input["home"]]);
    let home = text(&input["home"]);
    let wifi_phy = text(&wake["wifi"]["phy"]);
    let ethernet_if = text(&wake["ethernet"]["interface_name"]);
    let share_running = yes(&services["lan_share"]["running"]);
    let share_ready = yes(&services["lan_share"]["ready"]);
    let desktop_running = yes(&services["wayvnc"]["running"]);
    let desktop_ready = yes(&services["wayvnc"]["ready"]);
    let share_state = state_label(share_running, share_ready);
    let desktop_state = state_label(desktop_running, desktop_ready);
    let mut sections: Value = serde_json::from_str(include_str!("reference_template.json")).ok()?;

    set(
        &mut sections,
        "phone-share-on",
        "command",
        json!(if share_running {
            "archctl share-off"
        } else {
            "archctl share-on"
        }),
    )?;
    set(
        &mut sections,
        "phone-share-on",
        "current_state",
        json!(share_state),
    )?;
    set(
        &mut sections,
        "phone-share-on",
        "action_args",
        json!([
            "service",
            "lan-share",
            if share_running { "stop" } else { "start" }
        ]),
    )?;
    set(
        &mut sections,
        "phone-share-on",
        "action_label",
        json!(if share_running {
            "Stop now"
        } else {
            "Start now"
        }),
    )?;
    set(
        &mut sections,
        "phone-desktop-on",
        "command",
        json!(if desktop_running {
            "archctl desktop-off"
        } else {
            "archctl desktop-on"
        }),
    )?;
    set(
        &mut sections,
        "phone-desktop-on",
        "current_state",
        json!(desktop_state),
    )?;
    set(
        &mut sections,
        "phone-desktop-on",
        "action_args",
        json!([
            "service",
            "wayvnc-remote",
            if desktop_running { "stop" } else { "start" }
        ]),
    )?;
    set(
        &mut sections,
        "phone-desktop-on",
        "action_label",
        json!(if desktop_running {
            "Stop now"
        } else {
            "Start now"
        }),
    )?;

    let host_display = if host.is_empty() {
        "Not detected"
    } else {
        host
    };
    set(&mut sections, "voyager-client", "value", json!(format!(
        "Protocol: SFTP\nHost: {host_display}\nPort: 22\nUser: {user}\nRoot: {root_path}\nAuthentication: Voyager's own SSH keypair")))?;
    set(&mut sections, "share-url", "value", json!(share_url))?;
    set(
        &mut sections,
        "share-url",
        "copyable",
        json!(!share_url.is_empty()),
    )?;
    set(
        &mut sections,
        "share-url",
        "current_state",
        json!(share_state),
    )?;
    let endpoint_display = if vnc_endpoint.is_empty() {
        "Not detected"
    } else {
        &vnc_endpoint
    };
    let auth_mode = text(&services["wayvnc"]["auth_mode"]);
    let auth_mode = if auth_mode.is_empty() {
        "unverified"
    } else {
        auth_mode
    };
    let auth_user = text(&services["wayvnc"]["auth_username"]);
    let auth_user = if auth_user.is_empty() {
        "not configured"
    } else {
        auth_user
    };
    set(&mut sections, "avnc-config", "value", json!(format!(
        "Host: {host_display}\nPort: 5900\nEndpoint: {endpoint_display}\nAuthentication: {auth_mode}\nUsername: {auth_user}\nPassword: retrieve locally from ~/.config/wayvnc/arch-remote.conf")))?;
    set(
        &mut sections,
        "avnc-config",
        "copyable",
        json!(!vnc_endpoint.is_empty()),
    )?;
    set(
        &mut sections,
        "avnc-config",
        "current_state",
        json!(desktop_state),
    )?;
    set(&mut sections, "ssh-policy", "value", json!(format!(
        "PermitRootLogin no\nPubkeyAuthentication yes\nPasswordAuthentication no\nKbdInteractiveAuthentication no\nAllowUsers {user}")))?;
    set(
        &mut sections,
        "ssh-fingerprint",
        "value",
        json!(fingerprint),
    )?;
    set(
        &mut sections,
        "ssh-fingerprint",
        "copyable",
        json!(!fingerprint.is_empty()),
    )?;
    let ssh_config = text(&phone["ssh_config"]);
    set(
        &mut sections,
        "ssh-termux-config",
        "value",
        json!(ssh_config),
    )?;
    set(
        &mut sections,
        "ssh-termux-config",
        "copyable",
        json!(!ssh_config.is_empty()),
    )?;

    for (id, tail) in [
        ("cfg-wayvnc-launcher", ".local/bin/wayvnc-remote"),
        (
            "cfg-wayvnc-service",
            ".config/systemd/user/wayvnc-remote.service",
        ),
        (
            "cfg-share-service",
            ".config/systemd/user/lan-share.service",
        ),
        ("cfg-share-app", ".local/share/lan-share/app.py"),
        ("cfg-controller", ".local/bin/arch-remote"),
    ] {
        set(&mut sections, id, "value", json!(format!("{home}/{tail}")))?;
    }
    if wifi_phy.is_empty() || ethernet_if.is_empty() {
        let missing: Value = serde_json::from_str(include_str!("reference_missing.json")).ok()?;
        let power = sections
            .as_array_mut()?
            .iter_mut()
            .find(|section| section["id"] == "power")?;
        let entries = power["entries"].as_array_mut()?;
        if wifi_phy.is_empty() {
            entries[0] = missing[0].clone();
        }
        if ethernet_if.is_empty() {
            entries[1] = missing[1].clone();
        }
    }
    if !wifi_phy.is_empty() {
        set(
            &mut sections,
            "wowlan-show",
            "command",
            json!(format!("iw phy {wifi_phy} wowlan show")),
        )?;
    }
    if !ethernet_if.is_empty() {
        set(
            &mut sections,
            "wol-show",
            "command",
            json!(format!("sudo ethtool {ethernet_if}")),
        )?;
    }
    set(
        &mut sections,
        "linger-show",
        "command",
        json!(format!("loginctl show-user {user} -p Linger")),
    )?;
    let lid_status = if yes(&state["lid"]["status"]) {
        python_string(&state["lid"]["status"])
    } else {
        "unknown".into()
    };
    set(
        &mut sections,
        "lid-policy",
        "current_state",
        json!(lid_status),
    )?;

    if native {
        let allow_share = services["lan_share"]["loaded"] == true
            && crate::serve_funnel::share_start_blocker(tailscale).is_none();
        let allow_desktop = phone["vnc"]["start_available"] == true;
        native_commands(&mut sections, phone, share_url, allow_share, allow_desktop)?;
        set(
            &mut sections,
            "cfg-controller",
            "value",
            json!("nyvorel remote status"),
        )?;
        let sections = sections.as_array_mut()?;
        for (section_id, title, description) in [
            ("private-share", "Set up Private Share",
                "Install the LAN Share companion and its user service. Bind it to loopback port 8000. To reach it from your phone, configure a private HTTPS Tailscale Serve route for that port. Refresh Arch Remote, then start the service or generate a pairing QR."),
            ("remote-desktop", "Set up Remote Desktop",
                "Install WayVNC and configure the wayvnc-remote user service with the Arch Remote launcher. Use TLS, a dedicated password, and the current Tailscale address for the port 5900 listener. Start from an active Hyprland session, then connect with a VeNCrypt-capable VNC client."),
            ("power", "Verify the wake path",
                "Use an always-awake sender on the same local network to test your intended sleep state. After wake, reconnect over Tailscale from your phone. The capability and configuration checks here show what this computer reports."),
        ] {
            let section = sections.iter_mut().find(|item| item["id"] == section_id)?;
            section["entries"].as_array_mut()?.insert(0, json!({
                "id": format!("setup-{section_id}"), "title": title, "description": description,
                "kind":"guide", "category":section_id, "platform":"arch",
                "copyable":false, "importance":"essential"
            }));
        }
    }

    let serialized = serde_json::to_string(&sections).ok()?;
    if ["/pair#t=", "authkey-", "session_cookie", "pair_url"]
        .iter()
        .any(|token| serialized.contains(token))
    {
        return None;
    }
    Some(
        json!({"ok": true, "schema_version": 1, "generated_at": crate::now(),
        "snapshot_generation": state["generation"].as_i64().unwrap_or(0),
        "dynamic": {"tailscale_hostname": host, "tailscale_ip": text(&tailscale["ipv4"]),
            "serve_url": share_url, "vnc_endpoint": vnc_endpoint,
            "ssh_fingerprint": fingerprint, "wifi_phy": wifi_phy,
            "ethernet_interface": ethernet_if, "user": user},
        "sections": sections}),
    )
}

pub fn run() -> Value {
    let mut bytes = Vec::new();
    if io::stdin().take(2_097_153).read_to_end(&mut bytes).is_err() || bytes.len() > 2_097_152 {
        return json!({"error": true, "message": "Reference input is too large"});
    }
    serde_json::from_slice::<Value>(&bytes)
        .ok()
        .and_then(|input| derive(&input))
        .unwrap_or_else(|| json!({"error": true, "message": "Invalid or unsafe reference model"}))
}
