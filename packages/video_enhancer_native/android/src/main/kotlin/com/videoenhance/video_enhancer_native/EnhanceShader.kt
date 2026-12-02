package com.videoenhance.video_enhancer_native

/**
 * Bounded physical filter parameters (mapped from UI values in Dart
 * `FilterParams.fromSettings`). Same ranges as iOS `FilterParams`.
 */
data class FilterParams(
    val sharpen: Float = 0f,     // 0..1.5
    val denoise: Float = 0f,     // 0..1
    val clarity: Float = 0f,     // 0..1
    val contrast: Float = 1f,    // 0.8..1.2
    val saturation: Float = 1f,  // 0.7..1.3
    val exposureEv: Float = 0f,  // -0.5..0.5
) {
    val isIdentity: Boolean get() = this == IDENTITY

    companion object {
        val IDENTITY = FilterParams()

        fun fromMap(map: Map<*, *>?): FilterParams {
            fun f(key: String, def: Float): Float = (map?.get(key) as? Number)?.toFloat() ?: def
            return FilterParams(
                sharpen = f("sharpen", 0f).coerceIn(0f, 1.5f),
                denoise = f("denoise", 0f).coerceIn(0f, 1f),
                clarity = f("clarity", 0f).coerceIn(0f, 1f),
                contrast = f("contrast", 1f).coerceIn(0.8f, 1.2f),
                saturation = f("saturation", 1f).coerceIn(0.7f, 1.3f),
                exposureEv = f("exposureEv", 0f).coerceIn(-0.5f, 0.5f),
            )
        }
    }
}

/**
 * Single-pass enhancement shader shared by the Media3 export effect and the
 * preview renderer, so preview and export use identical maths.
 * Order: edge-preserving denoise → luminance sharpen → clarity (large-radius
 * local contrast) → exposure → contrast → saturation.
 */
object EnhanceShader {
    /** Same as Media3's vertex_shader_copy_es2.glsl. */
    const val VERTEX = """
attribute vec4 aFramePosition;
varying vec2 vTexSamplingCoord;
void main() {
  gl_Position = aFramePosition;
  vTexSamplingCoord = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
}
"""

    const val FRAGMENT = """
precision highp float;
uniform sampler2D uTexSampler;
uniform vec2 uTexelSize;
uniform float uScale;
uniform float uSharpen;
uniform float uDenoise;
uniform float uClarity;
uniform float uContrast;
uniform float uSaturation;
uniform float uExposure;
varying vec2 vTexSamplingCoord;

const vec3 W = vec3(0.2126, 0.7152, 0.0722);

vec3 tap(vec2 o) {
  return texture2D(uTexSampler, vTexSamplingCoord + o * uTexelSize).rgb;
}

void main() {
  vec4 src = texture2D(uTexSampler, vTexSamplingCoord);
  vec3 c = src.rgb;
  float s = max(uScale, 0.25);
  vec3 n0 = tap(vec2(-s, -s)); vec3 n1 = tap(vec2(0.0, -s)); vec3 n2 = tap(vec2(s, -s));
  vec3 n3 = tap(vec2(-s, 0.0));                              vec3 n5 = tap(vec2(s, 0.0));
  vec3 n6 = tap(vec2(-s, s));  vec3 n7 = tap(vec2(0.0, s));  vec3 n8 = tap(vec2(s, s));
  vec3 box = (n0 + n1 + n2 + n3 + c + n5 + n6 + n7 + n8) / 9.0;

  vec3 base = c;
  if (uDenoise > 0.001) {
    float sigma = 0.02 + 0.10 * uDenoise;
    float inv = 1.0 / (2.0 * sigma * sigma);
    vec3 acc = c;
    float wsum = 1.0;
    vec3 d; float w;
    d = n0 - c; w = exp(-dot(d, d) * inv); acc += n0 * w; wsum += w;
    d = n1 - c; w = exp(-dot(d, d) * inv); acc += n1 * w; wsum += w;
    d = n2 - c; w = exp(-dot(d, d) * inv); acc += n2 * w; wsum += w;
    d = n3 - c; w = exp(-dot(d, d) * inv); acc += n3 * w; wsum += w;
    d = n5 - c; w = exp(-dot(d, d) * inv); acc += n5 * w; wsum += w;
    d = n6 - c; w = exp(-dot(d, d) * inv); acc += n6 * w; wsum += w;
    d = n7 - c; w = exp(-dot(d, d) * inv); acc += n7 * w; wsum += w;
    d = n8 - c; w = exp(-dot(d, d) * inv); acc += n8 * w; wsum += w;
    base = mix(c, acc / wsum, clamp(uDenoise * 1.2, 0.0, 1.0));
  }

  if (uSharpen > 0.001) {
    float detail = dot(base, W) - dot(box, W);
    base += vec3(detail * uSharpen * 2.0);
  }

  if (uClarity > 0.001) {
    float r = 18.0 * s;
    float h = r * 0.7071;
    float q = r * 0.5;
    float blur = dot(tap(vec2(r, 0.0)), W) + dot(tap(vec2(-r, 0.0)), W)
               + dot(tap(vec2(0.0, r)), W) + dot(tap(vec2(0.0, -r)), W)
               + dot(tap(vec2(h, h)), W) + dot(tap(vec2(-h, h)), W)
               + dot(tap(vec2(h, -h)), W) + dot(tap(vec2(-h, -h)), W)
               + dot(tap(vec2(q, 0.0)), W) + dot(tap(vec2(-q, 0.0)), W)
               + dot(tap(vec2(0.0, q)), W) + dot(tap(vec2(0.0, -q)), W);
    blur /= 12.0;
    float l = dot(base, W);
    float mid = 1.0 - abs(l * 2.0 - 1.0);
    base += vec3((l - blur) * 1.2 * uClarity * (0.5 + 0.5 * mid));
  }

  if (abs(uExposure) > 0.0001) {
    vec3 lin = pow(max(base, vec3(0.0)), vec3(2.2)) * exp2(uExposure);
    base = pow(lin, vec3(1.0 / 2.2));
  }
  base = (base - 0.5) * uContrast + 0.5;
  float luma = dot(base, W);
  base = mix(vec3(luma), base, uSaturation);
  gl_FragColor = vec4(clamp(base, 0.0, 1.0), src.a);
}
"""

    /** Filter radii are defined for a 1080-pixel short edge (matches iOS). */
    fun scaleFor(width: Int, height: Int): Float = minOf(width, height) / 1080f
}
