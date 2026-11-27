shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_enable;
uniform sampler2D warp_noise : repeat_enable;
uniform float texture_scale = 0.08;
uniform float warp_strength = 0.25;
uniform float warp_scale = 0.03;
uniform float blend_strength : hint_range(0.0, 1.0) = 0.5;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.95;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec2 rotate_uv(vec2 uv, float angle) {
	float s = sin(angle);
	float c = cos(angle);
	return mat2(vec2(c, -s), vec2(s, c)) * uv;
}

void fragment() {
	vec2 offset = texture(warp_noise, world_pos.xz * warp_scale).rg - vec2(0.5);
	vec2 warped_pos = world_pos.xz + (offset * warp_strength / texture_scale);

	// Ebene 1: Original-Ausrichtung
	vec2 uv1 = warped_pos * texture_scale;
	vec3 col1 = texture(albedo_tex, uv1).rgb;

	// Ebene 2: Um 37 Grad gedreht, leicht skaliert & verschoben (füllt die Lücken)
	vec2 uv2 = rotate_uv(warped_pos * (texture_scale * 0.83), 0.65) + vec2(0.37, 0.71);
	vec3 col2 = texture(albedo_tex, uv2).rgb;

	// Dynamische Überblendung basierend auf dem Noise, damit nicht überall dasselbe passiert
	float mask = clamp(texture(warp_noise, world_pos.xz * (warp_scale * 1.5)).r * 1.4 - 0.2, 0.0, 1.0);
	ALBEDO = mix(col1, col2, mask * blend_strength);
	ROUGHNESS = roughness_val;
}