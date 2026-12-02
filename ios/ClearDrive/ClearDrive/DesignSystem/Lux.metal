//
//  Lux.metal
//  ClearDrive
//
//  The studio's light. The room is a weighted sum of rendered light plates; the car's photo is
//  re-lit; the scale is drawn crisp, at any size, with a little light in it. Nothing here keeps
//  time: every value comes from the view, so nothing is drawn again unless something moved.
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float hash21(float2 p) {
    p = fract(p * float2(443.897, 441.423));
    p += dot(p, p.yx + 19.19);
    return fract((p.x + p.y) * p.x);
}

static float lum(float3 c) { return dot(c, float3(.2126, .7152, .0722)); }
static float3 toLinear(float3 c) { return select(pow((c + .055) / 1.055, 2.4), c / 12.92, c <= .04045); }
static float3 toDisplay(float3 c) { return select(1.055 * pow(max(c, 0.0), 1 / 2.4) - .055, c * 12.92, c <= .0031308); }

/// A film-like shoulder, so a bright wall never burns out (AgX, polynomial fit).
static float3 film(float3 c) {
    const float3x3 M = float3x3(float3(.842479062253094, .0423282422610123, .0423756549057051),
                                float3(.0784335999999992, .878468636469772, .0784336),
                                float3(.0792237451477643, .0791661274605434, .879142973793104));
    const float3x3 I = float3x3(float3(1.19687900512017, -.0528968517574562, -.0529716355144438),
                                float3(-.0980208811401368, 1.15190312990417, -.0980434501171241),
                                float3(-.0990297440797205, -.0989611768448433, 1.15107367264116));
    c = M * max(c, 1e-7);
    c = clamp(log2(c), -12.47393, 4.026069);
    c = (c + 12.47393) / 16.5;
    float3 x2 = c * c, x4 = x2 * x2;
    c = 15.5 * x4 * x2 - 40.14 * x4 * c + 31.96 * x4 - 6.868 * x2 * c + .4298 * x2 + .1191 * c - .00232;
    c = pow(max(c, 0.0), 1.22);
    float l = lum(c);
    return saturate(I * (l + (c - l) * 1.12));
}

// MARK: - The room

/// place: x of the middle, y of the tire line, scale, length of the floor before it is the page.
/// keys: left, middle, right. walls: left, right, ambient. aside: how far the wall's light is.
template <typename Plates>
static float3 roomAt(float2 position, Plates plates, float4 place, float3 keys, float3 walls, float3 scaleA, float3 scaleB, float3 page, float aside) {
    constexpr sampler s(filter::linear, address::clamp_to_edge, coord::normalized);
    const float2 size = float2(640, 874);
    float2 p = (position - float2(place.x, place.y)) / place.z + float2(320, 433);
    // The wall goes with the light, the floor does not.
    p.x -= aside / place.z * (1 - smoothstep(330.0, 400.0, p.y));
    float2 q = clamp(p, float2(1.5), size - 1.5);
    float2 uv = float2(q.x / size.x, q.y / size.y * .5);
    float3 a = float3(plates.sample(s, uv).rgb), b = float3(plates.sample(s, uv + float2(0, .5)).rgb);
    float light = dot(a * a * scaleA, keys) + dot(b * b * scaleB, walls);
    // The room is darker to its edges.
    float2 away = float2((p.x - 320) / 402, (p.y - 367) / 874);
    light *= 1 - .40 * smoothstep(.25, 1.1, length(away * float2(1, 1.15)) * 1.3);
    float floorness = smoothstep(380.0, 420.0, p.y);
    float3 tint = mix(float3(1), float3(.97, 1.0, .99), floorness);
    float3 o = film(light * tint);
    float t = smoothstep(0.0, 1.0, (position.y - place.y) / max(place.w, 1.0));
    o = mix(o, page, t);
    float n = hash21(position * 3) + hash21(position * 3.9 + 31) - 1;
    return saturate(o + n * (1.1 / 255) * (1 - t));
}

[[ stitchable ]] half4 luxRoom(float2 position, half4 color, float4 bounds, texture2d<half> plates,
                               float4 place, float3 keys, float3 walls, float3 scaleA, float3 scaleB, half4 page, float aside) {
    return half4(half3(roomAt(position, plates, place, keys, walls, scaleA, scaleB, float3(page.rgb), aside)), 1) * color.a;
}

