// Vertex shader: view-local points -> clip space, pass attributes to fragment.
// NOTE: GLSL ES 1.00 source must be ASCII-only. Keep comments in English.
attribute vec2 aPos;       // view-local position (points)
attribute vec2 aLocal;     // local normalized coords, -1..1
attribute vec2 aHalf;      // half size in points
attribute float aRad;      // corner radius in points
attribute vec3 aColor;     // linear color
attribute float aShade;    // face shading or alpha
attribute float aMode;     // 0=block face 1=reflection thread 2=particle

uniform vec2 uViewSize;    // view size in points
uniform float uPixelRatio; // contentsScale (pixels per point)

varying vec2 vLocal;
varying vec2 vHalf;
varying float vRad;
varying vec3 vColor;
varying float vShade;
varying float vMode;

void main() {
    vec2 ndc = vec2((aPos.x / uViewSize.x) * 2.0 - 1.0,
                    1.0 - (aPos.y / uViewSize.y) * 2.0);
    gl_Position = vec4(ndc, 0.0, 1.0);

    vLocal = aLocal;
    vHalf  = aHalf * uPixelRatio;
    vRad   = aRad * uPixelRatio;
    vColor = aColor;
    vShade = aShade;
    vMode  = aMode;
}