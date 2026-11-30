//! Read Tailscale Serve and Funnel status without changing exposure policy.
//! Human-readable Funnel status remains authoritative for public/private state.
use crate::process;
use regex::Regex;
use serde_json::{json, Value};
use std::process::Command;
use std::time::Duration;
use url::Url;

fn command(binary: &str, args: &[&str]) -> (bool, String) {
    let mut command = Command::new(binary);
    command.args(args);
    match process::run(&mut command, Duration::from_secs(5)) {
        Ok(Some(output)) => {
            let raw = if output.stdout.is_empty() {
                output.stderr
            } else {
                output.stdout
            };
            (output.status.success(), raw)
        }
        _ => (false, String::new()),
    }
}

fn raw(value: &str) -> String {
    value.trim().chars().take(5000).collect()
}

fn first_proxy(payload: &Value) -> (String, String, String) {
    let Some(web) = payload.get("Web").and_then(Value::as_object) else {
        return (String::new(), String::new(), String::new());
    };
    for (host_port, config) in web {
        let Some(handlers) = config.get("Handlers").and_then(Value::as_object) else {
            continue;
        };
        for (route, handler) in handlers {
            let Some(handler) = handler.as_object() else {
                continue;
            };
            let proxy = ["Proxy", "proxy"]
                .iter()
                .filter_map(|key| handler.get(*key))
                .find(|value| super::py_truthy(Some(value)));
            if let Some(proxy) = proxy {
                let host = host_port.split(':').next().unwrap_or("");
                let proxy = match proxy {
                    Value::String(value) => value.clone(),
                    other => other.to_string(),
                };
                return (host.to_string(), route.to_string(), proxy);
            }
        }
    }
    (String::new(), String::new(), String::new())
}

fn serve(binary: &str) -> Value {
    let mut state = json!({
        "available": !binary.is_empty(), "active": false, "configured": false,
        "url": "", "host": "", "route_path": "", "upstream": "",
        "upstream_tested": false, "upstream_reachable": false, "upstream_status": 0,
        "tailnet_only": false, "is_public": false, "verification": "unavailable",
        "health": "inactive", "source": "tailscale serve status", "raw": ""
    });
    if binary.is_empty() {
        return state;
    }
    let (json_ok, json_text) = command(binary, &["serve", "status", "--json"]);
    let (_, text) = command(binary, &["serve", "status"]);
    let text = text.trim().to_string();
    state["raw"] = json!(raw(&text));
    let payload = if json_ok {
        serde_json::from_str::<Value>(&json_text).unwrap_or(Value::Null)
    } else {
        Value::Null
    };
    let (host, route, upstream) = first_proxy(&payload);
    if !host.is_empty() {
        state["host"] = json!(host);
        state["url"] = json!(format!("https://{host}"));
    } else {
        let pattern = Regex::new(r"https://([A-Za-z0-9._-]+)(?::\d+)?/?").unwrap();
        if let Some(captures) = pattern.captures(&text) {
            state["host"] = json!(&captures[1]);
            state["url"] = json!(captures[0].trim_end_matches('/'));
        }
    }
    if !route.is_empty() {
        state["route_path"] = json!(if route.starts_with('/') {
            route
        } else {
            format!("/{route}")
        });
    }
    if !upstream.is_empty() {
        state["upstream"] = json!(upstream);
    } else if !text.is_empty() {
        let pattern = Regex::new(r"proxy\s+(https?://[^\s]+)").unwrap();
        if let Some(captures) = pattern.captures(&text) {
            state["upstream"] = json!(&captures[1]);
        }
    }
    let mut configured = !state["url"].as_str().unwrap_or("").is_empty()
        || !state["upstream"].as_str().unwrap_or("").is_empty()
        || super::py_truthy(payload.get("TCP"))
        || super::py_truthy(payload.get("Web"));
    let lower = text.to_lowercase();
    if lower.contains("no serve config") || lower.contains("not configured") {
        configured = false;
    }
    state["configured"] = json!(configured);
    state["active"] = json!(configured);
    if !configured {
        state["verification"] = json!("off");
    } else if lower.contains("tailnet only") {
        state["tailnet_only"] = json!(true);
        state["verification"] = json!("tailnet-only");
    } else if lower.contains("available on the internet") || lower.contains("funnel on") {
        state["is_public"] = json!(true);
        state["verification"] = json!("public");
    } else {
        state["verification"] = json!("unknown");
    }
    state["health"] = json!(if !configured {
        "inactive"
    } else if state["verification"] == "public" {
        "critical"
    } else if state["verification"] != "tailnet-only" {
        "unknown"
    } else {
        "healthy"
    });
    state
}

fn funnel(binary: &str) -> Value {
    let mut state = json!({
        "available": !binary.is_empty(), "active": false, "configured": false,
        "is_public": false, "url": "", "verification": "unavailable",
        "health": "unavailable",
        "source": "tailscale funnel status (text is authoritative for public/private classification)",
        "raw": ""
    });
    if binary.is_empty() {
        return state;
    }
    let (_, text) = command(binary, &["funnel", "status"]);
    let text = text.trim().to_string();
    state["raw"] = json!(raw(&text));
    let lower = text.to_lowercase();
    let pattern = Regex::new(r"https://[A-Za-z0-9._-]+(?::\d+)?/?").unwrap();
    if let Some(found) = pattern.find(&text) {
        state["url"] = json!(found.as_str().trim_end_matches('/'));
    }
    if lower.contains("tailnet only") {
        state["verification"] = json!("tailnet-only");
        state["health"] = json!("healthy");
    } else if lower.contains("available on the internet")
        || lower.contains("funnel on")
        || lower.contains("public")
    {
        state["active"] = json!(true);
        state["configured"] = json!(true);
        state["is_public"] = json!(true);
        state["verification"] = json!("public");
        state["health"] = json!("critical");
    } else if lower.contains("no funnel") || lower.contains("not configured") {
        state["verification"] = json!("off");
        state["health"] = json!("healthy");
    } else {
        state["verification"] = json!("unknown");
        state["health"] = json!("unknown");
    }
    state
}

