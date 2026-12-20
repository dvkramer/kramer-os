import QtQuick

Rectangle {
    id: root
    color: "#0b0d16"

    property int stage: 0

    Image {
        anchors.fill: parent
        source: "images/background.png"
        fillMode: Image.PreserveAspectCrop
        smooth: true
    }

    Column {
        anchors.centerIn: parent
        spacing: 28
        opacity: 0

        NumberAnimation on opacity {
            from: 0
            to: 1
            duration: 380
            easing.type: Easing.OutCubic
            running: true
        }

        Image {
            id: logo
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.max(96, Math.min(180, Math.round(root.height * 0.145)))
            height: width
            source: "images/logo.png"
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
        }

        Image {
            id: spinner
            anchors.horizontalCenter: parent.horizontalCenter
            width: 40
            height: 40
            source: "images/spinner.png"
            smooth: true
            mipmap: true

            RotationAnimator on rotation {
                from: 0
                to: 360
                duration: 1050
                loops: Animation.Infinite
                running: true
            }
        }
    }
}
