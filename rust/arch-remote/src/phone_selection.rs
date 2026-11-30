//! Pick a mobile device from locally observed Tailscale peers.
use serde::Serialize;
use serde_json::{json, Value};
use std::path::PathBuf;

use crate::{atomic_json, home, now, read_json, runtime_dir, tailscale, Flock};

fn preference_path() -> PathBuf {
    home().join(".local/state/nyvorel/arch-remote/phone.json")
}

fn device_id(device: &Value) -> Option<&str> {
    device["id"].as_str().filter(|id| {
        (1..=128).contains(&id.len())
            && id
                .bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || b"_:-.".contains(&byte))
    })
}

fn candidates(tailnet: &Value) -> Vec<&Value> {
    let mut phones: Vec<_> = tailnet["devices"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|device| {
            device["is_self"] == false
                && device_id(device).is_some()
                && device["os"].as_str().is_some_and(|os| {
                    os.eq_ignore_ascii_case("android") || os.eq_ignore_ascii_case("ios")
                })
        })
        .collect();
    phones.sort_by(|left, right| {
        left["hostname"]
            .as_str()
            .cmp(&right["hostname"].as_str())
            .then_with(|| device_id(left).cmp(&device_id(right)))
    });
    phones
}

#[derive(Serialize)]
#[serde(rename_all = "kebab-case")]
enum SelectionState {
    Disconnected,
    NoDevices,
    ChooseDevice,
    SavedDeviceMissing,
    Selected,
}

fn apply(tailnet: &mut Value, preferred: Option<&str>) {
    let phones = candidates(tailnet);
    let (selected, status) = if tailnet["connected"] != true {
        (None, SelectionState::Disconnected)
    } else if let Some(id) = preferred {
        match phones
            .iter()
            .copied()
            .find(|device| device_id(device) == Some(id))
        {
            Some(device) => (Some(device), SelectionState::Selected),
            None => (None, SelectionState::SavedDeviceMissing),
        }
    } else {
        match phones.as_slice() {
            [] => (None, SelectionState::NoDevices),
            [device] => (Some(*device), SelectionState::Selected),
            _ => (None, SelectionState::ChooseDevice),
        }
    };
    let selection = json!({"status": status, "preferred_id": preferred,
        "selected_id": selected.and_then(device_id), "devices": phones});
    tailnet["phone"] = json!(selected);
    tailnet["phone_selection"] = selection;
}

pub fn collect() -> Value {
    let mut tailnet = tailscale::collect(true);
    let preference = read_json(&preference_path());
    apply(
        &mut tailnet,
        preference.as_ref().and_then(|value| value["id"].as_str()),
    );
    if let Some(confirm) = preference
        .as_ref()
        .and_then(|value| value.get("confirmed_login"))
    {
        let confirmed_at = confirm["at"].as_f64().unwrap_or_default();
        let selected_id = &tailnet["phone_selection"]["selected_id"];
        if selected_id.is_string()
            && confirm["id"] == *selected_id
            && confirmed_at > 0.0
            && (0.0..=86_400.0).contains(&(now() - confirmed_at))
        {
            tailnet["phone_selection"]["confirmed_login_at"] = json!(confirmed_at);
        }
    }
    tailnet
}

pub fn select(id: &str) -> Value {
    let Ok(_lock) = Flock::acquire(&runtime_dir().join("phone-preference.lock")) else {
        return json!({"error": true, "message": "Could not open your phone preferences."});
    };
    if !id.is_empty() {
        let tailnet = tailscale::collect(true);
        if tailnet["connected"] != true
            || !candidates(&tailnet)
                .iter()
                .any(|device| device_id(device) == Some(id))
        {
            return json!({"error": true, "message": "That phone is no longer reported by Tailscale. Refresh and choose again."});
        }
    }
    let preferred = (!id.is_empty()).then_some(id);
    if atomic_json(&preference_path(), &json!({"id": preferred})).is_err() {
        return json!({"error": true, "message": "Could not save your phone selection."});
    }
    json!({"ok": true, "message": "Phone selection saved."})
}

pub fn confirm_login(id: &str) -> Value {
    let Ok(_lock) = Flock::acquire(&runtime_dir().join("phone-preference.lock")) else {
        return json!({"error": true, "message": "Could not open your phone preferences."});
    };
    let tailnet = collect();
    if id.is_empty() || tailnet["phone_selection"]["selected_id"] != id {
        return json!({"error": true, "message": "Select the phone you used before confirming the sign-in."});
    }
    let preferred = &tailnet["phone_selection"]["preferred_id"];
    if atomic_json(
        &preference_path(),
        &json!({"id": preferred, "confirmed_login": {"id": id, "at": now()}}),
    )
    .is_err()
    {
        return json!({"error": true, "message": "Could not save your confirmation."});
    }
    json!({"ok": true, "message": "Marked this phone’s SSH sign-in as confirmed by you."})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_mobile_peers_are_candidates_and_saved_choice_is_respected() {
        let mut tailnet = json!({"connected": true, "devices": [
            {"id":"android", "hostname":"Pixel", "is_self":false, "os":"android", "online":true},
            {"id":"ios", "hostname":"iPhone", "is_self":false, "os":"iOS", "online":false},
            {"id":"laptop", "hostname":"s22", "is_self":false, "os":"linux"}
        ]});
        apply(&mut tailnet, None);
        assert_eq!(tailnet["phone_selection"]["status"], "choose-device");
        assert_eq!(
            tailnet["phone_selection"]["devices"]
                .as_array()
                .unwrap()
                .len(),
            2
        );
        apply(&mut tailnet, Some("ios"));
        assert_eq!(tailnet["phone"]["id"], "ios");
        apply(&mut tailnet, Some("missing"));
        assert!(tailnet["phone"].is_null());
        assert_eq!(tailnet["phone_selection"]["status"], "saved-device-missing");
        tailnet["connected"] = json!(false);
        apply(&mut tailnet, Some("ios"));
        assert!(tailnet["phone"].is_null());
        assert_eq!(tailnet["phone_selection"]["status"], "disconnected");
    }
}
