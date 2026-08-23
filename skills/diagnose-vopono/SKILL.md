name: diagnose-vopono
description: >
  Diagnose vopono VPN problems on this Omarchy machine: applications that fail
  to launch through a namespace, namespaces with no connectivity, DNS leaks or
  resolution failures inside the tunnel, killswitch/firewall lockups, daemon
  failures, and provider sync errors. Use when a vopono bar-widget "Diagnose"
  action was clicked, or the user asks why vopono/vopono exec/a netns
  application is failing. Triggers: vopono, netns, network namespace, VPN
  namespace, wireguard, openvpn, killswitch, vopono daemon.
---

# Diagnosing vopono

Work from evidence. The goal is an honest account of what is broken, not a
plausible-sounding story.

## Establish the facts

A facts bundle is usually provided (the plugin's `bin/diagnose-vopono` script
writes one to a temp file and passes the path in the prompt). Read it first. It
collects:

- `vopono --version`, `vopono status --json`, `vopono providers --json`
- `systemctl status vopono` / `is-active` for the privileged daemon
- recent `journalctl -u vopono` entries (root; the script tries sudo -n)
- host interfaces/routes, `ip netns list`
- per-namespace `ip addr`/`ip route` where readable
- sysctl forwarding/rp_filter state, firewall ruleset summaries
- the plugin's favourites file (`~/.config/vopono/omarchy.json`) and any
  captured launch output

If you have no facts file, gather the same items yourself before theorising.
Ask for the exact command that failed and what the user expected to happen.

## Where the bugs might live — file issues or PRs upstream

The two codebases involved are both on GitHub; once you have pinned a bug to
one of them, fix it at the source and raise a PR (the users are the
maintainers):

- **This Omarchy plugin** (QML widget: launch form, favourites, status,
  diagnostics glue): <https://github.com/jamesmcm/omarchy-vopono>
- **vopono itself** (Rust CLI + privileged daemon: namespaces, firewall,
  sync, providers): <https://github.com/jamesmcm/vopono>

How to attribute a fault:

- Wrong flags passed to `vopono exec`, mangled JSON parsing, UI/state bugs →
  the plugin repo.
- Daemon crashes, wrong exit codes, missing/incorrect JSON fields,
  namespace/firewall/DNS setup faults, sync failures → the vopono repo.
- Check the vopono version first (`vopono --version`, daemon version in the
  facts bundle); if the behaviour was already fixed upstream, say so and
  point at the upgrade instead of patching around it.

## Rule out the boring causes first

1. **Daemon down.** `/run/vopono.sock` missing means `sudo systemctl enable
   --now vopono`. Frontend launches refuse without it — this is by design so a
   GUI click never falls through to an interactive sudo prompt.
2. **Missing tools.** WireGuard tunnels need `wireguard-tools`; OpenVPN
   tunnels need `openvpn`. Check both are installed when the matching protocol
   is involved.
3. **Provider not synced.** `No synchronized server configuration …` means run
   `vopono sync <provider> --protocol <wireguard|openvpn>` interactively as
   the user. The widget's Sync button opens a terminal for exactly this.
4. **Single-instance browsers.** Firefox/Chromium/Brave/etc. already running
   on the host silently rejoin their existing process instead of entering the
   namespace. Close them first or use a separate profile. The widget blocks
   these launches up front; vopono only warns.

## Namespace is up but traffic does not flow

Compare **inside vs outside** the namespace:

```bash
sudo ip netns exec <ns> ip addr        # tunnel interface present? expected IPs?
sudo ip netns exec <ns> ip route       # default route via veth + tunnel?
sudo ip netns exec <ns> curl -4 https://ifconfig.co
```

Then check the plumbing:

- **Firewall/killswitch**: vopono installs per-namespace rules plus optional
  host killswitch rules. Compare `sudo iptables-save` (or `nft list ruleset`)
  inside and outside the netns; look for leftover rules from a crashed
  session blocking everything, or conflicts with other firewall managers
  (Tailscale, Docker, ufw).
- **sysctl**: `net.ipv4.ip_forward=1` is required for proxying;
  `rp_filter` on the veth/tunnel interfaces can drop asymmetric traffic.
- **DNS**: namespaces point resolv.conf at a local DNS proxy or the provider
  resolver. Test `sudo ip netns exec <ns> getent hosts ifconfig.co` — if name
  resolution fails but raw IPs work, suspect the DNS proxy port or the
  provider resolver.
- **OpenVPN liveness**: check the openvpn process actually runs inside the
  netns (`pgrep -a openvpn`) and the journal for TLS/auth errors.

## Correlate against the timeline

Match the first failure in `journalctl -u vopono` against:

- package upgrades (vopono/wireguard-tools/openvpn/iproute2),
- config edits under `~/.config/vopono/`,
- sleep/resume cycles (tunnels frequently die across suspend while the
  namespace looks alive).

## Fix hygiene

Prefer reversible fixes: stop namespaces cleanly (`vopono stop namespace <id>`
goes through the daemon), remove stale rules you can attribute to vopono, and
re-run `vopono sync` rather than hand-editing generated configs. Never disable
the killswitch permanently as a "fix" — say what it protects and let the user
decide.
