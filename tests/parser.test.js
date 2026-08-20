const assert = require("node:assert/strict")
const parser = require("../VoponoParser.js")
const desktop = require("../DesktopEntries.js")

const namespaces = [
  "namespace\tprovider\tprotocol\tnum_applications\tuptime",
  "vo_mu_se\tMullvad\tWireguard\t2\t12m",
].join("\n")
const applications = [
  "namespace\tprovider\tprotocol\tapplication\tuptime",
  "vo_mu_se\tMullvad\tWireguard\tfirefox --private-window\t12m",
  "vo_mu_se\tMullvad\tWireguard\tsteam\t4m",
].join("\n")

assert.deepEqual(parser.mergeStatus(namespaces, applications), [{
  name: "vo_mu_se",
  provider: "Mullvad",
  protocol: "Wireguard",
  uptime: "12m",
  applications: [
    { command: "firefox --private-window", uptime: "12m" },
    { command: "steam", uptime: "4m" },
  ],
}])

assert.deepEqual(parser.parseStatusJson(JSON.stringify([
  {
    namespace: "vo_mu_se",
    provider: "Mullvad",
    protocol: "Wireguard",
    applications: [{ command: "firefox", uptime: "2m" }],
  },
])), [{
  name: "vo_mu_se",
  provider: "Mullvad",
  protocol: "Wireguard",
  server: "",
  uptime: "",
  applications: [{ command: "firefox", uptime: "2m" }],
}])

assert.deepEqual(parser.parseServers([
  "provider\tprotocol\tconfig_file",
  "Mullvad\twireguard\tse-sto-wg-001.conf",
  "Mullvad\twireguard\tse-got-wg-002.conf",
].join("\n")), [
  { value: "se-got-wg-002", label: "se-got-wg-002", description: "wireguard" },
  { value: "se-sto-wg-001", label: "se-sto-wg-001", description: "wireguard" },
])

assert.equal(parser.commandLabel("/usr/bin/firefox --private-window"), "firefox")
assert.equal(parser.booleanValue("yes", false), true)
assert.equal(parser.booleanValue("off", true), false)

const desktopEntry = desktop.parseDesktopEntry(
  "[Desktop Entry]\n"
  + "Type=Application\n"
  + "Name=Firefox\n"
  + "Exec=/usr/lib/firefox/firefox --new-window %u\n"
  + "Icon=firefox\n"
)
assert.equal(desktopEntry.name, "Firefox")
assert.equal(desktopEntry.command, "'/usr/lib/firefox/firefox' '--new-window'")
assert.equal(desktop.parseDesktopEntry(
  "[Desktop Entry]\n"
  + "Name=Hidden\n"
  + "Exec=hidden\n"
  + "NoDisplay=true\n"
), null)

console.log("parser and desktop-entry tests passed")
