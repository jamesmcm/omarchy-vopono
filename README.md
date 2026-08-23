# Vopono for Omarchy 4

An Omarchy Quattro bar widget for routing individual applications through
vopono VPN namespaces.

![Vopono panel showing active VPN namespaces, favourites, and the launch form](preview.png)

The plugin is intentionally a thin shell frontend:

* Omarchy owns the bar, popup lifecycle, theme, keyboard focus, and desktop
  application library.
* This plugin owns the launch form, favourites, and error reporting.
* vopono owns namespaces, VPN setup, privilege, and process cleanup.

## Requirements

Vopono **0.10.22 or newer** is required — for both the CLI and the privileged
daemon — since the widget depends on the newer JSON interfaces; it checks
both at startup and shows an "Update vopono" warning with restart hints when
they are outdated. WireGuard tunnels need `wireguard-tools`; OpenVPN tunnels
need `openvpn` — the widget checks both and tells you what is missing before
launching.

Install the dependencies with the Omarchy package helpers:

~~~text
omarchy pkg aur add vopono-bin
omarchy pkg add wireguard-tools openvpn
~~~

Make sure the vopono executable is on the shell's PATH. For launching from
the widget, run the privileged daemon first:

~~~text
sudo systemctl enable --now vopono
~~~

The daemon is the main way to run applications through vopono, so its absence
is always called out prominently. The widget deliberately refuses to launch
when /run/vopono.sock is absent — this prevents a Quickshell click from
falling through to vopono's interactive sudo path.

## Providers and servers

The provider list only offers providers that are already synchronised with
vopono (reported by `vopono providers --json`), plus **Custom** for picking a
standalone WireGuard `.conf` or OpenVPN `.ovpn` file — the protocol is then
detected from the config contents. Protocol options come from each provider's
own capability report, and servers are chosen from a searchable list of that
provider's synced configs (with country flags where vopono reports them).

If your provider is missing from the list, sync it: the **Sync** button runs
plain `vopono sync` in a floating terminal, whose interactive TUI lets you
choose any provider and protocol — including first-time setup for providers
that aren't configured yet. vopono stamps `~/.config/vopono/.last-sync` when
a sync finishes; the widget watches that file and adds fresh configs to the
pickers automatically.

## Port forwarding

Providers that support port forwarding show a toggle in the launch form —
driven by the per-protocol capability map from `providers --json`, so e.g.
AirVPN over WireGuard vs OpenVPN is handled exactly. Two shapes are
supported:

* **Automatic** (PIA, AzireVPN…): the tunnel is launched with
  `--port-forwarding` and vopono obtains the port itself. The assigned port
  is shown right after launch and in the active namespace details.
* **Manual** (AirVPN): a port field appears and the launch uses
  `--open-ports <port>`; AirVPN users must add the port in their panel at
  airvpn.org/ports/ first (the form links to it).

Forwarded ports reported by `vopono status --json` are shown in the active
namespace details, and favourites remember your forwarding choice.

## Namespace health

The widget probes each active namespace with `vopono check <id> --json`
(routed through the daemon) shortly after launch and then on a configurable
interval. Healthy tunnels show their latency ("✓ 23 ms"); repeated failures
raise a dismissible "No connectivity" error pointing at the Diagnose action.

## Favourites

Use **Save** to add the current application + provider + server combination to
the favourites at the top of the panel. Each favourite has a play button to
launch it directly and a trash button to remove it; clicking the row also
launches it. When the chosen server's country is known, the favourite gets the
country's flag emoji. Favourites live in `~/.config/vopono/omarchy.json`.

## Safety guards

* **Dependencies** — launches are blocked with an explanatory notice when
  vopono itself, `wireguard-tools`, or `openvpn` are missing.
* **Single-instance browsers** — Firefox, Chromium, Chrome, Brave, Vivaldi,
  LibreWolf, Opera and Edge silently rejoin their existing host process if one
  is running, so traffic would never enter the namespace. The widget blocks
  those launches up front instead of letting vopono's warning scroll past.
* **Dismissible errors** — every error notice has an ✕ that clears it and
  refreshes status, plus a **Diagnose** button (see below).

## Diagnose with the Omarchy AI

The panel's **Diagnose** action runs `bin/diagnose-vopono`, which collects:

* `vopono status --json`, `providers --json`, daemon/journal state
* network namespace details, sysctl forwarding/rp_filter state
* firewall rules on the host and inside each namespace (when passwordless
  sudo is available; otherwise it prints the commands to run)

and hands everything to the default coding agent (`omarchy agent`) together
with the bundled `skills/diagnose-vopono/SKILL.md` playbook — the same flow as
`omarchy agent crash`. To make the skill discoverable outside the plugin you
can symlink it:

~~~text
ln -s ~/.config/omarchy/plugins/io.github.jamesmcm.vopono/skills/diagnose-vopono ~/.agents/skills/diagnose-vopono
~~~

## Install

From a checked-out plugin directory on an Omarchy 4 system:

~~~text
omarchy plugin validate .
omarchy plugin add <repository-url> --enable --yes
~~~

For a manual install, copy this directory to
~/.config/omarchy/plugins/io.github.jamesmcm.vopono/, then run:

~~~text
omarchy-shell shell rescanPlugins
omarchy plugin enable io.github.jamesmcm.vopono
~~~

Add or move the widget with the normal Omarchy bar commands. The manifest
defaults to the right section.

## Remove

~~~text
omarchy plugin remove io.github.jamesmcm.vopono --yes
~~~

Or manually delete
~/.config/omarchy/plugins/io.github.jamesmcm.vopono/, then run:

~~~text
omarchy-shell shell rescanPlugins
~~~

Removing the plugin leaves vopono, the daemon, and your saved favourites
(~/.config/vopono/omarchy.json) untouched; delete that file separately if you
also want to drop your favourites.

## License

MIT — see [LICENSE.md](LICENSE.md).

## Current vopono interface

The plugin targets the JSON interfaces of the current vopono CLI:

* `vopono status --json` — daemon availability, namespaces, applications,
  per-server country metadata
* `vopono providers --json` — which providers have synced configs and which
  protocols they support
* `vopono servers <provider> --protocol <protocol> --json` — synced configs
  with country codes for flag emojis
* `vopono exec ...`, `vopono stop ...`
* `vopono sync ...` (in a floating terminal via the Sync button)

Older builds that predate `status --json` fall back to the legacy TSV
`list` commands; parsing lives centrally in VoponoParser.js and is covered by
the node test-suite.

## Keyboard shortcuts

With the panel open:

* Esc closes it.
* j/k or Up/Down moves through active namespaces and favourites.
* Enter loads the selected favourite into the launch form (the ▶ button on a
  favourite launches it directly).
* x kills the hovered running application / namespace (also via the ✕ and
  Kill-all buttons in the ACTIVE section).
* r refreshes status (silently — there is no busy state).
* s opens the sync terminal (`vopono sync`, choose providers in its TUI).
* l launches the current form.
* e saves the current form as a favourite.
* a, p, and o open the application, provider, and protocol pickers.
* / opens the server search (or the custom-config picker when Custom is
  selected).
* Tab/Shift+Tab switches between Omarchy bar panels.

## Validation without Omarchy

Quickshell is intentionally not required in this repository's development
environment. The pure JavaScript parser and desktop-entry helpers can be
checked with:

~~~text
node tests/parser.test.js
~~~

On an Omarchy 4 machine, additionally run omarchy plugin validate ., copy the
plugin into the user plugin directory, and test panel focus, bar placement,
theme changes, daemon errors, launch, and external status changes.
