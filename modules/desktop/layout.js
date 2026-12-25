.pragma library
// Reparto de los iconos en la rejilla del escritorio. La columna 0 es la de la derecha
// (como macOS), así las posiciones guardadas sirven aunque cambie la resolución.

// names: nombres en orden; saved: { nombre: [col, fila] } → { nombre: [col, fila] }
function arrange(names, saved, cols, rows) {
    var out = {}, used = {}, rest = [];
    names.forEach(function (n) {
        var p = saved[n];
        if (p && p[0] >= 0 && p[1] >= 0 && p[0] < cols && p[1] < rows && !used[p[0] + "," + p[1]]) {
            out[n] = [p[0], p[1]];
            used[p[0] + "," + p[1]] = true;
        } else {
            rest.push(n);
        }
    });
    var i = 0;
    rest.forEach(function (n) {
        while (used[Math.floor(i / rows) + "," + (i % rows)]) i++;
        out[n] = [Math.floor(i / rows), i % rows];
        used[out[n][0] + "," + out[n][1]] = true;
    });
    return out;
}

// Mueve los nombres `moving` (juntos) dcol/drow celdas. Si alguno cae fuera o sobre
// otro que no se mueve, ese va a la celda libre más cercana.
function move(layout, moving, dcol, drow, cols, rows) {
    var used = {}, out = {};
    Object.keys(layout).forEach(function (n) {
        if (moving.indexOf(n) < 0) { out[n] = layout[n]; used[layout[n][0] + "," + layout[n][1]] = true; }
    });
    moving.forEach(function (n) {
        if (!layout[n]) return;
        var wc = Math.max(0, Math.min(cols - 1, layout[n][0] + dcol));
        var wr = Math.max(0, Math.min(rows - 1, layout[n][1] + drow));
        var best = null, dist = Infinity;
        for (var c = 0; c < cols; c++)
            for (var r = 0; r < rows; r++) {
                var d = (c - wc) * (c - wc) + (r - wr) * (r - wr);
                if (d < dist && !used[c + "," + r]) { best = [c, r]; dist = d; }
            }
        out[n] = best || layout[n];
        used[out[n][0] + "," + out[n][1]] = true;
    });
    return out;
}
