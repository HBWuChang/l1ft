#version 460 core
precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec4 uTrack;
uniform vec4 uComplete;
uniform float uPixel;
uniform float uCount;
uniform vec2 uRanges[16];

out vec4 fragColor;

void main() {
    float x = FlutterFragCoord().x;
    float left = x - 0.5 * uPixel;
    float right = x + 0.5 * uPixel;
    // A block can be smaller than a physical pixel on large transfers.
    float coverage = 0.0;
    for (int i = 0; i < 16; ++i) {
        if (float(i) < uCount) {
            vec2 r = uRanges[i];
            coverage += max(0.0, min(right, r.y) - max(left, r.x));
        }
    }
    fragColor = mix(uTrack, uComplete, clamp(coverage / uPixel, 0.0, 1.0));
}