pub fn run(binary: &str) -> Value {
    json!({"serve": serve(binary), "funnel": funnel(binary)})
}

fn is_local_share(url: &str) -> bool {
    Url::parse(url).is_ok_and(|url| {
        url.scheme() == "http"
            && matches!(url.host_str(), Some("localhost" | "127.0.0.1" | "[::1]"))
            && url.port() == Some(8000)
            && url.path() == "/"
            && url.username().is_empty()
            && url.password().is_none()
            && url.query().is_none()
            && url.fragment().is_none()
    })
}

fn public_funnel(config: &Value) -> Option<bool> {
    if config.is_null() {
        return Some(false);
    }
    let config = config.as_object()?;
    if config.contains_key("error") || config.contains_key("Error") {
        return None;
    }
    let mut public = false;
    if let Some(funnel) = config.get("AllowFunnel").filter(|value| !value.is_null()) {
        for exposed in funnel.as_object()?.values() {
            public |= exposed.as_bool()?;
        }
    }
    if let Some(foreground) = config.get("Foreground").filter(|value| !value.is_null()) {
        for entry in foreground.as_object()?.values() {
            public |= public_funnel(entry)?;
        }
    }
    Some(public)
}

fn share_proxy(config: &Value) -> Option<(&str, &str)> {
    config["Web"]
        .as_object()?
        .iter()
        .find_map(|(host_port, vhost)| {
            let (host, port) = host_port.rsplit_once(':')?;
            let upstream = vhost["Handlers"]["/"]["Proxy"].as_str()?;
            let https = config["TCP"][port]["HTTPS"] == true;
            (port == "443" && host.ends_with(".ts.net") && https && is_local_share(upstream))
                .then_some((host, upstream))
        })
}

fn classify(config: Option<&Value>, installed: bool) -> Value {
    let proof = config.and_then(public_funnel);
    let proxy = config.and_then(share_proxy);
    let private = proof == Some(false) && proxy.is_some();
    let public = proof == Some(true);
    let (host, upstream) = proxy.unwrap_or(("", ""));
    json!({
        "serve": {"available": installed, "active": proxy.is_some(), "configured": proxy.is_some(),
            "url": if private { format!("https://{host}") } else { String::new() },
            "host": host, "route_path": if proxy.is_some() { "/" } else { "" }, "upstream": upstream,
            "upstream_tested": false, "upstream_reachable": false, "upstream_status": 0,
            "tailnet_only": private, "is_public": public && proxy.is_some(),
            "verification": if public && proxy.is_some() { "public" } else if private { "tailnet-only" }
                else if proof.is_some() { "off" } else { "unknown" },
            "health": if public && proxy.is_some() { "critical" } else if private { "healthy" }
                else if proof.is_some() { "inactive" } else { "unknown" },
            "source": "tailscale serve status --json"},
        "funnel": {"available": installed, "active": public, "configured": public, "is_public": public,
            "verification": if public { "public" } else if proof.is_some() { "off" } else { "unknown" },
            "health": if public { "critical" } else if proof.is_some() { "healthy" } else { "unknown" },
            "source": "tailscale serve status --json"}
    })
}

pub fn collect(binary: &str) -> Value {
    if binary.is_empty() {
        return classify(None, false);
    }
    let (ok, output) = command(binary, &["serve", "status", "--json"]);
    let config = ok
        .then(|| serde_json::from_str::<Value>(&output).ok())
        .flatten();
    classify(config.as_ref(), true)
}

pub fn share_start_blocker(tailnet: &Value) -> Option<&'static str> {
    let funnel = &tailnet["funnel"];
    if funnel["is_public"] == true {
        Some("Tailscale Funnel is public. Review it before starting Private Share.")
    } else if funnel["verification"] != "off" && funnel["verification"] != "tailnet-only" {
        Some("Could not verify that Tailscale Funnel is off. Check Tailscale and refresh.")
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn foreground_funnel_prevents_mixed_routes_from_looking_private() {
        let mut config = json!({
            "TCP": {"443": {"HTTPS": true}},
            "Web": {"desk.example.ts.net:443": {"Handlers": {"/": {"Proxy": "http://127.0.0.1:8000"}}}}
        });
        let private = classify(Some(&config), true);
        assert_eq!(private["serve"]["url"], "https://desk.example.ts.net");
        assert!(share_start_blocker(&private).is_none());
        config["Foreground"] =
            json!({"session": {"AllowFunnel": {"desk.example.ts.net:8443": true}}});
        let mixed = classify(Some(&config), true);
        assert_eq!(mixed["funnel"]["is_public"], true);
        assert_eq!(mixed["serve"]["url"], "");
        assert!(share_start_blocker(&mixed).is_some());
        assert!(share_start_blocker(&classify(None, true)).is_some());
    }

    #[test]
    fn unrelated_proxy_never_becomes_the_private_share_url() {
        let config = json!({
            "TCP": {"443": {"HTTPS": true}},
            "Web": {"desk.example.ts.net:443": {"Handlers": {"/": {"Proxy": "http://127.0.0.1:8080"}}}}
        });
        assert_eq!(classify(Some(&config), true)["serve"]["configured"], false);
    }
}
