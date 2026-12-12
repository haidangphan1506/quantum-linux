import QtQuick
import qs.services

// Icono del Centro de control (Tahoe): dos interruptores, el de arriba con borde y el de abajo relleno.
Canvas {
    id: root
    property color color: Theme.fg
    width: 18; height: 18
    antialiasing: true
    onColorChanged: requestPaint()
    onPaint: {
        var c = getContext("2d");
        c.reset();
        var s = Math.min(width, height) / 18;
        c.scale(s, s);
        c.strokeStyle = color; c.fillStyle = color;
        function rr(x, y, w, h, r) {
            c.beginPath();
            c.moveTo(x + r, y); c.arcTo(x + w, y, x + w, y + h, r); c.arcTo(x + w, y + h, x, y + h, r);
            c.arcTo(x, y + h, x, y, r); c.arcTo(x, y, x + w, y, r); c.closePath();
        }
        c.lineWidth = 1.3;
        rr(1.55, 1.55, 14.9, 5.5, 2.75); c.stroke();
        c.beginPath(); c.arc(4.5, 4.3, 1.95, 0, Math.PI * 2); c.fill();
        rr(0.9, 10.3, 16.2, 6.8, 3.4); c.fill();
        c.globalCompositeOperation = "destination-out";
        c.fillStyle = "rgba(0,0,0,0.78)";
        c.beginPath(); c.arc(13.5, 13.7, 2.3, 0, Math.PI * 2); c.fill();
    }
}
