import QtQuick
import qs.services

// Texto plano por defecto: aquí llegan títulos de ventanas, redes Wi-Fi, canciones o avisos, que
// controla otro. Con AutoText, un «<img src=http…>» en un título haría que el shell lo descargara.
Text {
    textFormat: Text.PlainText
    font.family: Theme.font
    font.pixelSize: Theme.textNormal
    color: Theme.fg
    elide: Text.ElideRight
    verticalAlignment: Text.AlignVCenter
}
