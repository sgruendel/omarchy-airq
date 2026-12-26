import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "sgruendel.airq"

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root
  readonly property string credentialStoreScript:
    localFilePath(Qt.resolvedUrl("scripts/keyring-store.sh"))
  // The panel is a popup, so it takes the theme's text color. barForeground is
  // picked to contrast with the wallpaper behind a clear bar instead.
  readonly property color foreground: bar ? bar.foreground : Commons.Color.popups.text
  readonly property string contentFontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property color healthyColor: "#4caf50"
  readonly property color warningColor: Commons.Color.warning
  readonly property color criticalColor: bar ? bar.urgent : Commons.Color.urgent
  readonly property color unavailableColor: Commons.Color.muted
  readonly property int maxResponseBytes: 64 * 1024

  // The panel's content is built on first open; null until then.
  readonly property var credentialField: panel.loadedContent
    ? panel.loadedContent.credentialField : null

  property var readings: null
  property string devicePassword: ""
  // What went wrong, as { key, detail, retry } for Model.issueText, or null.
  property var issue: null
  readonly property int maxRetries: 3
  readonly property string fetchError: Model.issueText(issue, maxRetries, i18n)
  property bool fetching: false
  property bool stale: false
  property int retries: 0
  property real nowMs: Date.now()
  property bool credentialTimedOut: false
  property bool credentialStoreTimedOut: false
  property bool fetchTimedOut: false
  property bool credentialEntryVisible: false
  property string pendingCredential: ""
  property string credentialLookupSerial: ""
  property string credentialStoreSerial: ""

  // Calls made through this inside a binding re-render on a language switch.
  readonly property var i18n: ({
    t: strings.t, tn: strings.tn, format: Commons.I18n.formatNumber
  })

  readonly property string configuredHost: String(setting("host", ""))
    .replace(/^https?:\/\//, "").replace(/\/+$/, "")
  readonly property string configuredSerial: String(setting("serial", ""))
  readonly property int refreshSeconds: integerSetting("refreshSeconds", 30, 10, 3600)
  readonly property int warningThreshold: integerSetting("radonWarning", 100, 10, 10000)
  readonly property int indexGreenThreshold: integerSetting("indexGreenThreshold", 80, 0, 100)
  readonly property int indexYellowThreshold: Math.min(indexGreenThreshold,
    integerSetting("indexYellowThreshold", 60, 0, 100))
  readonly property real radonValue: Model.number(readings, "radon")
  readonly property real healthIndex: Model.indexPercent(readings, "health")
  readonly property real performanceIndex: Model.indexPercent(readings, "performance")
  readonly property bool indexDataCurrent: readings !== null && !stale && issue === null
  readonly property string healthState: indexDataCurrent
    ? Model.indexState(healthIndex, indexGreenThreshold, indexYellowThreshold) : "unavailable"
  readonly property string performanceState: indexDataCurrent
    ? Model.indexState(performanceIndex, indexGreenThreshold, indexYellowThreshold) : "unavailable"
  readonly property color healthColor: indexColor(healthState)
  readonly property color performanceColor: indexColor(performanceState)
  readonly property string radonState: Model.radonState(radonValue, warningThreshold)
  readonly property bool needsAttention: stale || issue !== null
    || (isFinite(radonValue) && radonValue >= warningThreshold)
  // The bar renders tooltips as plain text (Text.PlainText), so pass real
  // newlines. Any markup like <br> would be displayed literally.
  readonly property string tooltipText: readings
    ? indexLine("health", healthState) + "\n" + indexLine("performance", performanceState)
      + "\n" + Model.tooltipText(readings, nowMs, stale, i18n)
      + (issue ? "\n" + fetchError : "")
    : Model.labelled("air-Q", issue ? fetchError : strings.t("status.fetching"), i18n)
  readonly property var sensorCards: Model.metricRows(readings, i18n)
  readonly property var sensorStatus: Model.statusLines(readings)

  function indexLine(key, state) {
    return Model.labelled(strings.t("index." + key),
      Model.score(readings, key, i18n.format) + " " + Model.indexMarker(state), i18n)
  }

  function integerSetting(name, fallback, minimum, maximum) {
    var value = parseInt(String(setting(name, fallback)), 10)
    if (!isFinite(value)) value = fallback
    return Math.max(minimum, Math.min(maximum, value))
  }

  function localFilePath(uri) {
    var value = String(uri || "")
    if (value.indexOf("file://") !== 0) return ""
    var path = value.substring(7)
    if (path.indexOf("localhost/") === 0) path = path.substring(9)
    if (path.charAt(0) !== "/") return ""
    try { return decodeURIComponent(path) } catch (e) { return path }
  }

  function indexColor(state) {
    if (state === "green") return healthyColor
    if (state === "yellow") return warningColor
    if (state === "red") return criticalColor
    return unavailableColor
  }

  function open() {
    controller.show()
    refresh()
    focusCredentialField()
  }

  function toggle() {
    if (opened) close()
    else open()
  }

  function switchPanel(direction) {
    if (bar && typeof bar.switchPanelFrom === "function")
      return bar.switchPanelFrom(barIdentity, direction)
    return false
  }

  function refresh() {
    retries = 0
    fetch()
  }

  function credentialStored() {
    devicePassword = ""
    credentialEntryVisible = false
    clearCredentialField()
    issue = null
    retries = 0
    fetch()
  }

  function clearCredentialField() {
    if (credentialField) credentialField.text = ""
  }

  function focusCredentialField() {
    Qt.callLater(function() {
      if (root.opened && root.credentialEntryVisible && !credentialStoreProc.running
          && root.credentialField)
        root.credentialField.forceActiveFocus()
    })
  }

  function storeCredential() {
    if (credentialStoreProc.running || !configuredSerial) return
    var password = credentialField ? credentialField.text : ""
    if (!password) return
    if (!credentialStoreScript) {
      failNow("pluginFiles")
      return
    }
    credentialStoreSerial = configuredSerial
    pendingCredential = password
    credentialStoreTimedOut = false
    credentialStoreProc.command = [credentialStoreScript, credentialStoreSerial]
    credentialStoreTimeout.restart()
    credentialStoreProc.running = true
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
    if (!configuredHost || !configuredSerial) {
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
      credentialLookupSerial = configuredSerial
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
      "http://" + configuredHost + "/data/"]
    fetchTimedOut = false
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

  onConfiguredHostChanged: Qt.callLater(refresh)
  onConfiguredSerialChanged: {
    devicePassword = ""
    credentialEntryVisible = false
    Qt.callLater(function() {
      root.clearCredentialField()
      root.refresh()
    })
  }

  onOpenedChanged: if (!root.opened) clearCredentialField()
  onCredentialEntryVisibleChanged: if (root.credentialEntryVisible) focusCredentialField()

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  Process {
    id: credentialProc
    stdout: StdioCollector { id: credentialStdout; waitForEnd: true }
    stderr: StdioCollector { id: credentialStderr; waitForEnd: true }
    onExited: function(exitCode) {
      credentialTimeout.stop()
      if (root.credentialTimedOut) {
        root.credentialTimedOut = false
        if (root.credentialLookupSerial !== root.configuredSerial)
          Qt.callLater(root.fetch)
        return
      }
      if (root.credentialLookupSerial !== root.configuredSerial) {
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
      if (root.credentialStoreSerial === root.configuredSerial)
        root.devicePassword = root.pendingCredential
      write(root.pendingCredential + "\n")
      root.pendingCredential = ""
      root.clearCredentialField()
    }
    onExited: function(exitCode) {
      credentialStoreTimeout.stop()
      root.pendingCredential = ""
      if (root.credentialStoreTimedOut) {
        root.credentialStoreTimedOut = false
        if (root.credentialStoreSerial !== root.configuredSerial)
          Qt.callLater(root.fetch)
        return
      }
      if (root.credentialStoreSerial !== root.configuredSerial) {
        root.devicePassword = ""
        root.credentialEntryVisible = false
        Qt.callLater(root.fetch)
        return
      }
      if (exitCode !== 0) {
        root.devicePassword = ""
        root.credentialEntryVisible = true
        root.failNow("keyringSave", root.processError(credentialStoreStderr.text))
        root.focusCredentialField()
        return
      }
      root.credentialEntryVisible = false
      root.issue = null
      root.retries = 0
      if (root.hostWidget && typeof root.hostWidget.broadcast === "function")
        root.hostWidget.broadcast("credentialStored")
      else
        Qt.callLater(root.credentialStored)
    }
  }

  function openDevicePage() {
    openPageProc.command = ["xdg-open", "http://" + configuredHost + "/"]
    openPageProc.running = true
  }

  Process {
    id: fetchProc
    stdout: StdioCollector { id: fetchStdout; waitForEnd: true }
    stderr: StdioCollector { id: fetchStderr; waitForEnd: true }
    onExited: function(exitCode) {
      fetchTimeout.stop()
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
      var stillCurrent = root.credentialLookupSerial === root.configuredSerial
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
      var stillCurrent = root.credentialStoreSerial === root.configuredSerial
      root.credentialStoreTimedOut = true
      root.pendingCredential = ""
      root.devicePassword = ""
      root.clearCredentialField()
      credentialStoreProc.running = false
      root.credentialEntryVisible = stillCurrent
      if (stillCurrent)
        root.failNow("keyringSaveTimeout")
      root.focusCredentialField()
    }
  }

  Timer {
    interval: root.refreshSeconds * 1000
    running: true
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

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: true
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(500))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      property alias credentialField: credentialPasswordField
      implicitHeight: contentColumn.implicitHeight
      anchors.fill: parent
      blocked: credentialPasswordField.activeFocus
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text) {
        if (text === "r" || text === "R") root.refresh()
        if (text === "o" || text === "O") root.openDevicePage()
      }

      Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: contentColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Column {
          id: contentColumn
          width: parent.width
          spacing: Style.space(14)

          Item {
            width: parent.width
            height: heroRow.implicitHeight

            Row {
              id: heroRow
              anchors.horizontalCenter: parent.horizontalCenter
              spacing: Style.space(28)

              Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                Text {
                  text: strings.t("metric.radon").toUpperCase()
                  textFormat: Text.PlainText
                  color: Qt.darker(root.foreground, 1.4)
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.letterSpacing: 1
                }

                Row {
                  spacing: Style.space(5)
                  Text {
                    text: Model.reading(root.readings, "radon", root.radonValue < 10 ? 1 : 0, "",
                      root.i18n.format)
                    textFormat: Text.PlainText
                    color: root.needsAttention ? root.criticalColor : root.foreground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.space(52)
                    font.bold: true
                  }
                  Text {
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Style.space(9)
                    text: "Bq/m³"
                    textFormat: Text.PlainText
                    color: Qt.darker(root.foreground, 1.35)
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.body
                  }
                }
              }

              Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(8)

                Text {
                  text: strings.t("radon." + root.radonState).toUpperCase()
                  textFormat: Text.PlainText
                  color: root.needsAttention ? root.criticalColor : root.foreground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.title
                  font.bold: true
                }
                Text {
                  text: Model.fill(strings.t("panel.indexes"),
                    Model.score(root.readings, "health", root.i18n.format),
                    Model.score(root.readings, "performance", root.i18n.format))
                  textFormat: Text.PlainText
                  color: Qt.darker(root.foreground, 1.35)
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.body
                }
                Text {
                  text: root.fetching ? strings.t("status.refreshing")
                    : Model.measuredText(root.readings, root.nowMs, false, root.i18n)
                  textFormat: Text.PlainText
                  color: Qt.darker(root.foreground, 1.55)
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.bodySmall
                }
              }
            }
          }

          Column {
            visible: root.sensorStatus.length > 0
            width: parent.width
            spacing: Style.space(5)

            Repeater {
              model: root.sensorStatus

              Text {
                required property string modelData
                width: parent.width
                text: modelData
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                color: Qt.darker(root.foreground, 1.35)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.bodySmall
                font.italic: true
              }
            }
          }

          Rectangle {
            visible: root.issue !== null
            width: parent.width
            height: visible ? errorText.implicitHeight + Style.space(18) : 0
            radius: Style.cornerRadius
            color: Qt.rgba(root.criticalColor.r, root.criticalColor.g,
                           root.criticalColor.b, 0.14)

            Text {
              id: errorText
              anchors.centerIn: parent
              width: parent.width - Style.space(24)
              text: root.fetchError
              textFormat: Text.PlainText
              color: root.criticalColor
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.body
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.Wrap
            }
          }

          Rectangle {
            visible: root.credentialEntryVisible && root.configuredHost !== ""
              && root.configuredSerial !== ""
            width: parent.width
            height: visible ? credentialColumn.implicitHeight + Style.space(28) : 0
            radius: Style.cornerRadius
            color: Qt.rgba(root.foreground.r, root.foreground.g,
                           root.foreground.b, 0.055)

            Column {
              id: credentialColumn
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(14)
              anchors.rightMargin: Style.space(14)
              spacing: Style.space(8)

              Text {
                width: parent.width
                text: strings.t("credential.title")
                color: root.foreground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.body
                font.bold: true
                textFormat: Text.PlainText
              }

              Text {
                width: parent.width
                text: strings.t("credential.note")
                color: Qt.darker(root.foreground, 1.45)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.caption
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
              }

              Row {
                id: credentialRow
                width: parent.width
                spacing: Style.space(8)

                TextField {
                  id: credentialPasswordField
                  width: credentialRow.width - saveCredentialButton.width - credentialRow.spacing
                  password: true
                  maximumLength: 1024
                  enabled: !credentialStoreProc.running
                  placeholderText: strings.t("credential.placeholder")
                  foreground: root.foreground
                  font.family: root.contentFontFamily
                  onAccepted: root.storeCredential()
                  Keys.onEscapePressed: {
                    credentialPasswordField.text = ""
                    credentialPasswordField.focus = false
                  }
                }

                Button {
                  id: saveCredentialButton
                  anchors.verticalCenter: credentialPasswordField.verticalCenter
                  text: strings.t(credentialStoreProc.running ? "credential.saving" : "credential.save")
                  enabled: !credentialStoreProc.running && credentialPasswordField.text.length > 0
                  opacity: saveCredentialButton.enabled ? 1 : 0.45
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.contentFontFamily
                  onClicked: root.storeCredential()
                }
              }
            }
          }

          Rectangle {
            width: parent.width
            height: Style.spacing.hairline
            color: root.foreground
            opacity: 0.12
          }

          Grid {
            anchors.horizontalCenter: parent.horizontalCenter
            columns: 2
            spacing: Style.space(10)

            Repeater {
              model: root.sensorCards

              Rectangle {
                id: sensorCard
                required property var modelData
                width: Style.space(224)
                height: Style.space(68)
                radius: Style.cornerRadius
                color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.055)

                Column {
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(14)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(4)

                  Text {
                    text: sensorCard.modelData.label
                    textFormat: Text.PlainText
                    color: Qt.darker(root.foreground, 1.45)
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.letterSpacing: 1
                  }
                  Text {
                    text: sensorCard.modelData.text
                    textFormat: Text.PlainText
                    color: root.foreground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.title
                  }
                }
              }
            }
          }

          Text {
            visible: root.readings !== null
            width: parent.width
            text: Model.measuredText(root.readings, root.nowMs, root.stale, root.i18n)
            textFormat: Text.PlainText
            color: Qt.darker(root.foreground, 1.55)
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.caption
            horizontalAlignment: Text.AlignHCenter
          }

          Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Style.space(12)

            Repeater {
              model: [
                { keys: "R", action: "action.refresh" },
                { keys: "O", action: "action.openDevice" },
                { keys: "Esc", action: "action.close" }
              ]

              delegate: Row {
                id: shortcut

                required property var modelData

                height: keycap.height
                spacing: Style.space(4)

                Rectangle {
                  id: keycap
                  width: keyText.implicitWidth + Style.space(8)
                  height: Math.max(Style.space(20), Style.font.caption + Style.space(6))
                  radius: Math.min(Style.cornerRadius, height / 2)
                  color: Qt.rgba(root.foreground.r, root.foreground.g,
                                 root.foreground.b, 0.08)

                  Text {
                    id: keyText
                    anchors.centerIn: parent
                    text: shortcut.modelData.keys
                    textFormat: Text.PlainText
                    color: root.foreground
                    opacity: 0.85
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.caption
                  }
                }

                Text {
                  height: keycap.height
                  text: strings.t(shortcut.modelData.action)
                  textFormat: Text.PlainText
                  color: root.foreground
                  opacity: 0.58
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.caption
                  verticalAlignment: Text.AlignVCenter
                }
              }
            }
          }
        }
      }
    }
  }
}
