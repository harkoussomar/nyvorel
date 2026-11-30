//! Derive the next setup state from current, local evidence.
use serde::Serialize;
use serde_json::Value;

#[derive(Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "kebab-case")]
enum Step {
    InstallTailscale,
    StartTailscale,
    ConnectTailscale,
    ApproveTailscale,
    CheckTailscale,
    InstallSsh,
    ConfigureSsh,
    StartSsh,
    VerifySsh,
    RepairSsh,
    AddPhone,
    ChoosePhone,
    TestPhone,
    Ready,
}

#[derive(Serialize)]
pub struct Setup {
    next_step: Step,
    network_connected: bool,
    recovery_configured: bool,
    phone_selected: bool,
    phone_login_observed: bool,
    phone_login_user_confirmed: bool,
}

pub fn derive(state: &Value, phone: &Value) -> Setup {
    let tailnet = &state["tailscale"];
    let sshd = &state["services"]["sshd"];
    let ssh = &state["ssh"];
    let network_connected = tailnet["connected"] == true;
    let key_configured = ssh["authorized_key_configured"]
        .as_bool()
        .unwrap_or(ssh["authorized_keys_exists"] == true);
    let recovery_configured = sshd["running"] == true && sshd["ready"] == true && key_configured;
    let phone_selected = tailnet["phone_selection"]["selected_id"].is_string();
    let phone_login_observed = phone["readiness"]["ssh"]["state"] == "observed";
    let phone_login_user_confirmed = phone["readiness"]["ssh"]["state"] == "user-confirmed";
    let next_step = if !network_connected {
        if tailnet["available"] != true {
            Step::InstallTailscale
        } else if state["services"]["tailscaled"]["loaded"] == true
            && state["services"]["tailscaled"]["running"] != true
        {
            Step::StartTailscale
        } else if tailnet["backend_state"] == "NeedsMachineAuth" {
            Step::ApproveTailscale
        } else if matches!(
            tailnet["backend_state"].as_str(),
            Some("NeedsLogin" | "Stopped")
        ) {
            Step::ConnectTailscale
        } else {
            Step::CheckTailscale
        }
    } else if sshd["loaded"] != true {
        Step::InstallSsh
    } else if !key_configured {
        Step::ConfigureSsh
    } else if sshd["running"] != true {
        Step::StartSsh
    } else if ssh["effective_verified"] != true {
        Step::VerifySsh
    } else if !recovery_configured {
        Step::RepairSsh
    } else if !phone_selected {
        if tailnet["phone_selection"]["devices"]
            .as_array()
            .is_some_and(|devices| !devices.is_empty())
        {
            Step::ChoosePhone
        } else {
            Step::AddPhone
        }
    } else if !phone_login_observed && !phone_login_user_confirmed {
        Step::TestPhone
    } else {
        Step::Ready
    };
    Setup {
        next_step,
        network_connected,
        recovery_configured,
        phone_selected,
        phone_login_observed,
        phone_login_user_confirmed,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn clean_install_can_progress_until_phone_login_is_observed() {
        let mut state = json!({"tailscale": {"available":false},
            "services":{"sshd":{"loaded":false}, "tailscaled":{}}, "ssh":{}});
        let mut phone = json!({"readiness":{"ssh":{"state":"unavailable"}}});
        assert_eq!(derive(&state, &phone).next_step, Step::InstallTailscale);
        state["tailscale"]["available"] = json!(true);
        state["tailscale"]["backend_state"] = json!("NeedsLogin");
        assert_eq!(derive(&state, &phone).next_step, Step::ConnectTailscale);
        state["tailscale"]["backend_state"] = json!("NeedsMachineAuth");
        assert_eq!(derive(&state, &phone).next_step, Step::ApproveTailscale);
        state["tailscale"]["connected"] = json!(true);
        assert_eq!(derive(&state, &phone).next_step, Step::InstallSsh);
        state["services"]["sshd"] = json!({"loaded":true, "running":true, "ready":true});
        assert_eq!(derive(&state, &phone).next_step, Step::ConfigureSsh);
        state["ssh"] = json!({"authorized_keys_exists":true, "effective_verified":true});
        assert_eq!(derive(&state, &phone).next_step, Step::AddPhone);
        state["tailscale"]["phone_selection"] = json!({"devices":[{"id":"one"},{"id":"two"}]});
        assert_eq!(derive(&state, &phone).next_step, Step::ChoosePhone);
        state["tailscale"]["phone_selection"]["selected_id"] = json!("two");
        assert_eq!(derive(&state, &phone).next_step, Step::TestPhone);
        phone["readiness"]["ssh"]["state"] = json!("observed");
        assert_eq!(derive(&state, &phone).next_step, Step::Ready);
    }
}
