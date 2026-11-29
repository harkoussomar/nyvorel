<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/nyvorel-mark.svg" />
  <img src="./assets/nyvorel-mark-dark.svg" alt="Nyvorel moon logo" width="192" />
</picture>

# Nyvorel Shell

### A cohesive Hyprland + Quickshell desktop environment for Arch Linux.

**Fluid shell UI · integrated desktop workflows · recoverable installation · portable source**

[![Release](https://img.shields.io/github/v/release/harkoussomar/nyvorel?style=flat-square&label=release)](https://github.com/harkoussomar/nyvorel/releases/latest)
[![License](https://img.shields.io/github/license/harkoussomar/nyvorel?style=flat-square)](./LICENSE)
[![Stars](https://img.shields.io/github/stars/harkoussomar/nyvorel?style=flat-square)](https://github.com/harkoussomar/nyvorel/stargazers)
![Arch Linux](https://img.shields.io/badge/Arch_Linux-target-1793D1?style=flat-square&logo=archlinux&logoColor=white)
![Hyprland](https://img.shields.io/badge/Hyprland-compositor-58E1FF?style=flat-square)
![Quickshell](https://img.shields.io/badge/Quickshell-shell-7AA2F7?style=flat-square)

[**Install**](#quick-start) ·
[**Explore**](#the-nyvorel-experience) ·
[**Architecture**](#how-it-fits-together) ·
[**Documentation**](#documentation) ·
[**Release v0.1.6**](https://github.com/harkoussomar/nyvorel/releases/tag/v0.1.6)

</div>


<!-- NYVOREL_SHOWCASE_HERO_START -->
<p align="center">
  <img
    src="./assets/showcase/hero-desktop.webp"
    alt="Nyvorel desktop with a blue diver wallpaper, top bar, and analog clock"
    width="100%"
  />
</p>

<p align="center">
  <sub>Nyvorel running on Hyprland with a wallpaper-derived palette.</sub>
</p>
<!-- NYVOREL_SHOWCASE_HERO_END -->

---

## What is Nyvorel?

Nyvorel is a desktop shell and workflow layer built around **Hyprland** and
**Quickshell**.

It is designed as one connected environment rather than a loose collection of
dotfiles: the shell, session lifecycle, desktop services, appearance,
application integrations, recovery tooling, and user workflows are meant to
behave as parts of the same system.

Nyvorel began as a derivative of
[`end-4/dots-hyprland`](https://github.com/end-4/dots-hyprland) / Illogical
Impulse and has since been extensively redesigned with its own identity,
modules, services, UX, lifecycle model, and tooling.

> **Current stable release:** [`v0.1.6`](https://github.com/harkoussomar/nyvorel/releases/tag/v0.1.6)
> The desktop workflows below describe the development branch. For stable
> installations, follow the README included with the release.

## At a glance

| | |
| --- | --- |
| **Platform** | Arch Linux |
| **Compositor** | Hyprland |
| **Desktop shell** | Quickshell |
| **Service lifecycle** | systemd user services |
| **Automation / tooling** | Rust + Bash + Python |
| **Current release** | `v0.1.6` |
| **License** | GPL-3.0 |
| **Install model** | Manifest-backed, backup-first, recoverable |

## The Nyvorel experience

<table>
<tr>
<td width="50%" valign="top">

### Shell & interaction

- Horizontal and vertical bars with configurable utilities, workspace icons,
  weather, and tray controls
- Keyboard-first launcher with app, clipboard, emoji, math, and action search
- Screenshot and screen recording controls with precision selection, delay,
  and independent system audio and microphone switches
- Notifications, media controls, network operations, and battery controls
- Editable shortcut guide backed by the active Hyprland bindings

</td>
<td width="50%" valign="top">

### System workflows

- Operations Workbench with Overview, Runtime, Jobs, and Diagnostics
- Optional Backup & Recovery and Arch Remote tools
- Graphical SDDM sign-in and a Quickshell session lock
- managed Quickshell lifecycle
- systemd user services
- desktop-aware helpers
- recovery-oriented installation

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Integrated appearance

- Appearance controls in Settings with theme sources, motion, corners,
  app theming, and saved looks
- A floating wallpaper carousel with live palette preview and cached thumbnails
- terminal theme synchronization
- Fish and Kitty integration
- application style synchronization
- integrations for tools such as btop, Dolphin, Fuzzel, and Zed

</td>
<td width="50%" valign="top">

### Reliability by design

- portable public source
- explicit `@HOME@` materialization
- timestamped installation backups
- machine-readable install manifests
- safe uninstall / restore
- protection for post-install user edits

</td>
</tr>
</table>


<!-- NYVOREL_SHOWCASE_GALLERY_START -->
## Showcase

Screenshots from the Nyvorel desktop.

<table>
<tr>
<td width="50%" valign="top">
  <img src="./assets/showcase/settings-overview.webp" alt="Nyvorel Settings" width="100%" />
  <br />
  <sub><b>Nyvorel Settings</b> — shell behavior, wallpaper, interface and service configuration in one place.</sub>
</td>
<td width="50%" valign="top">
  <p>Open Settings with <kbd>Super</kbd> + <kbd>I</kbd>. The Appearance page contains theme sources, surfaces and motion, corners, app theming, and saved looks.</p>
  <p>Open the wallpaper picker with <kbd>Super</kbd> + <kbd>R</kbd> to preview a wallpaper and its generated theme before applying it.</p>
</td>
</tr>
</table>

<p align="center">
  <img src="./assets/showcase/shortcuts.webp" alt="Nyvorel shortcut guide with editable bindings" width="100%" />
  <br />
  <sub><b>Shortcuts</b> · Search for an action, change its key combination, or restore defaults.</sub>
</p>

<p align="center">
  <img src="./assets/showcase/quick-controls.webp" alt="Nyvorel quick controls and notification history attached to the navbar" width="100%" />
  <br />
  <sub><b>Quick controls</b> · Adjust brightness, volume, and connectivity alongside notifications.</sub>
</p>
<!-- NYVOREL_SHOWCASE_GALLERY_END -->

## AUR Git candidate (not yet published)

Phase 7C prepares a validated `nyvorel-git` development package recipe
under [`packaging/aur/nyvorel-git`](packaging/aur/nyvorel-git).
It is **not submitted to AUR** and does not replace the stable `v0.1.6`
source-clone instructions below. Details: [PACKAGING.md](PACKAGING.md).

## Quick start

### 1. Requirements

The current release can configure a **minimal Arch Linux**
installation with working internet and sudo; Hyprland and Quickshell do not
need to be preinstalled. This workflow is included in `v0.1.2`.

The versioned dependency contract covers diagnostic groups; `setup.sh` is the
complete minimal-Arch package plan for the desktop:

- [`dependencies/arch.json`](dependencies/arch.json) — machine-readable contract;
- [`DEPENDENCIES.md`](DEPENDENCIES.md) — required/optional/test-only policy.

The supported core includes Hyprland, Quickshell (`qs` or `quickshell`),
systemd user services, Python 3, Bash/GNU userland, D-Bus session integration
and Git for the safe update lifecycle.

Source installs and source updates also require Rust Cargo to compile the
eight native helpers from their pinned lockfiles. Arch packages use Rust only
at build time. The speed test calls an installed Ookla `speedtest` command;
the third-party executable is not bundled.

Feature-specific applications are classified as optional. Missing optional
dependencies do not make unrelated Nyvorel functionality unsupported.

After installation, `nyvorel doctor` checks the dependency contract as part of
live-session diagnostics. Use `nyvorel doctor --no-session --dependencies` for
an explicit read-only dependency preflight outside the graphical session.

`nyvorel bootstrap` turns missing required dependencies into a read-only Arch
package plan. Run `nyvorel bootstrap --list-optional` to discover feature IDs,
then select only the features you want with `--optional ID`. Bootstrap never
installs packages or invokes an AUR helper.

### 2. Clone the source

```sh
git clone https://github.com/harkoussomar/nyvorel.git
cd nyvorel
```

### 3. Review the complete setup plan

```sh
./setup.sh --plan
```

### 4. Install from an interactive terminal

```sh
./setup.sh --install --yes
```

The setup runs a full `pacman -Syu` when packages are missing, shows pacman's
transaction for review, installs official Arch packages, materializes backed-up
user files, creates an isolated color environment, and seeds a wallpaper and
palette. It does not install from AUR or enable a VPN or remote service. The
terminal must have a PTY, including when connecting over SSH (`ssh -t`).

Keep the default package list for the quickest path to the desktop. On first
login, **Nyvorel Starter** offers a searchable list of optional apps, with
Calculator, Ark, and Okular preselected when missing. Review the selection and
download estimate before opening the installer, or skip and return from
**Settings → About → Choose your apps**. The installer opens a separate Kitty
window for the administrator prompt and pacman’s final confirmation.
The command-line opt-ins in `./setup.sh --help` remain available for provisioning.

On a fresh Arch installation, setup installs SDDM with a sign-in theme based on
Nyvorel's lock screen, enables graphical login for the next boot, and preselects
Nyvorel. Sign in with your normal account to start Hyprland, Quickshell, and
Nyvorel's user services automatically. If you already have a display manager,
select **Nyvorel** in its session menu once.

Use `--no-graphical-login` for a text-console setup. Start that session with
`~/.local/bin/nyvorel session`.

The setup refuses to replace existing managed files
unless you review the conflict and pass `--replace-existing`, which backs them
up. It records the installation under
`~/.local/state/nyvorel/installations/`.

Nyvorel uses Hyprland's native Lua configuration on 0.56.2. This removes the
deprecated `.conf` entry point, but Hyprland 0.57 has not yet been tested on a
released build. Software-rendered VMs can show high compositor CPU use. See
[`INSTALL.md`](./INSTALL.md) for hardware and recovery limits.

See [`INSTALL.md`](./INSTALL.md) for the complete installation and recovery
model.

## Keyboard shortcuts

Press **Super + /** to open the searchable guide. It reads the shortcuts
currently loaded by Hyprland, including custom bindings with descriptions.
Click a shortcut to edit its description. To rebind it, click the key field, press the new combination, then select Save. Press Esc to cancel recording.
Nyvorel checks the running bindings for conflicts before applying the change.
**Restore defaults** clears edits made in the guide and restores the bindings
defined in your configuration files.

Tap **Super** and type to search. Use **↑** and **↓** to select a result and
**Enter** to open or copy it. **Super + V** opens clipboard history, **Super + .**
opens emoji, and **Super + Tab** opens the workspace overview. In search,
**Alt + L** starts Google Lens and **Alt + M** starts or stops music recognition.
Use `;` for clipboard history, `:` for emoji, `/` for actions, `=` for math,
`?` for the web, `>` for applications, or `$` to run a shell command.

| Shortcut | Action |
| --- | --- |
| Tap Super | Search and launch |
| Super + / or Super + \ | Open the editable shortcut guide |
| Super + I | Open Settings |
| Super + R | Change wallpaper |
| Super + A | Open Operations |
| Super + Tab | Open the workspace overview |
| Super + V | Open clipboard history |
| Super + . | Open the emoji picker |
| Super + N | Open notifications and controls |
| Super + Shift + S | Open screenshots and recording |
| Super + Shift + A | Search a selected region with Google Lens |
| Super + Shift + X | Copy recognized text from a selected region |
| Super + L | Lock the desktop |
| Super + Y | Open Arch Remote when enabled |
| Super + U | Open Backup & Recovery when enabled |

In the capture selector, press **1** for Region or **2** for Screen. Press
**V** to switch between Photo and Video. Both modes offer a capture delay
with **D**. In Region, press **P** for precision mode, then drag inside the
selection to move it or drag a corner to resize it. Press **Enter** to capture
or **Esc** to dismiss the selector. Use the floating controls to pause,
resume, or stop a recording. **System audio** records the default output,
and **Microphone** records the default input. You can enable either or both.
Reopen the selector during a recording to take a screenshot.

Set the screenshot destination under **Settings → Services → Storage &
performance → Screenshot output**. Use the screenshot preview to annotate,
copy recognized text, open the destination folder, or search with Google Lens.

Arch Remote and Backup & Recovery start disabled. You can enable either in
**Settings → Services → Optional tools**. Turning a tool off frees its shortcut
for your own bindings and preserves any existing tool configuration.

## First-run guide

After setup, use the read-only onboarding command:

```sh
nyvorel welcome --no-session  # installed files, dependencies and safe next steps
nyvorel welcome               # additionally check your current Hyprland session
```

The guide distinguishes required dependencies from optional features, highlights
Doctor findings with suggested fixes, and never installs packages, enables
services or changes configuration. Use `nyvorel welcome --json` for automation.
This guided first-run feature is included in `v0.1.2`.

Package-installed users can complete the graphical setup once with
`nyvorel install --with-graphical-login --yes`. Replace `--yes` with
`--dry-run` to review the plan first.

## Safe recovery is part of the install model

Nyvorel does not treat uninstall as an afterthought.

```sh
./uninstall.sh --yes
```

The recovery flow:

1. reads the installation manifest;
2. verifies managed-file checksums;
3. restores files that existed before installation;
4. removes files created by Nyvorel;
5. refuses to overwrite files you edited after installation.

When you explicitly choose forced recovery, changed files are archived first:

```sh
./uninstall.sh --yes --force-changed
```

Runtime/user state under `~/.config/nyvorel` is intentionally retained.

## Diagnose Nyvorel

Nyvorel includes a read-only doctor command for installation and session health:

```sh
nyvorel doctor
```

Use a full managed-file checksum pass when investigating drift:

```sh
nyvorel doctor --deep
```

For scripts and support reports:

```sh
nyvorel doctor --json
```

The doctor checks the installed shell/CLI, installation manifest, managed-file
integrity, install-time path materialization, runtime JSON configuration,
systemd user services, Quickshell availability, the Hyprland session, and
Hyprland configuration errors. It does not modify files or restart services.

Warnings do not change the normal exit code; `--strict` makes warnings
non-zero. `--home PATH --no-session` can inspect an alternate installation
without touching the live desktop session.

## Update safely

Nyvorel updates are manifest-aware and preserve the original pre-Nyvorel
recovery baseline instead of treating the currently installed Nyvorel files as
a new backup baseline.

Preview an update from the source checkout recorded by the current installation:

```sh
nyvorel update --dry-run
```

Resolve the latest stable non-draft/non-prerelease semantic GitHub Release,
review the plan, then apply:

```sh
nyvorel update --fetch --dry-run
nyvorel update --fetch --yes
```

Development/main is explicit opt-in:

```sh
nyvorel update --fetch --channel development --dry-run
nyvorel update --fetch --channel development --yes
```

To reload the user services after the filesystem update:

```sh
nyvorel update --fetch --yes --activate
```

If a managed file was edited or removed locally, update stops before mutation.
When you explicitly use `--force-changed`, existing edited files are archived
under the new installation state before candidate files replace them:

```sh
nyvorel update --fetch --yes --force-changed
```

You can also update from an explicitly prepared source tree:

```sh
nyvorel update --source /path/to/nyvorel --dry-run
```

The update transaction carries forward original backups, restores or removes
files that a newer source no longer manages, writes a fresh manifest, and
rolls back the filesystem and `current-install` pointer if the transaction
fails.

## How it fits together

```mermaid
flowchart LR
    H["Hyprland session"]
    S["systemd --user"]
    Q["nyvorel-quickshell.service"]
    N["Quickshell · nyvorel"]

    H --> S
    S --> Q
    Q --> N

    N --> UI["Shell surfaces"]
    N --> OPS["Operations Center"]
    N --> BR["Backup & Recovery"]
    N --> AR["Arch Remote"]
    N --> NET["Network operations"]

    S --> SYNC["Style / theme sync"]
    SYNC --> APPS["Kitty · Fish · btop · Dolphin · Fuzzel · Zed"]
```

Hyprland starts the Nyvorel session lifecycle, systemd owns long-running user
services, and Quickshell owns the primary desktop experience.

## Portability model

The public repository never embeds the maintainer's home directory.

Files that need an absolute target-user path use the source token:

```text
@HOME@
```

For `v0.1.0`, the installer materializes those templates at install time while
leaving the public source unchanged.

This gives Nyvorel a clean separation between:

```text
public source
    ↓
install-time materialization
    ↓
user-specific runtime
```

Read [`PORTABILITY.md`](./PORTABILITY.md) for the complete model.

## Repository map

```text
nyvorel/
├── quickshell/       # shell, modules, services, UI and workflows
├── hypr/             # Hyprland integration and configuration
├── systemd/          # portable user-unit templates
├── bin/              # Nyvorel helper commands
├── integrations/     # Fish / Kitty integration
├── assets/           # Nyvorel project assets
├── runtime-config/   # runtime-state boundary documentation
├── LICENSES/         # component / third-party license evidence
├── install.sh
└── uninstall.sh
```

## Update channels

Nyvorel now has an explicit release/update policy in [`RELEASES.md`](./RELEASES.md).
Stable is defined as the default remote channel and resolves immutable semantic
release tags. Development is opt-in and tracks `origin/main`.

**Implementation status:** Phase 6B implements the contract. A plain
`nyvorel update --fetch` resolves stable releases; development/main requires
`--channel development`.

## Release candidate preflight

Maintainers can validate a prepared semantic-version release candidate without
publishing anything:

```sh
scripts/release/preflight.sh --version 0.1.6 --require-clean
```

See [`RELEASES.md`](./RELEASES.md) for release invariants and tag-stage preflight.

## Release publication

Maintainers should plan a release before allowing any mutation:

```sh
scripts/release/publish.sh --version 0.1.6
```

Actual publication requires `--publish --yes`. The publisher verifies exact
`origin/main`, the full main CI suite, an immutable release tag, the full tag CI
suite, and only then creates/verifies the stable GitHub Release.

See [`RELEASES.md`](./RELEASES.md) for resume and immutability rules.

## Documentation

| Guide | Purpose |
| --- | --- |
| [`INSTALL.md`](./INSTALL.md) | installation, activation, backup, uninstall, and recovery |
| [`PORTABILITY.md`](./PORTABILITY.md) | source portability and `@HOME@` materialization |
| [`CONTRIBUTING.md`](./CONTRIBUTING.md) | contribution workflow and source boundaries |
| [`CHANGELOG.md`](./CHANGELOG.md) | public release history |
| [`PROVENANCE.md`](./PROVENANCE.md) | upstream and source provenance |
| [`RELEASES.md`](./RELEASES.md) | stable/development channels and release invariants |
| [`PACKAGING.md`](./PACKAGING.md) | Arch package ownership, user lifecycle boundary, and Phase 7 packaging rules |
| [`INHERITED_ASSETS.md`](./INHERITED_ASSETS.md) | inherited asset policy |
| [`THIRD_PARTY_NOTICES.md`](./THIRD_PARTY_NOTICES.md) | third-party notices |
| [`TRADEMARKS.md`](./TRADEMARKS.md) | trademark and affiliation notices |

The documentation website is maintained in the separate `nyvorel-web`
repository. Its development setup guide should be deployed alongside the
matching public Nyvorel source revision.

## Project direction

`v0.1.0` establishes the public source, release model, portability boundary,
installer, and recovery lifecycle.

Post-release infrastructure now includes deterministic dependency/bootstrap
validation, stable/development update channels, release preflight/publication
tooling, and pristine-Arch install/upgrade/recovery regression coverage.

Phase 7B implements the Arch package boundary: `PKGBUILD`, `.SRCINFO`,
package-owned `/usr` payload, package-aware user materialization, explicit
source-clone migration, package sync, and pristine-Arch package lifecycle
regression are now part of the repository.

The package is not published to AUR yet; `v0.1.6` is available as a source
release.

Next focus areas include:

- package installation UX and release-distribution polish;
- richer visual showcase and project website;
- complete user and technical documentation.

## Contributing

Contributions are welcome.

Please read [`CONTRIBUTING.md`](./CONTRIBUTING.md) before opening a pull request,
especially when adding third-party code or assets.

## Upstream, licensing & attribution

Nyvorel is distributed under **GPL-3.0** as a substantially modified derivative
of [`end-4/dots-hyprland`](https://github.com/end-4/dots-hyprland).

Upstream attribution, component licensing, inherited-asset documentation, and
third-party notices are intentionally preserved.

See:

- [`LICENSE`](./LICENSE)
- [`NOTICE.md`](./NOTICE.md)
- [`PROVENANCE.md`](./PROVENANCE.md)
- [`THIRD_PARTY_NOTICES.md`](./THIRD_PARTY_NOTICES.md)
- [`INHERITED_ASSETS.md`](./INHERITED_ASSETS.md)
- [`TRADEMARKS.md`](./TRADEMARKS.md)
- [`LICENSES/`](./LICENSES/)

Third-party names, logos, and marks remain the property of their respective
owners. Nyvorel is an independent community project and is not affiliated with
or endorsed by the third parties represented by those assets.

---

<div align="center">

**Nyvorel Shell**

Built around Hyprland. Shaped into its own system.

[Latest release](https://github.com/harkoussomar/nyvorel/releases/latest)
·
[Changelog](./CHANGELOG.md)
·
[Contributing](./CONTRIBUTING.md)

</div>

### Clean-machine regression

CI also validates Nyvorel from a pristine Arch Linux container using a brand-new non-root home. The regression covers installation, manifest confinement, template materialization, the installed CLI and Doctor, non-mutating update planning, and recovery.
