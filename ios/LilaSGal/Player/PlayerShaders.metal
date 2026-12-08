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
