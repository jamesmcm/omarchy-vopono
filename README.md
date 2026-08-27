# Vopono for Omarchy 4

An Omarchy Quattro bar widget for routing individual applications through
vopono VPN namespaces.

The plugin is intentionally a thin shell frontend:

* Omarchy owns the bar, popup lifecycle, theme, keyboard focus, and desktop
  application library.
* This plugin owns the small form and saved routes.
* vopono owns namespaces, VPN setup, privilege, and process cleanup.

## Requirements

The plugin needs vopono and its tunnel backends installed and on PATH:

* vopono
* wireguard-tools (provides `wg` / `wg-quick`) for WireGuard tunnels
* openvpn for OpenVPN tunnels

Install vopono and make sure the executable is on the shell's PATH. For
launching from the widget, run the privileged daemon first:

~~~text
sudo systemctl enable --now vopono
~~~

The widget deliberately refuses to launch when /run/vopono.sock is absent.
This prevents a Quickshell click from falling through to vopono's interactive
sudo path.

Provider configuration still needs to be synchronized with vopono. The panel
can start a provider sync, or it can be done in a terminal:

~~~text
vopono sync Mullvad --protocol Wireguard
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

## Current vopono interface

The MVP targets the CLI currently shipped by vopono:

* vopono list namespaces
* vopono list applications
* vopono servers <provider> --protocol <protocol>
* vopono exec ...
* vopono sync ...

Status and server output are parsed centrally in VoponoParser.js. The parser
also accepts the structured status shape described in PLAN.md, so adding a
future JSON command does not require changing the panel model.

Saved routes are stored separately from Omarchy's shell configuration at
~/.config/vopono/omarchy.json.

## Keyboard shortcuts

With the panel open:

* Esc closes it.
* j/k or Up/Down moves through active namespaces and saved routes.
* Enter launches the selected route or the current form.
* r refreshes status.
* s syncs the selected provider.
* l launches the current form.
* e saves the current form as a route.
* a, p, and o open the application, provider, and protocol pickers.
* / focuses the server prefix field.
* Tab/Shift+Tab switches between Omarchy bar panels.

## MVP boundaries

This first version does not implement stop controls because the current vopono
CLI has no frontend-safe stop application or stop namespace command. It also
uses a server-prefix field with optional suggestions rather than trying to
infer country/city metadata that the current CLI does not expose.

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
