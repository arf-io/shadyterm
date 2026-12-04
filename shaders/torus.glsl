// A raymarched torus over a checkered floor. Drag the mouse to orbit.
mat2 rot(float a) { float c = cos(a), s = sin(a); return mat2(c, -s, s, c); }

float torus(vec3 p) {
    p.y -= 0.3;
    p.yz *= rot(iTime * 0.9);
    p.xy *= rot(iTime * 0.6);
    return length(vec2(length(p.xz) - 1.0, p.y)) - 0.4;
}

float map(vec3 p) { return min(torus(p), p.y + 1.3); }

vec3 normal(vec3 p) {
    vec2 e = vec2(0.002, 0.0);
    return normalize(vec3(map(p + e.xyy) - map(p - e.xyy),
                          map(p + e.yxy) - map(p - e.yxy),
                          map(p + e.yyx) - map(p - e.yyx)));
}

float march(vec3 ro, vec3 rd, float far) {
    float t = 0.02;
    for (int i = 0; i < 100 && t < far; i++) {
        float d = map(ro + rd * t);
        if (d < 0.001) return t;
        t += d;
    }
    return far;
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = (2.0 * fragCoord - iResolution.xy) / iResolution.y;
    vec3 ro = vec3(0.0, 0.9, -4.0);
    vec3 rd = normalize(vec3(uv, 2.0));
    rd.yz *= rot(0.2);
    float yaw = iMouse.x / iResolution.x * 6.2831;
    ro.xz *= rot(yaw);
    rd.xz *= rot(yaw);

    vec3 color = mix(vec3(0.02, 0.03, 0.08), vec3(0.10, 0.04, 0.15), uv.y * 0.5 + 0.5);
    float t = march(ro, rd, 20.0);
    if (t < 20.0) {
        vec3 p = ro + rd * t;
        vec3 n = normal(p);
        vec3 light = normalize(vec3(0.6, 1.0, -0.7));
        vec3 albedo = torus(p) < 0.01
            ? 0.55 + 0.45 * cos(n * 2.0 + iTime + vec3(0.0, 2.0, 4.0))
            : vec3(mix(0.15, 0.5, mod(floor(p.x) + floor(p.z), 2.0)));
        float shadow = march(p + n * 0.01, light, 8.0) < 8.0 ? 0.15 : 1.0;
        float spec = pow(max(dot(reflect(rd, n), light), 0.0), 32.0);
        vec3 lit = albedo * (0.12 + max(dot(n, light), 0.0) * shadow) + 0.5 * spec * shadow;
        color = mix(color, lit, exp(-0.015 * t * t));
    }
    fragColor = vec4(sqrt(color), 1.0);
}
