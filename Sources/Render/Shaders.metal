#include <metal_stdlib>
using namespace metal;

// ---------- Fundo (quadro do vídeo) ----------

struct BGUniforms {
    int rotation;      // 0, 90, 180, 270 (preferredTransform do vídeo)
    float opacity;
    float2 pad;
};

struct BGOut {
    float4 position [[position]];
    float2 uv;
};

// Converte UV do quadro "como aparece" para UV do quadro gravado (natural).
static float2 orientUV(float2 uv, int rotation) {
    if (rotation == 90)  return float2(uv.y, 1.0 - uv.x);
    if (rotation == 180) return float2(1.0 - uv.x, 1.0 - uv.y);
    if (rotation == 270) return float2(1.0 - uv.y, uv.x);
    return uv;
}

vertex BGOut bg_vertex(uint vid [[vertex_id]], constant BGUniforms &u [[buffer(0)]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));   // triângulo que cobre a tela
    BGOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = orientUV(float2(p.x, 1.0 - p.y), u.rotation);
    return o;
}

fragment float4 bg_fragment(BGOut in [[stage_in]],
                            texture2d<float> tex [[texture(0)]],
                            constant BGUniforms &u [[buffer(0)]]) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float4 c = tex.sample(s, in.uv);
    return float4(c.rgb, 1.0);
}

// ---------- Malhas 3D ----------

struct MeshVertex {
    packed_float3 position;
    packed_float3 normal;
};

struct MeshUniforms {
    float4x4 mvp;
    float4x4 model;
    float4x4 normalMatrix;
    float4 color;       // sRGB + alfa
    float4 params;      // x metálico, y rugosidade, z emissivo, w opacidade
    float4 lightDir;
    float4 cameraPos;
    float4 maskParams;  // x = usa máscara de pessoas, y/z = tamanho do alvo em pixels
};

struct MeshOut {
    float4 position [[position]];
    float3 worldPos;
    float3 normal;
};

vertex MeshOut mesh_vertex(uint vid [[vertex_id]],
                           const device MeshVertex *verts [[buffer(0)]],
                           constant MeshUniforms &u [[buffer(1)]]) {
    MeshVertex v = verts[vid];
    float3 p = float3(v.position);
    float3 n = float3(v.normal);
    MeshOut o;
    o.position = u.mvp * float4(p, 1.0);
    o.worldPos = (u.model * float4(p, 1.0)).xyz;
    o.normal = (u.normalMatrix * float4(n, 0.0)).xyz;
    return o;
}

static float3 srgbToLinear(float3 c) { return pow(saturate(c), float3(2.2)); }
static float3 linearToSrgb(float3 c) { return pow(saturate(c), float3(1.0 / 2.2)); }

fragment float4 mesh_fragment(MeshOut in [[stage_in]],
                              constant MeshUniforms &u [[buffer(1)]],
                              texture2d<float> peopleMask [[texture(0)]]) {
    float3 base = srgbToLinear(u.color.rgb);
    float metallic = u.params.x;
    float rough = clamp(u.params.y, 0.04, 1.0);
    float emissive = u.params.z;
    float alpha = saturate(u.color.a * u.params.w);
    if (u.maskParams.x > 0.5) {
        constexpr sampler ms(address::clamp_to_edge, filter::linear);
        float2 suv = in.position.xy / max(u.maskParams.yz, float2(1.0));
        float m = peopleMask.sample(ms, suv).r;
        alpha *= 1.0 - smoothstep(0.35, 0.65, m);
    }
    if (alpha <= 0.0005) discard_fragment();

    float3 N = normalize(in.normal);
    float3 V = normalize(u.cameraPos.xyz - in.worldPos);
    if (dot(N, V) < 0.0) N = -N;
    float3 L = normalize(u.lightDir.xyz);
    float3 H = normalize(L + V);

    float ndl = saturate(dot(N, L));
    float ndh = saturate(dot(N, H));
    float shininess = mix(512.0, 4.0, rough);
    float spec = pow(ndh, shininess) * (shininess + 8.0) / 25.13;

    // ambiente de estúdio falso (céu claro em cima, chão escuro embaixo)
    float3 R = reflect(-V, N);
    float sky = saturate(R.y * 0.5 + 0.5);
    float3 env = mix(float3(0.06, 0.055, 0.05), float3(0.95, 0.95, 1.0), sky);

    float3 diffuseColor = base * (1.0 - metallic);
    float3 specColor = mix(float3(0.04), base, metallic);
    float3 ambient = diffuseColor * 0.35 + specColor * env * (1.0 - rough * 0.7) * mix(0.3, 1.0, metallic);
    float3 color = ambient + (diffuseColor * ndl + specColor * spec * ndl) * 1.1;
    color = mix(color, base * 1.4 + 0.1, emissive);

    float3 outColor = linearToSrgb(color);
    return float4(outColor * alpha, alpha);   // pré-multiplicado
}

