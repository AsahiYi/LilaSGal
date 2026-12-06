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

fragment float4 lilas_quad_fragment(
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
