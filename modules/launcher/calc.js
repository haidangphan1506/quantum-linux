.pragma library
// Calculadora y conversor de unidades de Spotlight. Analizador propio (sin eval).

function evaluate(src) {
    var s = src.replace(/\s+/g, "").replace(/×/g, "*").replace(/÷/g, "/").replace(/,/g, ".");
    if (!/[0-9]/.test(s) || !/[-+*\/^%(]/.test(s.replace(/^-/, "")) || !/^[0-9+\-*\/^%().a-z]+$/i.test(s))
        return null;
    var i = 0;
    var funcs = { sqrt: Math.sqrt, abs: Math.abs, sin: Math.sin, cos: Math.cos, tan: Math.tan,
                  ln: Math.log, log: function (x) { return Math.log(x) / Math.LN10; }, round: Math.round };
    function peek() { return s.charAt(i); }
    function expr() {
        var v = term();
        while (peek() === "+" || peek() === "-") { var op = s.charAt(i++), r = term(); v = op === "+" ? v + r : v - r; }
        return v;
    }
    function term() {
        var v = unary();
        while (peek() === "*" || peek() === "/" || (peek() === "%" && /[0-9(]/.test(s.charAt(i + 1)))) {
            var op = s.charAt(i++), r = unary();
            v = op === "*" ? v * r : op === "/" ? v / r : v % r;
        }
        return v;
    }
    function unary() {
        if (peek() === "-") { i++; return -unary(); }
        if (peek() === "+") { i++; return unary(); }
        var v = postfix();
        if (peek() === "^") { i++; v = Math.pow(v, unary()); }
        return v;
    }
    function postfix() {
        var v = atom();
        // «50%» = 0.5 (si detrás no viene un número, que sería el resto)
        while (peek() === "%" && !/[0-9(]/.test(s.charAt(i + 1))) { i++; v /= 100; }
        return v;
    }
    function atom() {
        var m = /^[0-9]*\.?[0-9]+(e[-+]?[0-9]+)?/i.exec(s.slice(i));
        if (m) { i += m[0].length; return parseFloat(m[0]); }
        if (peek() === "(") {
            i++;
            var v = expr();
            if (peek() !== ")") throw "paren";
            i++;
            return v;
        }
        var id = /^[a-z]+/i.exec(s.slice(i));
        if (id) {
            var n = id[0].toLowerCase();
            i += n.length;
            if (n === "pi") return Math.PI;
            if (n === "e") return Math.E;
            if (funcs.hasOwnProperty(n) && peek() === "(") return funcs[n](atom());
        }
        throw "syntax";
    }
    try {
        var out = expr();
        if (i !== s.length || !isFinite(out)) return null;
        return format(out);
    } catch (e) {
        return null;
    }
}

function format(n) {
    return String(parseFloat(n.toPrecision(12)));
}

// Factores respecto a la unidad base de cada magnitud
var UNITS = {
    length: { mm: 0.001, cm: 0.01, m: 1, km: 1000, "in": 0.0254, ft: 0.3048, yd: 0.9144, mi: 1609.344 },
    mass: { mg: 1e-6, g: 0.001, kg: 1, t: 1000, oz: 0.028349523125, lb: 0.45359237 },
    data: { b: 1, kb: 1e3, mb: 1e6, gb: 1e9, tb: 1e12, kib: 1024, mib: 1048576, gib: 1073741824, tib: 1099511627776 },
    time: { ms: 0.001, s: 1, min: 60, h: 3600, day: 86400, week: 604800 },
    speed: { "m/s": 1, "km/h": 1 / 3.6, mph: 0.44704, kn: 0.514444 },
    volume: { ml: 0.001, l: 1, gal: 3.785411784, cup: 0.2365882365 }
};

// «10 km to mi», «72 f in c», «5 kg sang lb»
function convert(src) {
    var m = /^\s*(-?[0-9]+(?:[.,][0-9]+)?)\s*°?([a-z\/]+)\s+(?:to|in|sang|a|en)\s+°?([a-z\/]+)\s*$/i.exec(src);
    if (!m) return null;
    var v = parseFloat(m[1].replace(",", ".")), from = m[2].toLowerCase(), to = m[3].toLowerCase();
    var temp = ["c", "f", "k"];
    if (temp.indexOf(from) >= 0 && temp.indexOf(to) >= 0) {
        var c = from === "c" ? v : from === "f" ? (v - 32) * 5 / 9 : v - 273.15;
        var r = to === "c" ? c : to === "f" ? c * 9 / 5 + 32 : c + 273.15;
        return format(Math.round(r * 100) / 100) + (to === "k" ? " K" : " °" + to.toUpperCase());
    }
    for (var g in UNITS) {
        var u = UNITS[g];
        if (u.hasOwnProperty(from) && u.hasOwnProperty(to))
            return format(parseFloat((v * u[from] / u[to]).toPrecision(8))) + " " + to;
    }
    return null;
}
