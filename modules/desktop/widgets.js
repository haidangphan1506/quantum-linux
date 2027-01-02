.pragma library
// Widgets del escritorio: catálogo, lista guardada y colocación (funciones puras).
// Se guarda en Settings.desktop.widgets: [{ uid, type, size, x, y, …opciones }].
// Sin x/y = sin mover: se coloca en el primer hueco. Los textos se traducen al mostrarlos.
var all = [
    { id: "calendar", icon: "calendar_month", t: "Calendario", sizes: ["s", "m", "l"], size: "m", editable: true },
    { id: "weather", icon: "partly_cloudy_day", t: "Clima", sizes: ["s", "m"], size: "s", editable: true },
    { id: "battery", icon: "battery_full", t: "Batería", sizes: ["s", "m"], size: "m" },
    { id: "media", icon: "music_note", t: "Música", sizes: ["m", "l"], size: "m" },
    { id: "stats", icon: "monitoring", t: "Uso del sistema", sizes: ["m"], size: "m" }
];
var sizeNames = { s: "Pequeño", m: "Mediano", l: "Grande" };

// Rejilla de macOS: dos pequeñas + su separación = una mediana
var MARGIN = 16, GAP = 12, STEP_X = 91, STEP_Y = 89;

function info(type) { return all.filter(function (w) { return w.id === type; })[0] || null; }
function width(size) { return size === "s" ? 170 : 352; }
function height(size) { return size === "l" ? 344 : 166; }

// Lista guardada → lista normalizada. Admite el formato antiguo (["calendar", …] + widgetPos).
function load(list, oldPos) {
    var out = [];
    Array.from(list || []).forEach(function (entry) {
        var old = typeof entry === "string";
        var item = old ? { uid: entry, type: entry } : Object.assign({}, entry);
        var w = info(item.type);
        if (!w || !item.uid || out.some(function (o) { return o.uid === item.uid; })) return;
        if (w.sizes.indexOf(item.size) < 0) item.size = w.size;
        if (old && oldPos && oldPos[entry]) { item.x = oldPos[entry][0]; item.y = oldPos[entry][1]; }
        out.push(item);
    });
    return out;
}

// Añade un widget (se puede repetir el tipo, como en macOS)
function add(items, type, size, x, y) {
    var w = info(type);
    if (!w) return items;
    var n = 1, uid = type;
    while (items.some(function (o) { return o.uid === uid; })) uid = type + "-" + (++n);
    var item = { uid: uid, type: type, size: w.sizes.indexOf(size) >= 0 ? size : w.size };
    if (x !== undefined) { item.x = Math.round(x); item.y = Math.round(y); }
    return items.concat([item]);
}

function remove(items, uid) { return items.filter(function (o) { return o.uid !== uid; }); }

// Cambia claves de un widget; un valor undefined borra la clave
function update(items, uid, patch) {
    return items.map(function (o) {
        if (o.uid !== uid) return o;
        var next = Object.assign({}, o, patch);
        Object.keys(patch).forEach(function (k) { if (patch[k] === undefined) delete next[k]; });
        return next;
    });
}

function clamp(v, max) { return Math.max(0, Math.min(v, Math.max(0, max))); }

function free(taken, x, y, w, h) {
    return !taken.some(function (r) {
        return x < r.x + r.w + GAP && r.x < x + w + GAP && y < r.y + r.h + GAP && r.y < y + h + GAP;
    });
}

// Hueco de la rejilla sin solaparse con `taken`. Con `want` (punto), el más cercano; sin él,
// el primero por filas desde arriba a la izquierda (tres columnas pequeñas y luego todo el ancho).
function spot(taken, w, h, bw, bh, want) {
    var wanted = want ? { x: clamp(want.x, bw - w), y: clamp(want.y, bh - h) } : null;
    var passes = want ? [bw] : [Math.min(bw, MARGIN + 534), bw];
    var best = null, dist = Infinity;
    for (var p = 0; p < passes.length; p++)
        for (var y = MARGIN; y + h <= bh; y += STEP_Y)
            for (var x = MARGIN; x + w <= passes[p]; x += STEP_X) {
                if (!free(taken, x, y, w, h)) continue;
                if (!wanted) return { x: x, y: y };
                var d = (x - wanted.x) * (x - wanted.x) + (y - wanted.y) * (y - wanted.y);
                if (d < dist) { best = { x: x, y: y }; dist = d; }
            }
    return best || wanted || { x: MARGIN, y: MARGIN };
}

// { uid: { x, y, w, h } } para una pantalla de bw × bh
function layout(items, bw, bh) {
    var out = {}, taken = [];
    function put(o, p) {
        var r = { x: p.x, y: p.y, w: width(o.size), h: height(o.size) };
        out[o.uid] = r;
        taken.push(r);
    }
    items.forEach(function (o) {
        if (o.x !== undefined) put(o, { x: clamp(o.x, bw - width(o.size)), y: clamp(o.y, bh - height(o.size)) });
    });
    items.forEach(function (o) {
        if (o.x === undefined) put(o, spot(taken, width(o.size), height(o.size), bw, bh, null));
    });
    return out;
}

// Coloca `uid` en el hueco libre más cercano a `want` y fija el sitio de todos (para que no salten)
function moveTo(items, uid, want, bw, bh) {
    var at = layout(items, bw, bh);
    var item = items.filter(function (o) { return o.uid === uid; })[0];
    if (!item) return items;
    var taken = items.filter(function (o) { return o.uid !== uid; }).map(function (o) { return at[o.uid]; });
    at[uid] = spot(taken, width(item.size), height(item.size), bw, bh, want);
    return items.map(function (o) {
        return Object.assign({}, o, { x: Math.round(at[o.uid].x), y: Math.round(at[o.uid].y) });
    });
}
