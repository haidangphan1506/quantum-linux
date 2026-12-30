.pragma library
// Calendario lunar vietnamita (algoritmo de Hồ Ngọc Đức, huso horario UTC+7).
var TZ = 7;

function jdn(d, m, y) {
    var a = Math.floor((14 - m) / 12), yy = y + 4800 - a, mm = m + 12 * a - 3;
    return d + Math.floor((153 * mm + 2) / 5) + 365 * yy + Math.floor(yy / 4)
        - Math.floor(yy / 100) + Math.floor(yy / 400) - 32045;
}
// día juliano (local) de la k-ésima luna nueva desde 1900
function newMoon(k) {
    var T = k / 1236.85, T2 = T * T, T3 = T2 * T, dr = Math.PI / 180;
    var jd = 2415020.75933 + 29.53058868 * k + 0.0001178 * T2 - 0.000000155 * T3
        + 0.00033 * Math.sin((166.56 + 132.87 * T - 0.009173 * T2) * dr);
    var M = 359.2242 + 29.10535608 * k - 0.0000333 * T2 - 0.00000347 * T3;
    var Mp = 306.0253 + 385.81691806 * k + 0.0107306 * T2 + 0.00001236 * T3;
    var F = 21.2964 + 390.67050646 * k - 0.0016528 * T2 - 0.00000239 * T3;
    var c = (0.1734 - 0.000393 * T) * Math.sin(M * dr) + 0.0021 * Math.sin(2 * dr * M)
        - 0.4068 * Math.sin(Mp * dr) + 0.0161 * Math.sin(2 * dr * Mp) - 0.0004 * Math.sin(3 * dr * Mp)
        + 0.0104 * Math.sin(2 * dr * F) - 0.0051 * Math.sin((M + Mp) * dr) - 0.0074 * Math.sin((M - Mp) * dr)
        + 0.0004 * Math.sin((2 * F + M) * dr) - 0.0004 * Math.sin((2 * F - M) * dr)
        - 0.0006 * Math.sin((2 * F + Mp) * dr) + 0.001 * Math.sin((2 * F - Mp) * dr)
        + 0.0005 * Math.sin((2 * Mp + M) * dr);
    var dt = T < -11 ? 0.001 + 0.000839 * T + 0.0002261 * T2 - 0.00000845 * T3 - 0.000000081 * T * T3
                     : -0.000278 + 0.000265 * T + 0.000262 * T2;
    return Math.floor(jd + c - dt + 0.5 + TZ / 24);
}
// sector (0..11) de la longitud del sol al empezar ese día
function sunSector(day) {
    var T = (day - 0.5 - TZ / 24 - 2451545) / 36525, T2 = T * T, dr = Math.PI / 180;
    var M = 357.5291 + 35999.0503 * T - 0.0001559 * T2 - 0.00000048 * T * T2;
    var L = 280.46645 + 36000.76983 * T + 0.0003032 * T2
        + (1.9146 - 0.004817 * T - 0.000014 * T2) * Math.sin(dr * M)
        + (0.019993 - 0.000101 * T) * Math.sin(2 * dr * M) + 0.00029 * Math.sin(3 * dr * M);
    L = (L % 360 + 360) % 360;
    return Math.floor(L / 30);
}
// inicio del mes 11 lunar (el del solsticio de invierno)
function month11(y) {
    var k = Math.floor((jdn(31, 12, y) - 2415021) / 29.530588853);
    var nm = newMoon(k);
    return sunSector(nm) >= 9 ? newMoon(k - 1) : nm;
}
function leapOffset(a11) {
    var k = Math.floor((a11 - 2415021.076998695) / 29.530588853 + 0.5);
    var i = 1, arc = sunSector(newMoon(k + i)), last;
    do {
        last = arc;
        i++;
        arc = sunSector(newMoon(k + i));
    } while (arc !== last && i < 14);
    return i - 1;
}
// { day, month, leap }
function fromSolar(d, m, y) {
    var day = jdn(d, m, y);
    var k = Math.floor((day - 2415021.076998695) / 29.530588853);
    var start = newMoon(k + 1);
    if (start > day) start = newMoon(k);
    var a11 = month11(y), b11 = a11;
    if (a11 >= start) a11 = month11(y - 1);
    else b11 = month11(y + 1);
    var diff = Math.floor((start - a11) / 29);
    var month = diff + 11, leap = false;
    if (b11 - a11 > 365) {
        var off = leapOffset(a11);
        if (diff >= off) {
            month = diff + 10;
            leap = diff === off;
        }
    }
    if (month > 12) month -= 12;
    return { day: day - start + 1, month: month, leap: leap };
}
