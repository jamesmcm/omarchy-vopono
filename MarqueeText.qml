import QtQuick
import qs.Commons

// Single-line label that shows an ellipsis when space is tight and, while
// hovered, scrolls its content back and forth so truncated text can be read.
// Behaves like a plain elided Text otherwise.
//
// The text is rendered as StyledText, so it may contain <a href> anchors
// (e.g. click-to-copy segments). Links are drawn in the label colour — pair
// them with <u> for underline; the component forwards link activations.
Item {
  id: root

  property string text: ""
  property bool hovered: false
  property color color: Color.foreground
  property string fontFamily: Style.font.family
  property int pixelSize: Style.font.body
  property bool bold: false

  signal linkActivated(string link)

  // Hover comes from the component itself so callers don't need to thread
  // pointer state through their layouts.
  readonly property bool _hot: root.hovered || internalHover.hovered

  readonly property real _overflow: Math.max(0, label.implicitWidth - width)
  readonly property int _scrollDuration: {
    if (_overflow <= 0) return 0
    return Math.min(9000, Math.max(1600, Math.round(_overflow * 45)))
  }

  implicitWidth: width
  implicitHeight: label.implicitHeight
  clip: true

  HoverHandler {
    id: internalHover
    cursorShape: Qt.PointingHandCursor
  }

  Text {
    id: label
    x: 0
    width: implicitWidth
    textFormat: Text.StyledText
    text: root.text
    color: root.color
    // Links share the label colour; copyable segments underline themselves.
    linkColor: root.color
    font.family: root.fontFamily
    font.pixelSize: root.pixelSize
    font.bold: root.bold
    // Elide while idle; show everything while the marquee owns the line.
    elide: root._hot ? Text.ElideNone : Text.ElideRight
    onLinkActivated: function(link) { root.linkActivated(link) }
  }

  SequentialAnimation {
    id: marquee
    running: root._hot && root._overflow > 0
    loops: Animation.Infinite

    // Reset whenever scrolling stops (pointer left via either hover source,
    // or the text stopped overflowing) so the next pass starts from the top.
    onStopped: label.x = 0

    // Both legs travel the same distance in the same time with linear
    // easing, keeping a constant speed throughout the loop.
    NumberAnimation {
      target: label
      property: "x"
      to: -root._overflow - Style.space(10)
      duration: root._scrollDuration
      easing.type: Easing.Linear
    }
    PauseAnimation { duration: 1300 }
    NumberAnimation {
      target: label
      property: "x"
      to: 0
      duration: root._scrollDuration
      easing.type: Easing.Linear
    }
    PauseAnimation { duration: 500 }
  }
}
