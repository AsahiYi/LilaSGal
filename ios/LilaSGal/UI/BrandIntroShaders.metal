#include <metal_stdlib>
using namespace metal;

struct BrandIntroVertexOut {
    float4 position [[position]];
    float2 uv;
};

struct BrandIntroUniforms {
    float lightTheme;
    float textP;
    float bloomP;
    float rippleR;
    float sweepX;
    float sweepAlpha;
    float calibrate;
    float hideFirstPetal;
};

vertex BrandIntroVertexOut lilas_intro_vertex(uint vertexID [[vertex_id]]) {
    constexpr float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0),
    };
    constexpr float2 uvs[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0),
    };
    BrandIntroVertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.uv = uvs[vertexID];
    return out;
}

static inline float4 unpremul(float4 c) {
    if (c.a <= 0.0001) {
        return float4(0.0);
    }
    return float4(clamp(c.rgb / c.a, 0.0, 1.0), c.a);
}

static inline float4 overBlend(float4 src, float4 dst) {
    float outA = src.a + dst.a * (1.0 - src.a);
    if (outA < 0.0001) {
        return float4(0.0);
    }
    float3 outC = (src.rgb * src.a + dst.rgb * dst.a * (1.0 - src.a)) / outA;
    return float4(outC, outA);
}

fragment float4 lilas_intro_fragment(
    BrandIntroVertexOut in [[stage_in]],
    texture2d<float> uStrokes [[texture(0)]],
    texture2d<float> uPetals [[texture(1)]],
    texture2d<float> uFull [[texture(2)]],
    texture2d<float> uStrokeMap [[texture(3)]],
    texture2d<float> uBloomMap [[texture(4)]],
    constant BrandIntroUniforms &u [[buffer(0)]]
) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 vUv = in.uv;

    float4 stCol = unpremul(uStrokes.sample(s, vUv));
    float4 ptCol = unpremul(uPetals.sample(s, vUv));
    float4 flCol = unpremul(uFull.sample(s, vUv));
    float3 sMap  = uStrokeMap.sample(s, vUv).rgb;
    float  bVal  = uBloomMap.sample(s, vUv).r;

    float2 heart = float2(308.0 / 1024.0, 434.0 / 1024.0);
    float dist = distance(vUv, heart);
    float wave = 1.0 - smoothstep(u.rippleR - 0.14, u.rippleR + 0.02, dist);

    float isBranch = sMap.b;
    float textFlow = 1.0 - smoothstep(u.textP - 0.06, u.textP + 0.015, sMap.r);
    float stReveal = mix(min(textFlow, wave + 0.28), wave, isBranch);
    if (u.textP <= 0.001 && isBranch < 0.5) {
        stReveal = 0.0;
    }
    if (u.rippleR <= 0.001) {
        stReveal = 0.0;
    }

    float ptReveal = (1.0 - smoothstep(u.bloomP - 0.19, u.bloomP + 0.04, bVal)) * wave;
    if (u.bloomP <= 0.001) {
        ptReveal = 0.0;
    }

    if (u.hideFirstPetal > 0.5) {
        if (vUv.x > 304.0 / 1024.0 && vUv.x < 382.0 / 1024.0 &&
            vUv.y > 354.0 / 1024.0 && vUv.y < 436.0 / 1024.0) {
            ptReveal = 0.0;
        }
    }

    float wakeGlow = exp(-pow((dist - u.rippleR) / 0.036, 2.0))
        * stCol.a * 0.65 * step(0.02, u.rippleR) * step(u.rippleR, 1.15);

    float4 pOut = float4(ptCol.rgb, ptCol.a * clamp(ptReveal, 0.0, 1.0));
    float4 sOut = float4(stCol.rgb, stCol.a * clamp(stReveal, 0.0, 1.0));

    float3 glowTint = mix(float3(0.86, 0.77, 1.0), float3(0.55, 0.41, 0.85), u.lightTheme);
    sOut.rgb = mix(sOut.rgb, glowTint, clamp(wakeGlow * 0.68, 0.0, 0.72));

    float4 comp = overBlend(sOut, pOut);

    // [Neon 20261216] Wide, soft breathing sheen (0.22 band & gentle lift) so OLED dark petals
    // never blow out to white in 2-3 frames during t ≈ 1.56-1.74s.
    float sweepAxis = vUv.x * 0.78 - vUv.y * 0.42;
    float sheen = exp(-pow((sweepAxis - u.sweepX) / 0.22, 2.0)) * u.sweepAlpha * comp.a;
    float3 sheenCol = mix(float3(0.94, 0.88, 1.0), float3(0.72, 0.56, 0.96), u.lightTheme);

    float4 finalOut = mix(comp, flCol, clamp(u.calibrate, 0.0, 1.0));
    finalOut.rgb = clamp(finalOut.rgb + sheenCol * sheen * mix(0.14, 0.08, u.lightTheme), 0.0, 1.0);

    // [小染 20261216] The stage is now faded out as a single UIKit container (CoreAnimation),
    // so the shader always outputs premultiplied full-alpha colour for the final logo frame.
    return float4(finalOut.rgb * finalOut.a, finalOut.a);
}