// ---------- Efeitos por camada (desfoque, sombra, brilho, desfoque de movimento) ----------
// Texturas intermediárias são RGBA16F pré-multiplicadas, mesmo espaço de cor do alvo.

struct FSOut {
    float4 position [[position]];
    float2 uv;
};

vertex FSOut fs_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    FSOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

struct CopyParams {
    float4 weight;   // x = peso
};

// Cópia com peso: reduz pela metade (média 2x2 pelo filtro linear) ou acumula subquadros.
fragment float4 fx_copy(FSOut in [[stage_in]],
                        texture2d<float> src [[texture(0)]],
                        constant CopyParams &p [[buffer(0)]]) {
    constexpr sampler s(address::clamp_to_zero, filter::linear);
    return src.sample(s, in.uv) * p.weight.x;
}

struct BlurParams {
    float2 step;    // tamanho de 1 texel na direção do passe
    float sigma;    // em texels desta resolução
    float pad;
};

// Gaussiano separável (um passe horizontal, outro vertical).
fragment float4 fx_blur(FSOut in [[stage_in]],
                        texture2d<float> src [[texture(0)]],
                        constant BlurParams &p [[buffer(0)]]) {
    constexpr sampler s(address::clamp_to_zero, filter::linear);
    float sigma = max(p.sigma, 0.05);
    int r = min(int(ceil(sigma * 3.0)), 32);
    float4 acc = float4(0.0);
    float wsum = 0.0;
    for (int i = -r; i <= r; i++) {
        float x = float(i);
        float w = exp(-(x * x) / (2.0 * sigma * sigma));
        acc += src.sample(s, in.uv + p.step * x) * w;
        wsum += w;
    }
    return acc / max(wsum, 1e-5);
}

struct CompositeParams {
    float4 shadowColor;   // rgb + a = opacidade final
    float4 glowColor;     // rgb do brilho; a = 1 usa esta cor, 0 usa as cores da camada
    float2 shadowOffset;  // em UV (y para baixo)
    float glowIntensity;  // 0 = sem brilho
    float shadowOn;
    float useMask;
    float pad;
};

// Junta camada + sombra (por baixo) + brilho (somado) e aplica a máscara de pessoas no conjunto.
fragment float4 fx_composite(FSOut in [[stage_in]],
                             texture2d<float> base [[texture(0)]],
                             texture2d<float> shadow [[texture(1)]],
                             texture2d<float> glow [[texture(2)]],
                             texture2d<float> peopleMask [[texture(3)]],
                             constant CompositeParams &p [[buffer(0)]]) {
    constexpr sampler s(address::clamp_to_zero, filter::linear);
    constexpr sampler ms(address::clamp_to_edge, filter::linear);
    float4 c = base.sample(s, in.uv);
    if (p.shadowOn > 0.5) {
        float a = saturate(shadow.sample(s, in.uv - p.shadowOffset).a) * p.shadowColor.a;
        float4 sh = float4(p.shadowColor.rgb * a, a);
        c = c + sh * (1.0 - c.a);
    }
    if (p.glowIntensity > 0.0) {
        float4 g = glow.sample(s, in.uv);
        float3 grgb = p.glowColor.a > 0.5 ? p.glowColor.rgb * g.a : g.rgb;
        // só cor: com a mistura "over" pré-multiplicada isso vira soma sobre o fundo
        c.rgb += grgb * p.glowIntensity;
    }
    if (p.useMask > 0.5) {
        float m = peopleMask.sample(ms, in.uv).r;
        c *= 1.0 - smoothstep(0.35, 0.65, m);
    }
    return c;
}

// MARK: - Legendas (imagem 2D desenhada pela CPU, composta por cima)

struct OverlayParams {
    float4 rect; // x0, y0 (topo), x1, y1 (base) em NDC
};

vertex FSOut overlay_vertex(uint vid [[vertex_id]], constant OverlayParams &p [[buffer(0)]]) {
    float2 uv = float2((vid == 1 || vid == 3) ? 1.0 : 0.0, (vid >= 2) ? 1.0 : 0.0);
    FSOut o;
    o.position = float4(mix(p.rect.x, p.rect.z, uv.x), mix(p.rect.y, p.rect.w, uv.y), 0, 1);
    o.uv = uv;
    return o;
}

fragment float4 overlay_fragment(FSOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    return tex.sample(s, in.uv);
}
