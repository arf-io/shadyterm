// Drifting color bands. A good test of smooth gradients.
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = (2.0 * fragCoord - iResolution.xy) / iResolution.y;
    float v = sin(uv.x * 3.0 + iTime)
            + sin(uv.y * 4.0 - iTime * 0.7)
            + sin(length(uv) * 6.0 - iTime * 1.5);
    vec3 color = 0.5 + 0.5 * cos(v * 1.5 + vec3(0.0, 2.1, 4.2));
    fragColor = vec4(color * color, 1.0);
}
