import QtQuick
import qs.Commons

// The colored dot for the health or performance index, in the bar and the panel.
Rectangle {
  id: root

  property color ringColor

  implicitWidth: Style.space(10)
  implicitHeight: implicitWidth
  radius: width / 2
  border.width: 1
  border.color: Qt.rgba(root.ringColor.r, root.ringColor.g, root.ringColor.b, 0.24)

  Behavior on color { ColorAnimation { duration: Style.duration(180) } }
}
