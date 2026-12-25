// Fragment shader: rounded-box SDF, reflection thread fade, particle radial mask.
// All anti-aliasing is analytic in pixel space via derivatives, so it stays
// sharp at any resolution or display scale.
#extension GL_OES_standard_derivatives : enable
precision highp float;

varying vec2 vLocal;
varying vec2 vHalf;
varying float vRad;
varying vec3 vColor;
varying float vShade;
varying float vMode;

float sdRoundBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + r;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
    vec3 rgb = vColor * vShade;
    float alpha;
    int mode = int(vMode + 0.5);

    if (mode == 0) {
        float r = min(vRad, min(vHalf.x, vHalf.y));
        vec2 p = vLocal * vHalf;
        float d = sdRoundBox(p, vHalf, r);
        float w = max(fwidth(d), 0.0001);
        alpha = clamp(0.5 - d / w, 0.0, 1.0);
        if (alpha <= 0.0) discard;
        float topLight = clamp((-vLocal.y) * 0.5 + 0.5, 0.0, 1.0);
        rgb *= 0.88 + 0.24 * topLight;
    } else if (mode == 1) {
        float t = clamp(vLocal.y * 0.5 + 0.5, 0.0, 1.0);
        float fade = pow(1.0 - t, 1.6);
        float edge = 1.0 - clamp(abs(vLocal.x), 0.0, 1.0);
        edge = smoothstep(0.0, 1.0, edge);
        alpha = vShade * fade * edge;
        if (alpha <= 0.002) discard;
    } else {
        float d = length(vLocal);
        if (d >= 1.0) discard;
        float core = 1.0 - d;
        alpha = vShade * core * core;
        if (alpha <= 0.002) discard;
    }

    gl_FragColor = vec4(rgb, alpha);
}