import QtQuick
import Quickshell.Io
import "Model.js" as Model

// Talks to the device and the keyring once for every monitor. The bar builds a
// copy of the widget per screen; each hands its settings to configure() and
// shows this state.
Item {
  id: root

  property string host: ""
  property string serial: ""
  property int refreshSeconds: 30
  // False until a widget has passed its settings on.
  property bool configured: false
  readonly property bool hasDevice: host !== "" && serial !== ""

  property var readings: null
  // What went wrong, as { key, detail, retry } for Model.issueText, or null.
  property var issue: null
  readonly property int maxRetries: 3
  property bool fetching: false
  property bool stale: false
  property real nowMs: Date.now()
  property bool credentialEntryVisible: false
  readonly property bool savingCredential: credentialStoreProc.running

  readonly property string credentialStoreScript:
    localFilePath(Qt.resolvedUrl("scripts/keyring-store.sh"))
  readonly property int maxResponseBytes: 64 * 1024
  property string devicePassword: ""
  property int retries: 0
  property bool credentialTimedOut: false
  property bool credentialStoreTimedOut: false
  property bool fetchTimedOut: false
  // The host or serial changed while a request was running, so its answer
  // belongs to the old settings.
  property bool fetchObsolete: false
  property string pendingCredential: ""
  property string credentialLookupSerial: ""
  property string credentialStoreSerial: ""

  function configure(settings) {
    var values = settings || ({})
    host = Model.deviceHost(values.host)
    serial = String(values.serial === undefined || values.serial === null ? "" : values.serial)
    refreshSeconds = Model.integer(values.refreshSeconds, 30, 10, 3600)
    configured = true
  }

  function localFilePath(uri) {
    var value = String(uri || "")
    if (value.indexOf("file://") !== 0) return ""
    var path = value.substring(7)
    if (path.indexOf("localhost/") === 0) path = path.substring(9)
    if (path.charAt(0) !== "/") return ""
    try { return decodeURIComponent(path) } catch (e) { return path }
  }

  function refresh() {
    retries = 0
    fetch()
  }

  // Takes the password over; false leaves it with the caller.
  function storeCredential(password) {
    if (credentialStoreProc.running || !serial || !password) return false
    if (!credentialStoreScript) {
      failNow("pluginFiles")
      return false
    }
    credentialStoreSerial = serial
    pendingCredential = password
    credentialStoreTimedOut = false
    credentialStoreProc.command = [credentialStoreScript, credentialStoreSerial]
    credentialStoreTimeout.restart()
    credentialStoreProc.running = true
    return true
  }

  function failNow(key, detail) {
    fetching = false
    stale = readings !== null
    issue = { key: key, detail: detail || "", retry: 0 }
  }

  function processError(raw) {
    return Model.displayLine(String(raw || "").trim().split(/\r?\n/)[0])
  }

  function fetch() {
    if (!hasDevice) {
      fetching = false
      issue = { key: "notConfigured", detail: "", retry: 0 }
      return
    }
    if (fetchProc.running || credentialProc.running || credentialStoreProc.running) return
    if (!devicePassword) {
      if (credentialEntryVisible) {
        fetching = false
        return
      }
      fetching = true
      credentialLookupSerial = serial
      credentialProc.command = [
        "secret-tool", "lookup",
        "application", "omarchy-airq",
        "serial", credentialLookupSerial
      ]
      credentialTimedOut = false
      credentialTimeout.restart()
      credentialProc.running = true
      return
    }
    fetching = true
    fetchProc.command = ["curl", "-fsS", "--connect-timeout", "3", "--max-time", "8",
      "--max-filesize", String(maxResponseBytes),
      "http://" + host + "/data/"]
    fetchTimedOut = false
    fetchObsolete = false
    fetchTimeout.restart()
    fetchProc.running = true
  }

  function applyDeviceResponse(raw) {
    fetching = false
    var parsed = Model.parseDataResponse(raw, devicePassword)
    if (!parsed) {
      if (retries >= maxRetries) {
        devicePassword = ""
        credentialEntryVisible = true
        failNow("wrongPassword")
        return
      }
      scheduleRetry("unreadable")
      return
    }
    credentialEntryVisible = false
    readings = parsed
    stale = false
    retries = 0
    issue = null
    nowMs = Date.now()
  }

  function scheduleRetry(key, detail) {
    if (retries >= maxRetries) {
      failNow(key, detail)
      return
    }
    retries++
    fetching = false
    stale = readings !== null
    issue = { key: key, detail: detail || "", retry: retries }
    retryTimer.restart()
  }

  // Drops what the previous device left behind and asks the new one. A request
  // still running is stopped, and its exit starts the new one.
  function deviceChanged() {
    retryTimer.stop()
    readings = null
    issue = null
    stale = false
    // An open password prompt would hold back the next request.
    credentialEntryVisible = false
    if (fetchProc.running) {
      fetchObsolete = true
      fetchTimeout.stop()
      fetchProc.running = false
    }
    if (configured) Qt.callLater(refresh)
  }

  onHostChanged: deviceChanged()
  onSerialChanged: {
    devicePassword = ""
    deviceChanged()
  }

  Process {
    id: credentialProc
    stdout: StdioCollector { id: credentialStdout; waitForEnd: true }
    stderr: StdioCollector { id: credentialStderr; waitForEnd: true }
    onExited: function(exitCode) {
      credentialTimeout.stop()
      if (root.credentialTimedOut) {
        root.credentialTimedOut = false
        if (root.credentialLookupSerial !== root.serial)
          Qt.callLater(root.fetch)
        return
      }
      if (root.credentialLookupSerial !== root.serial) {
        Qt.callLater(root.fetch)
        return
      }
      var secret = String(credentialStdout.text || "").replace(/\r?\n$/, "")
      if (exitCode !== 0 || !secret) {
        root.credentialEntryVisible = true
        var key = exitCode === 1 || (exitCode === 0 && !secret)
          ? "passwordNeeded" : "keyring"
        root.failNow(key, root.processError(credentialStderr.text))
        return
      }
      root.devicePassword = secret
      root.credentialEntryVisible = false
      root.issue = null
      Qt.callLater(root.fetch)
    }
  }

  Process {
    id: credentialStoreProc
    stdinEnabled: true
    stderr: StdioCollector { id: credentialStoreStderr; waitForEnd: true }
    onStarted: {
      if (root.credentialStoreSerial === root.serial)
        root.devicePassword = root.pendingCredential
      write(root.pendingCredential + "\n")
      root.pendingCredential = ""
    }
    onExited: function(exitCode) {
      credentialStoreTimeout.stop()
      root.pendingCredential = ""
      if (root.credentialStoreTimedOut) {
        root.credentialStoreTimedOut = false
        if (root.credentialStoreSerial !== root.serial)
          Qt.callLater(root.fetch)
        return
      }
      if (root.credentialStoreSerial !== root.serial) {
        root.devicePassword = ""
        root.credentialEntryVisible = false
        Qt.callLater(root.fetch)
        return
      }
      if (exitCode !== 0) {
        root.devicePassword = ""
        root.credentialEntryVisible = true
        root.failNow("keyringSave", root.processError(credentialStoreStderr.text))
        return
      }
      root.credentialEntryVisible = false
      root.issue = null
      root.retries = 0
      Qt.callLater(root.fetch)
    }
  }

  function openDevicePage() {
    openPageProc.command = ["xdg-open", "http://" + host + "/"]
    openPageProc.running = true
  }

  Process {
    id: fetchProc
    stdout: StdioCollector { id: fetchStdout; waitForEnd: true }
    stderr: StdioCollector { id: fetchStderr; waitForEnd: true }
    onExited: function(exitCode) {
      fetchTimeout.stop()
      if (root.fetchObsolete) {
        root.fetchObsolete = false
        Qt.callLater(root.refresh)
        return
      }
      if (root.fetchTimedOut) {
        root.fetchTimedOut = false
        return
      }
      if (exitCode === 63) {
        root.scheduleRetry("tooLarge")
        return
      }
      if (exitCode !== 0) {
        root.scheduleRetry("requestFailed", root.processError(fetchStderr.text))
        return
      }
      root.applyDeviceResponse(fetchStdout.text)
    }
  }

  Process { id: openPageProc }

  Timer {
    id: retryTimer
    interval: 2500
    onTriggered: root.fetch()
  }

  Timer {
    id: credentialTimeout
    interval: 10000
    onTriggered: {
      var stillCurrent = root.credentialLookupSerial === root.serial
      root.credentialTimedOut = true
      credentialProc.running = false
      if (stillCurrent)
        root.failNow("keyringTimeout")
    }
  }

  Timer {
    id: fetchTimeout
    interval: 10000
    onTriggered: {
      root.fetchTimedOut = true
      fetchProc.running = false
      root.scheduleRetry("requestTimeout")
    }
  }

  Timer {
    id: credentialStoreTimeout
    interval: 10000
    onTriggered: {
      var stillCurrent = root.credentialStoreSerial === root.serial
      root.credentialStoreTimedOut = true
      root.pendingCredential = ""
      root.devicePassword = ""
      credentialStoreProc.running = false
      root.credentialEntryVisible = stillCurrent
      if (stillCurrent)
        root.failNow("keyringSaveTimeout")
    }
  }

  Timer {
    interval: root.refreshSeconds * 1000
    running: root.configured
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Timer {
    interval: 10000
    running: true
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }
}
