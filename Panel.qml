import QtQuick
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
  // The panel is a popup, so it takes the theme's text color. barForeground is
  // picked to contrast with the wallpaper behind a clear bar instead.
  readonly property color foreground: bar ? bar.foreground : Commons.Color.popups.text
  readonly property string contentFontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property color healthyColor: "#4caf50"
  readonly property color warningColor: Commons.Color.warning
  readonly property color criticalColor: bar ? bar.urgent : Commons.Color.urgent
  readonly property color unavailableColor: Commons.Color.muted

  // The panel's content is built on first open; null until then.
  readonly property var credentialField: panel.loadedContent
    ? panel.loadedContent.credentialField : null

  // Shared by the copies of this widget on every monitor; null while the shell
  // is still loading it.
  readonly property var service: bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor(moduleName) : null
  readonly property var readings: service ? service.readings : null
  readonly property var issue: service ? service.issue : null
  readonly property bool fetching: !!service && service.fetching
  readonly property bool stale: !!service && service.stale
  readonly property real nowMs: service ? service.nowMs : 0
  readonly property bool credentialEntryVisible: !!service && service.credentialEntryVisible
  readonly property bool savingCredential: !!service && service.savingCredential
  readonly property string deviceSerial: service ? service.serial : ""
  readonly property string fetchError: Model.issueText(issue, service ? service.maxRetries : 0, i18n)

  // Calls made through this inside a binding re-render on a language switch.
  readonly property var i18n: ({
    t: strings.t, tn: strings.tn, format: Commons.I18n.formatNumber
  })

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
    return Model.integer(setting(name, fallback), fallback, minimum, maximum)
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
    if (service) service.refresh()
  }

  function openDevicePage() {
    if (service) service.openDevicePage()
  }

  function configureService() {
    if (service) service.configure(settings)
  }

  function storeCredential() {
    if (service && credentialField && service.storeCredential(credentialField.text))
      clearCredentialField()
  }

  function clearCredentialField() {
    if (credentialField) credentialField.text = ""
  }

  function focusCredentialField() {
    Qt.callLater(function() {
      if (root.opened && root.credentialEntryVisible && !root.savingCredential
          && root.credentialField)
        root.credentialField.forceActiveFocus()
    })
  }

  // Later, so the bar has injected everything it is going to by then.
  onServiceChanged: Qt.callLater(configureService)
  onSettingsChanged: Qt.callLater(configureService)
  onDeviceSerialChanged: clearCredentialField()
  onSavingCredentialChanged: if (!root.savingCredential) focusCredentialField()
  onOpenedChanged: if (!root.opened) clearCredentialField()
  onCredentialEntryVisibleChanged: {
    if (root.credentialEntryVisible) focusCredentialField()
    // The hidden field would keep the focus, and with it the panel's keys.
    else if (root.opened && panel.loadedContent) panel.loadedContent.forceActiveFocus()
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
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
                Row {
                  spacing: Style.space(16)

                  Repeater {
                    model: ["health", "performance"]

                    Row {
                      id: indexEntry
                      required property string modelData
                      spacing: Style.space(6)

                      IndexDot {
                        anchors.verticalCenter: parent.verticalCenter
                        color: indexEntry.modelData === "health"
                          ? root.healthColor : root.performanceColor
                        ringColor: root.foreground
                      }
                      Text {
                        text: Model.fill(strings.t("panel.index"),
                          strings.t("index." + indexEntry.modelData),
                          Model.score(root.readings, indexEntry.modelData, root.i18n.format))
                        textFormat: Text.PlainText
                        color: Qt.darker(root.foreground, 1.35)
                        font.family: root.contentFontFamily
                        font.pixelSize: Style.font.body
                      }
                    }
                  }
                }
                Text {
                  text: root.fetching ? strings.t("status.refreshing")
                    : Model.measuredText(root.readings, root.nowMs, root.stale, root.i18n)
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
            visible: root.credentialEntryVisible && root.service.hasDevice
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
                  enabled: !root.savingCredential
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
                  text: strings.t(root.savingCredential ? "credential.saving" : "credential.save")
                  enabled: !root.savingCredential && credentialPasswordField.text.length > 0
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