struct LuxRoomValues { float4 place; float4 keys; float4 walls; float4 scaleA; float4 scaleB; float4 page; float aside; float texel; float2 pad; };

/// The same room as a picture.
kernel void luxRoomPicture(texture2d<float> plates [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                           constant LuxRoomValues &U [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    float3 c = roomAt((float2(g) + .5) * U.texel, plates, U.place, U.keys.xyz, U.walls.xyz, U.scaleA.xyz, U.scaleB.xyz, U.page.xyz, U.aside);
    out.write(float4(c, 1), g);
}

// MARK: - The car

struct LuxLean {
    float4 box;      // where the car is, in pixels: left, right, top, bottom
    float4 keys;     // left, middle, right, as shares of their rest; band: how much of the source itself is on it
};

/// The photo, already as it is at rest, under another light. Made once; moving the light is fading between these.
kernel void luxLean(texture2d<float> src [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                    constant LuxLean &U [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    float4 p = src.read(g);
    if (p.a < .004) { out.write(p, g); return; }
    float u = (float(g.x) - U.box.x) / (U.box.y - U.box.x), v = (float(g.y) - U.box.z) / (U.box.w - U.box.z);
    float3 c = toLinear(saturate(p.rgb / p.a));
    float3 at = float3(exp(-pow((u - .05) / .42, 2)), exp(-pow((u - .5) / .45, 2)), exp(-pow((u - .95) / .42, 2)));
    const float3 rest = float3(.8, 1, .8);
    float gain = (.16 + .95 * dot(at, rest * U.keys.xyz)) / (.16 + .95 * dot(at, rest));
    float up = exp(-max(v, 0.0) * 2.6);
    float3 o = c * gain + (c * 2.0 + .003) * U.keys.w * (.30 + up);
    out.write(float4(saturate(toDisplay(saturate(o))) * p.a, p.a), g);
}

// MARK: - The scale

/// How far inside a..b an angle is, as 0 to 1, soft at its ends by `soft` degrees.
static float within(float angle, float a, float b, float soft) {
    return smoothstep(a - soft, a + soft, angle) * (1 - smoothstep(b - soft, b + soft, angle));
}

/// hub: x, y, outer radius of the ticks, points per unit.
/// look: drawn, joined, size of a pixel in units, needle angle. shown: needle, ok, caution, stop.
/// fill: from angle, to angle, strength, ink. band: angle, half width, strength, light.
[[ stitchable ]] half4 luxArc(float2 position, half4 color, float4 hub, float4 look, float4 shown, float4 fill, float4 band,
                              half4 okc, half4 cautionc, half4 stopc, half4 inkc) {
    float unit = hub.w;
    float2 d = (position - hub.xy) / unit;
    float px = look.z * .75;
    float r = length(d), R = hub.z;
    float angle = fmod(atan2(d.y, d.x) * 180 / M_PI_F + 360, 360);
    float perDegree = R * M_PI_F / 180;
    // A solid, quiet track, its ends round.
    const float a0 = 211, a1 = 329, outer = R + 1, inner = R - 9;
    float mid = (outer + inner) * .5, half_ = (outer - inner) * .5;
    float drawnTo = mix(a0, a1, saturate(look.x));
    float clampedA = clamp(angle < 90 ? angle + 360 : angle, a0 + half_ / perDegree, max(a0 + half_ / perDegree, drawnTo - half_ / perDegree)) * M_PI_F / 180;
    float2 onMid = float2(cos(clampedA), sin(clampedA)) * mid;
    float e = length(d - onMid) - half_;
    float ang = angle < 90 ? angle + 360 : angle;
    float radial = clamp(abs(r - mid) - half_, -half_, 100.0);
    float inSweep = step(a0 + half_ / perDegree, ang) * step(ang, drawnTo - half_ / perDegree);
    float sd = mix(e, radial, inSweep);
    float body = (1 - smoothstep(-px, px, sd)) * smoothstep(0.0, .06, look.x);
    float4 out = float4(0);                    // premultiplied

    // Where it is lit: the zone's own color, solid, its edges crisp.
    float lit[3] = { shown.y, shown.z, shown.w };
    const float lo[3] = { 212, 252, 291 }, hi[3] = { 249, 288, 328 };
    float3 cols[3] = { float3(okc.rgb), float3(cautionc.rgb), float3(stopc.rgb) };
    const float3 track = float3(.098, .106, .106);
    float3 strip = track;
    float isLit = 0, crisp = px / perDegree;
    for (int i = 0; i < 3; i++) {
        float w = lit[i] * within(ang, i == 0 ? 205.0 : lo[i] - .7, i == 2 ? 335.0 : hi[i] + .7, crisp);
        strip = mix(strip, cols[i], w);
        isLit = max(isLit, w);
    }
    if (band.z > .002) strip = mix(strip, float3(okc.rgb), band.z * within(ang, band.x - band.y, band.x + band.y, crisp));
    if (fill.z > .002) {
        float w = fill.z * within(ang, fill.x - 2, fill.y, crisp);
        strip = mix(strip, mix(float3(okc.rgb), float3(inkc.rgb), fill.w), w);
        isLit = max(isLit, w);
    }

    // Fine ticks, every 1.5 degrees, long ones every fifth. The two between zones only when joined.
    float tick = 0, major = 0;
    float first = 1e3;
    for (int i = 0; i < 3; i++) {
        if (ang > lo[i] - 1 && ang < hi[i] + 1) {
            float len = hi[i] - lo[i];
            float n = floor(len / 1.5), step_ = len / n;
            float k = clamp(round((ang - lo[i]) / step_), 0.0, n);
            first = abs(ang - (lo[i] + k * step_)) * perDegree * (r / R);
            major = fmod(k, 5.0) < .5 ? 1 : 0;
        }
    }
    for (int i = 0; i < 2; i++) {
        float g = i == 0 ? 250.5 : 289.5;
        float o = abs(ang - g) * perDegree * (r / R);
        if (o < 1.5 && look.y > .01) { first = min(first, o + (1 - look.y) * 2); major = 0; }
    }
    float grown = saturate((look.x * 1.2 - (ang - 212) / 116) / .2);
    float len = (major > .5 ? 8.0 : 4.6) * grown;
    float w = max(mix(.45, .5, isLit), px * .55);
    tick = (1 - smoothstep(w - px, w + px, first)) * (1 - smoothstep(R - 1 - px, R - 1 + px, r)) * smoothstep(R - len - px, R - len + px, r);
    tick *= mix(major > .5 ? .80 : .55, major > .5 ? .95 : .6, isLit);
    float3 mark = mix(float3(.46, .48, .485) * (major > .5 ? 1.12 : .86), strip * .46, isLit);
    out = float4(mix(strip, mark, tick) * body, body);

    // The needle: a tapered blade, its left face in the light, with a soft shadow under it.
    if (shown.x > .004) {
        float na = look.w * M_PI_F / 180;
        float2 dir = float2(cos(na), sin(na)), side = float2(-dir.y, dir.x);
        float tip = R + 3.5, tail = R - 34;
        float2 sh = d - float2(1.0, 2.2);
        float along = dot(sh, dir), cross_ = abs(dot(sh, side));
        float t = saturate((along - tail) / (tip - tail));
        float wide = mix(2.3, .85, t);
        float sdn = max(cross_ - wide, max(tail - along, along - tip));
        float shadow = (1 - smoothstep(-1.2, 2.4, sdn)) * .30 * shown.x;
        out.rgb *= 1 - shadow;
        out.a = out.a + shadow * (1 - out.a);
        along = dot(d, dir); float c = dot(d, side);
        t = saturate((along - tail) / (tip - tail));
        wide = mix(2.1, .75, t);
        float ends = length(max(float2(abs(c) - wide + .7, max(tail - along, along - tip) + .7), 0.0)) - .7;
        float cover = (1 - smoothstep(-px, px, ends)) * shown.x;
            float lean = dot(side, normalize(float2(-.55, -.83)));   // which face the light is on
        float m = smoothstep(-px * 1.2, px * 1.2, c * (lean >= 0 ? 1.0 : -1.0));
        float3 blade = float3(inkc.rgb) * mix(1 - .12 * abs(lean), 1.0, m);
        out.rgb = mix(out.rgb, blade, cover);
        out.a = mix(out.a, 1.0, cover);
    }
    return half4(half3(out.rgb), half(out.a)) * color.a;
}

// MARK: - Made once for each photo

struct LuxGrade {
    float4 box;      // where the car is, in pixels: left, right, top, bottom
    float strength;
    float own;       // the photo has its own shadow: pixels that are not solid stay as they are
};

static float coverAt(texture2d<float> src, float2 uv) {
    constexpr sampler s(filter::linear, address::clamp_to_zero, coord::normalized);
    return src.sample(s, uv).a;
}

/// The photo as it is in this room at rest: more contrast, its upper surfaces lifted, its lower ones
/// falling away, glass darker, a thin light along the edge that faces the ceiling.
kernel void luxGrade(texture2d<float> src [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                     constant LuxGrade &U [[buffer(0)]], device const float *top [[buffer(1)]], uint2 g [[thread_position_in_grid]]) {
    float2 size = float2(src.get_width(), src.get_height());
    float4 p = src.read(g);
    if (p.a < .004 || (U.own > .5 && p.a < .86)) { out.write(p, g); return; }
    float2 uv = (float2(g) + .5) / size;
    float width = U.box.y - U.box.x, height = U.box.w - U.box.z;
    float u = (float(g.x) - U.box.x) / width, v = (float(g.y) - U.box.z) / height;
    float3 shown = saturate(p.rgb / p.a);
    // The rim of a cut-out carries what was behind it: it takes the color just inside it.
    if (p.a < .995) {
        float3 k = 0; float w = 0;
        for (int y = -4; y <= 4; y++) for (int x = -4; x <= 4; x++) {
            int2 at = clamp(int2(g) + int2(x, y), int2(0), int2(size) - 1);
            float4 t = src.read(uint2(at));
            float ww = t.a > .985 ? exp(-.5 * float(x * x + y * y) / 5) : 0;
            k += t.rgb / max(t.a, .01) * ww; w += ww;
        }
        if (w > .001) shown = mix(shown, k / w, .85);
    }
    float3 c = toLinear(shown);
    float l = lum(c);
    float most = max(c.r, max(c.g, c.b)), least = min(c.r, min(c.g, c.b));
    float sat = (most - least) / max(most, .01);
    float3 q = mix(float3(l), c, .92);
    float glass = (1 - smoothstep(.12, .35, sat)) * (1 - smoothstep(.10, .24, l)) * (1 - smoothstep(.42, .52, v));
    q *= 1 - .45 * glass;
    q = pow(max(q, 1e-5), 1.22) * pow(.12, -.22);
    float3 at = float3(exp(-pow((u - .05) / .42, 2)), exp(-pow((u - .5) / .45, 2)), exp(-pow((u - .95) / .42, 2)));
    float k = dot(at, float3(.8, 1, .8));
    float d = (float(g.y) - top[g.x]) / height;
    float up = exp(-max(d, 0.0) * 5.5);
    float shade = mix(1.10, .46, smoothstep(.25, 1.02, v));
    float3 o = q * 1.02 * (.16 + .82 * k) * shade * (.88 + .30 * up);
    float hi = smoothstep(.10, .55, l) * (1 - smoothstep(.55, .95, l) * .7);
    o += q * hi * k * .30 * (1 - .6 * v);
    // The edge that faces the light.
    float2 e = float2(0, width * .004 / size.y);
    float ny = coverAt(src, uv + e) - coverAt(src, uv - e);
    float rim = saturate(ny) * exp(-max(d, 0.0) * 34.0) * step(v, .8);
    o += float3(.95, 1.0, .98) * rim * .16 * (.25 + .75 * k) * (.2 + .8 * smoothstep(.02, .25, l + .08));
    float3 graded = saturate(toDisplay(saturate(o)));
    // White paint stands in the same dim room: what is brighter than the knee rolls off to a
    // ceiling under white, so it keeps its shading instead of burning out. Darker paint is as it was.
    float3 lit = toLinear(mix(shown, graded, U.strength));
    const float knee = .55, ceiling = .82;
    float peak = max(lit.r, max(lit.g, lit.b));
    if (peak > knee) lit *= (knee + (ceiling - knee) * tanh((peak - knee) / (ceiling - knee))) / peak;
    float3 result = saturate(toDisplay(lit));
    out.write(float4(result * p.a, p.a), g);
}
