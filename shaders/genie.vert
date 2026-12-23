#version 440
// macOS "genie" effect (modules/effects/GenieFx.qml), on a mesh (GridMesh).
// The window deforms into a funnel toward the dock icon:
//   curve: the sides bend in an S (window width at top, icon width at the dock)
//   slide: content slides down the funnel; what is closest to the dock enters first and gets squashed there
// Everything in screen coordinates (the ShaderEffect covers the whole screen).
// Compilar: /usr/lib/qt6/bin/qsb --qt6 -o genie.vert.qsb genie.vert
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec2 qt_TexCoord0;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float axis;    // 0: dock bottom/top (y axis) | 1: dock left/right (x axis)
    float a0;      // window edge at texture coordinate 0, along the axis
    float a1;      // edge at coordinate 1
    float farA;    // edge farthest from the dock (a0 or a1)
    float dockA;   // the dock along the axis
    float l0;      // transverse edges of the window
    float r0;
    float ld;      // transverse edges at the dock (icon width)
    float rd;
    float curve;   // 0..1
    float slide;   // 0..1
};

out gl_PerVertex { vec4 gl_Position; };

void main() {
    vec2 tc = qt_MultiTexCoord0;
    qt_TexCoord0 = tc;
    float along = axis < 0.5 ? tc.y : tc.x;
    float across = axis < 0.5 ? tc.x : tc.y;

    float span = dockA - farA;
    float dir = span >= 0.0 ? 1.0 : -1.0;
    // position along the axis: the window slides toward the dock and gets "stuck" in it
    float a = mix(a0, a1, along) + slide * span;
    a = dir > 0.0 ? min(a, dockA) : max(a, dockA);

    // funnel: how much it narrows depending on proximity to the dock (S curve, like macOS)
    float u = clamp((a - farA) / (abs(span) < 1.0 ? dir : span), 0.0, 1.0);
    float s = curve * smoothstep(0.0, 1.0, u);
    float l = mix(l0, ld, s);
    float r = mix(r0, rd, s);
    float c = mix(l, r, across);

    vec2 pos = axis < 0.5 ? vec2(c, a) : vec2(a, c);
    gl_Position = qt_Matrix * vec4(pos, 0.0, 1.0);
}
