/* Copyright 2026 The Tarsier Desktop Authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Shown while Tarsier is being installed (Calamares slideshow API 2).
 */
import QtQuick 2.0
import calamares.slideshow 1.0

Presentation {
    id: presentation

    function nextSlide() {
        presentation.goToNextSlide();
    }

    Timer {
        id: advanceTimer
        interval: 12000
        running: presentation.activatedInCalamares
        repeat: true
        onTriggered: nextSlide()
    }

    Rectangle {
        anchors.fill: parent
        color: "#0B2A1C"
        z: -1
    }

    Slide {
        Column {
            anchors.centerIn: parent
            spacing: 16
            width: parent.width * 0.8
            Text {
                width: parent.width
                color: "white"
                font.pixelSize: 28
                horizontalAlignment: Text.AlignHCenter
                text: qsTr("Welcome to Tarsier")
            }
            Text {
                width: parent.width
                color: "#BDEFD0"
                font.pixelSize: 16
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                text: qsTr("A simple desktop on Debian 13. The installation takes a few minutes.")
            }
        }
    }

    Slide {
        Column {
            anchors.centerIn: parent
            spacing: 16
            width: parent.width * 0.8
            Text {
                width: parent.width
                color: "white"
                font.pixelSize: 28
                horizontalAlignment: Text.AlignHCenter
                text: qsTr("Settings in one place")
            }
            Text {
                width: parent.width
                color: "#BDEFD0"
                font.pixelSize: 16
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                text: qsTr("Wi-Fi, Bluetooth, sound, displays, users, updates and the firewall are all in Settings (Super+I).")
            }
        }
    }

    Slide {
        Column {
            anchors.centerIn: parent
            spacing: 16
            width: parent.width * 0.8
            Text {
                width: parent.width
                color: "white"
                font.pixelSize: 28
                horizontalAlignment: Text.AlignHCenter
                text: qsTr("Apps and updates")
            }
            Text {
                width: parent.width
                color: "#BDEFD0"
                font.pixelSize: 16
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                text: qsTr("Software installs Debian packages and Flatpak apps. Tarsier tells you when updates are ready.")
            }
        }
    }

    function onActivate() {
        presentation.currentSlide = 0;
    }

    function onLeave() {
    }
}
