//! Read-only `ss` listener enumeration for the live exposure audit.
use regex::Regex;
use serde_json::{json, Value};
use std::net::IpAddr;
use std::process::Command;
use std::sync::LazyLock;
use std::time::Duration;

use crate::process;

static PROCESS: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"\(\("([^"]+)",pid=(\d+)"#).expect("fixed ss process regex"));

fn split_endpoint(endpoint: &str) -> Option<(&str, i64)> {
    let (address, port) = endpoint.trim().rsplit_once(':')?;
    if port.is_empty() || !port.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    let address = if address.starts_with('[') {
        let (address, suffix) = address.strip_prefix('[')?.split_once(']')?;
        if !suffix.is_empty() && !suffix.starts_with('%') {
            return None;
        }
        address
    } else {
        address
    };
    Some((address, port.parse().ok()?))
}

fn ss(args: &[&str]) -> Option<process::Output> {
    process::run(Command::new("ss").args(args), Duration::from_secs(5))
        .ok()
        .flatten()
}

pub fn run(ipv4: &str, ipv6: &str) -> Value {
    collect(ipv4, ipv6).unwrap_or_else(|message| json!({"error": true, "message": message}))
}

fn ip(address: &str) -> Option<IpAddr> {
    address
        .split('%')
        .next()?
        .parse::<IpAddr>()
        .ok()
        .map(|value| value.to_canonical())
}

pub fn collect(ipv4: &str, ipv6: &str) -> Result<Value, &'static str> {
    let first = ss(&["-H", "-lntp"]);
    let output = if first.as_ref().is_some_and(|item| item.status.success()) {
        first
    } else {
        ss(&["-H", "-lnt"])
    };
    let output = output
        .filter(|output| output.status.success())
        .ok_or("Could not inspect local TCP listeners.")?;
    parse(&output.stdout, ipv4, ipv6)
}

fn parse(stdout: &str, ipv4: &str, ipv6: &str) -> Result<Value, &'static str> {
    let tailnet = [ip(ipv4), ip(ipv6)];
    let mut entries = Vec::new();
    for line in stdout.lines().filter(|line| !line.trim().is_empty()) {
        let columns: Vec<&str> = line.split_whitespace().collect();
        let endpoint = columns
            .get(3)
            .copied()
            .ok_or("Could not parse a local TCP listener.")?;
        let (address, port) = split_endpoint(endpoint)
            .filter(|(_, port)| (1..=65535).contains(port))
            .ok_or("Could not parse a local TCP listener.")?;
        let capture = PROCESS.captures(line);
        let process = capture
            .as_ref()
            .map(|cap| cap[1].to_string())
            .unwrap_or_default();
        let pid = capture
            .as_ref()
            .and_then(|cap| cap[2].parse::<i64>().ok())
            .unwrap_or(0);
        let address_ip = ip(address);
        let bind_scope =
            if address_ip.is_some_and(|address| address.is_loopback()) || address == "localhost" {
                "loopback"
            } else if address_ip.is_some_and(|address| address.is_unspecified()) || address == "*" {
                "all-interfaces"
            } else if address_ip.is_some() && tailnet.contains(&address_ip) {
                "tailnet"
            } else {
                "bound"
            };
        let scope = match bind_scope {
            "loopback" => "localhost",
            "tailnet" => "tailscale",
            other => other,
        };
        entries.push(json!({"protocol": "tcp", "address": address, "port": port,
            "endpoint": endpoint, "scope": scope, "bind_scope": bind_scope,
            "process": process, "pid": pid}));
    }
    Ok(json!(entries))
}

#[cfg(test)]
mod tests {
    use super::parse;

    #[test]
    fn only_known_local_addresses_are_tailnet() {
        let output = "LISTEN 0 32 100.96.15.1:5900 0.0.0.0:*\n\
                      LISTEN 0 32 100.96.15.2:5900 0.0.0.0:*\n\
                      LISTEN 0 32 [fd7a:115c:a1e0:0:0:0:0:1]%tailscale0:5900 [::]:*";
        let parsed = parse(output, "100.96.15.2", "fd7a:115c:a1e0::1").unwrap();
        assert_eq!(parsed[0]["bind_scope"], "bound");
        assert_eq!(parsed[1]["bind_scope"], "tailnet");
        assert_eq!(parsed[2]["bind_scope"], "tailnet");
    }

    #[test]
    fn empty_and_unparseable_results_are_distinct() {
        assert!(parse("\n", "", "").unwrap().as_array().unwrap().is_empty());
        assert!(parse("unexpected output", "", "").is_err());
    }
}
