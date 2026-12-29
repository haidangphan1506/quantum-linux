#version 440
// Líquido de StatsCard: un cuadrado redondeado gigante que gira, recortado a la forma de la gota.
// Compilar: /usr/lib/qt6/bin/qsb --qt6 -o liquid.frag.qsb liquid.frag
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float side;     // lado de la gota en píxeles
    float level;    // 0..1
    float angle;    // radianes
    vec4 tint;      // Qt lo pasa ya multiplicado por su alfa
};

float box(vec2 p, float halfSide, float r) {
    vec2 q = abs(p) - halfSide + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
    vec2 p = qt_TexCoord0 * side;
    float w = side * 2.4;
    vec2 c = p - vec2(side * 0.5, side * (1.0 - level) - 6.0 + w * 0.5);
    float s = sin(angle), k = cos(angle);
    c = vec2(k * c.x + s * c.y, k * c.y - s * c.x);
    float a = clamp(0.5 - box(c, w * 0.5, w * 0.42), 0.0, 1.0)
            * clamp(0.5 - box(p - side * 0.5, side * 0.5, side * 0.34), 0.0, 1.0);
    fragColor = tint * a * qt_Opacity;
}
