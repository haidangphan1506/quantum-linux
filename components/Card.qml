import QtQuick
import qs.services

// Fondo translúcido de los paneles del shell (con vidrio líquido: borde de luz y brillo).
Rectangle {
    id: card
    // false: sin el vidrio líquido (p. ej. la barra pegada al borde, que es transparente)
    property bool glass: true
    radius: Theme.radiusLarge
    color: Theme.glassPanel
    border.width: 1
    border.color: Theme.glassBorder
    Glass { active: card.glass }
}
