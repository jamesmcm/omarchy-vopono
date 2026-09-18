const assert = require("node:assert/strict")
const fs = require("node:fs")
const vm = require("node:vm")
const Parser = require("../VoponoParser.js")

// Execute the service's actual JavaScript with fake QML processes. No daemon
// operations are sent, including when testing delayed/queued dispatch.
const source = fs.readFileSync(require.resolve("../VoponoService.qml"), "utf8")
function service() {
  const root = {
    installed: true, installedVersion: "1.0.1", minimumVersion: "1.0.1",
    cliTooOld: false, daemonAvailable: true, daemonVersion: "1.0.1",
    daemonCompatible: true, daemonMismatchProblem: "", stopQueue: [],
    connectivityQueue: ["vo_test"], connectivityChecking: false,
    usesWireguard: () => false, usesOpenVpn: () => false,
    omarchyLaunchFloatingTerminal: () => "terminal",
    refreshStatus: () => {}, launchJobs: [],
  }
  const context = vm.createContext({
    root, Parser, statusOutput: { text: "" }, statusErrorOutput: { text: "" },
    daemonSocketProbe: { running: false }, stopProcess: { running: false },
    connectivityProcess: { running: false },
    daemonRestartProcess: { running: false },
    daemonRestartRecheckTimer: { restart: () => {} },
    launchJobComponent: { createObject: (_, props) => ({ ...props, running: false }) },
    Qt: { callLater: () => {} },
  })
  for (const name of ["daemonOperationGate", "dependencyGate", "startLaunchJob",
    "nextConnectivityCheck", "queueStop", "finishStatus", "applyStatus",
    "restartDaemon", "finishDaemonRestart"]) {
    const start = source.indexOf("  function " + name + "(")
    assert.notEqual(start, -1, name)
    const end = source.indexOf("\n  }", start) + 4
    root[name] = vm.runInContext("(" + source.slice(start, end).trim() + ")", context)
  }
  const stopHandler = source.slice(source.indexOf("      id: stopProcess"))
  const start = stopHandler.indexOf("function(exitCode)")
  const end = stopHandler.indexOf("\n      }", start) + 8
  root.finishStop = vm.runInContext("(" + stopHandler.slice(start, end) + ")", context)
  return { root, context }
}

function assertBlocked(root, context) {
  assert.notEqual(root.daemonOperationGate(), "")
  assert.equal(root.startLaunchJob("true", "test", "Custom", "", "", "/config", false, 0), false)
  assert.equal(root.launchJobs.length, 0)
  assert.equal(root.queueStop(["stop", "namespace", "vo_test"]), false)
  assert.equal(context.stopProcess.running, false)
  root.nextConnectivityCheck()
  assert.equal(context.connectivityProcess.running, false)
  assert.equal(root.connectivityQueue.length, 0)
  assert.equal(root.connectivityChecking, false)
  // An already-running stop finishes after the daemon becomes untrusted.
  root.stopQueue = [["stop", "application", "123"]]
  root.finishStop(0)
  assert.equal(context.stopProcess.running, false)
  assert.equal(root.stopQueue.length, 0)
}

for (const version of ["", "unknown", "2", "1.0.1garbage", "1.0.1-rc.1", "0.10.22", "1.0.0"]) {
  const { root, context } = service()
  // Simulates the version changing during asynchronous browser detection.
  assert.equal(root.dependencyGate("Custom", ""), "")
  root.daemonVersion = version
  assertBlocked(root, context)
}
{
  const { root, context } = service()
  root.daemonCompatible = false
  assertBlocked(root, context)
}
{
  const { root, context } = service()
  // JSON failure following a successful probe must discard stale trust.
  root.finishStatus(1)
  assert.equal(root.legacyStatusFallbackUsed, true)
  assert.equal(root.daemonVersion, "")
  assert.equal(root.daemonCompatible, false)
  root.daemonAvailable = true // legacy socket probe succeeds
  assertBlocked(root, context)
}
for (const text of ["{bad json", '{"daemon":{"available":true}}']) {
  const { root, context } = service()
  context.statusOutput.text = text
  root.finishStatus(0)
  assertBlocked(root, context)
}
{
  const { root, context } = service()
  root.legacyStatusFallbackUsed = true
  assert.equal(root.restartDaemon(), true)
  assertBlocked(root, context)
  root.finishDaemonRestart()
  assert.equal(root.legacyStatusFallbackUsed, false)
  context.statusOutput.text = JSON.stringify({
    daemon: { available: true, version: "1.0.1", compatible: true }, namespaces: [],
  })
  root.finishStatus(0)
  assert.equal(root.daemonOperationGate(), "")
}
for (const version of ["1.0.1", "1.0.2", "2.0.0"]) {
  const { root, context } = service()
  root.daemonVersion = version
  root.installedVersion = version
  assert.equal(root.daemonOperationGate(), "")
  assert.equal(root.startLaunchJob("true", "test", "Custom", "", "", "/config", false, 0), true)
  assert.equal(root.launchJobs[0].running, true)
  assert.equal(root.queueStop(["stop", "namespace", "vo_test"]), true)
  assert.equal(context.stopProcess.running, true)
  root.nextConnectivityCheck()
  assert.equal(context.connectivityProcess.running, true)
}
console.log("Service daemon gate tests passed")
