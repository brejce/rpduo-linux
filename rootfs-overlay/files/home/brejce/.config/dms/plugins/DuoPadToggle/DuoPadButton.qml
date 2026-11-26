import QtQuick
import Quickshell
import qs.Common
import qs.Modules.Plugins
import qs.DCommon.Widgets

// 状态栏上的键盘开关：点一下拉起/收起 duopad。
PluginComponent {
    id: root

    layerNamespacePlugin: "duopad-toggle"

    // 仅用于图标配色：正在跑时高亮
    property bool running: true

    function toggle() {
        // 一条 shell 判断到位，避免"先查再改"的竞态：
        // 在跑 -> stop；没跑/已停 -> start
        Quickshell.execDetached(["sh", "-c",
            "systemctl --user is-active -q duopad && systemctl --user stop duopad || systemctl --user start duopad"]);
        root.running = !root.running;
    }

    horizontalBarPill: Component {
        Item {
            id: h
            implicitWidth: hIcon.width + 6
            implicitHeight: root.iconSize

            DIcon {
                id: hIcon
                anchors.centerIn: parent
                name: "keyboard"
                size: root.iconSize
                color: root.running ? Theme.primary : Theme.widgetIconColor
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggle()
            }
        }
    }

    verticalBarPill: Component {
        Item {
            id: v
            implicitWidth: root.iconSize
            implicitHeight: vIcon.height + 6

            DIcon {
                id: vIcon
                anchors.centerIn: parent
                name: "keyboard"
                size: root.iconSize
                color: root.running ? Theme.primary : Theme.widgetIconColor
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggle()
            }
        }
    }
}
