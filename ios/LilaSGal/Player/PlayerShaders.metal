#include <metal_stdlib>
using namespace metal;

struct QuadVertexOut {
    float4 position [[position]];
    float2 uv;
};

struct ViewportUniforms {
    float2 scale;
    uint alphaMode; // 0 = preserve alpha, 1 = force opaque (ALPHA_IGNORED / ALPHA_OPAQUE)
    uint flipY;     // 0 = top-down, 1 = bottom-up
};

vertex QuadVertexOut lilas_quad_vertex(
    uint vertexID [[vertex_id]],
    constant ViewportUniforms &uniforms [[buffer(0)]]
) {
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

    float2 uv = uvs[vertexID];
    if (uniforms.flipY != 0) {
        uv.y = 1.0 - uv.y;
    }

    QuadVertexOut out;
    out.position = float4(positions[vertexID] * uniforms.scale, 0.0, 1.0);
    out.uv = uv;
    return out;
}

// Fast 9-tap hardware-bilinear Catmull-Rom bicubic sampling for crisp CJK text and
// anime lineart when scaling 720p/1080p visual novel frames onto high-DPI Retina displays.
static inline float4 sampleCatmullRom(texture2d<float> tex, sampler s, float2 uv) {
    float2 texSize = float2(tex.get_width(), tex.get_height());
    float2 invTexSize = 1.0 / max(texSize, float2(1.0));
    float2 samplePos = uv * texSize;
    float2 texPos1 = floor(samplePos - 0.5) + 0.5;
    float2 f = samplePos - texPos1;

    float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
    float2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
    float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
    float2 w3 = f * f * (-0.5 + 0.5 * f);

    float2 w12 = w1 + w2;
    float2 offset12 = w2 / max(w12, float2(1e-5));

    float2 texPos0 = (texPos1 - 1.0) * invTexSize;
    float2 texPos3 = (texPos1 + 2.0) * invTexSize;
    float2 texPos12 = (texPos1 + offset12) * invTexSize;

    float4 result = float4(0.0);
    result += tex.sample(s, float2(texPos0.x,  texPos0.y))  * (w0.x  * w0.y);
    result += tex.sample(s, float2(texPos12.x, texPos0.y))  * (w12.x * w0.y);
    result += tex.sample(s, float2(texPos3.x,  texPos0.y))  * (w3.x  * w0.y);

    result += tex.sample(s, float2(texPos0.x,  texPos12.y)) * (w0.x  * w12.y);
    result += tex.sample(s, float2(texPos12.x, texPos12.y)) * (w12.x * w12.y);
    result += tex.sample(s, float2(texPos3.x,  texPos12.y)) * (w3.x  * w12.y);

    result += tex.sample(s, float2(texPos0.x,  texPos3.y))  * (w0.x  * w3.y);
    result += tex.sample(s, float2(texPos12.x, texPos3.y))  * (w12.x * w3.y);
    result += tex.sample(s, float2(texPos3.x,  texPos3.y))  * (w3.x  * w3.y);
    return clamp(result, 0.0, 1.0);
}

fragment float4 lilas_quad_fragment(
    QuadVertexOut in [[stage_in]],
    texture2d<float> frameTexture [[texture(0)]],
    constant ViewportUniforms &uniforms [[buffer(0)]]
) {
    constexpr sampler linearSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float4 color = sampleCatmullRom(frameTexture, linearSampler, in.uv);
    if (uniforms.alphaMode != 0) {
        color.a = 1.0;
    }
    return color;
}

// Fast linear presentation pass used after Apple MetalFX Spatial upscaling has already
// produced a display-resolution texture, avoiding redundant double bicubic filtering.
fragment float4 lilas_quad_fragment_linear(
    QuadVertexOut in [[stage_in]],
    texture2d<float> frameTexture [[texture(0)]],
    constant ViewportUniforms &uniforms [[buffer(0)]]
) {
    constexpr sampler linearSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float4 color = frameTexture.sample(linearSampler, in.uv);
    if (uniforms.alphaMode != 0) {
        color.a = 1.0;
    }
    return color;
}

// Single-pass AMD FidelityFX Contrast Adaptive Sharpening (CAS, MIT) over Catmull-Rom base.
// Enhances soft anime artwork and low-res sprites while suppressing ringing on high-contrast CJK text.
fragment float4 lilas_quad_fragment_cas(
    QuadVertexOut in [[stage_in]],
    texture2d<float> frameTexture [[texture(0)]],
    constant ViewportUniforms &uniforms [[buffer(0)]]
) {
    constexpr sampler linearSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 texSize = float2(frameTexture.get_width(), frameTexture.get_height());
    float2 invTexSize = 1.0 / max(texSize, float2(1.0));

    float4 center = sampleCatmullRom(frameTexture, linearSampler, in.uv);
    float3 e = center.rgb;
    float3 b = frameTexture.sample(linearSampler, in.uv + float2(0.0, -invTexSize.y)).rgb;
    float3 d = frameTexture.sample(linearSampler, in.uv + float2(-invTexSize.x, 0.0)).rgb;
    float3 f = frameTexture.sample(linearSampler, in.uv + float2(invTexSize.x, 0.0)).rgb;
    float3 h = frameTexture.sample(linearSampler, in.uv + float2(0.0, invTexSize.y)).rgb;

    float3 mnRGB = min(min(min(d, e), min(f, b)), h);
    float3 mxRGB = max(max(max(d, e), max(f, b)), h);

    float3 rcpMxRGB = 1.0 / max(mxRGB, float3(1e-4));
    float3 ampRGB = sqrt(clamp(min(mnRGB, 1.0 - mxRGB) * rcpMxRGB, 0.0, 1.0));

    // Tuned sharpness (0.62) keeps CJK glyphs clean while restoring crispness on 600p/720p CG.
    constexpr float kPeak = -1.0 / (8.0 + (5.0 - 8.0) * 0.62);
    float3 wRGB = ampRGB * kPeak;
    float3 sharpened = clamp((e + (b + d + f + h) * wRGB) / (1.0 + 4.0 * wRGB), 0.0, 1.0);

    float alpha = (uniforms.alphaMode != 0) ? 1.0 : center.a;
    return float4(sharpened, alpha);
}
