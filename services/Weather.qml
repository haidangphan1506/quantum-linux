pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Clima para la pantalla de bloqueo (Open-Meteo: gratis y sin cuenta), vía el tema «weather» de quantumd.
// La ubicación sale de la IP (aproximada) o de la ciudad escrita en Personalizar.
// Solo se consulta cuando se pide (al bloquear); quantumd guarda el dato como mucho 30 minutos.
Singleton {
    id: root

    property bool ready: false
    property real temp: 0
    property real feels: 0
    property real high: 0
    property real low: 0
    property int code: 0
    property bool day: true
    property double updated: 0
    property string place: ""          // ciudad del pronóstico

    readonly property string text: describe(code)
    readonly property string icon: iconFor(code, day)

    // Códigos WMO → texto en español
    function describe(c: int): string {
        if (c === 0) return I18n.t("Despejado");
        if (c <= 2) return I18n.t("Parcialmente nublado");
        if (c === 3) return I18n.t("Nublado");
        if (c <= 48) return I18n.t("Niebla");
        if (c <= 57) return I18n.t("Llovizna");
        if (c <= 67) return I18n.t("Lluvia");
        if (c <= 77) return I18n.t("Nieve");
        if (c <= 82) return I18n.t("Chubascos");
        if (c <= 86) return I18n.t("Nevadas");
        return I18n.t("Tormenta");
    }
    function iconFor(c: int, isDay: bool): string {
        if (c === 0) return isDay ? "clear_day" : "clear_night";
        if (c <= 2) return isDay ? "partly_cloudy_day" : "partly_cloudy_night";
        if (c === 3) return "cloud";
        if (c <= 48) return "foggy";
        if (c <= 67) return "rainy";
        if (c <= 77) return "weather_snowy";
        if (c <= 82) return "rainy";
        if (c <= 86) return "weather_snowy";
        return "thunderstorm";
    }

    // quantumd («weather») busca la ubicación, guarda el dato 30 min y conserva el último bueno
    // si no hay red: aquí solo se pide. Sin daemon no hay datos (se muestra lo que ya había).
    function refresh(): void {
        if (Quickshell.env("QUANTUM_DEMO_WEATHER")) {
            // datos de ejemplo para capturas (sin consultar la ubicación real)
            const d = Quickshell.env("QUANTUM_DEMO_WEATHER").split(",").map(Number);
            temp = d[0]; feels = d[1]; high = d[2]; low = d[3]; code = d[4]; day = true;
            ready = true;
            return;
        }
        Daemon.call("weather", "get", { city: Settings.lock.city ?? "" }, (res, err) => {
            if (err || !res) {
                console.warn("Weather: " + (err?.message ?? "sin respuesta"));
                return;
            }
            place = res.place ?? "";
            temp = res.temp;
            feels = res.feels;
            code = res.code;
            day = res.day === true;
            high = res.high;
            low = res.low;
            updated = res.updated ?? Date.now();
            ready = true;
        });
    }
}
