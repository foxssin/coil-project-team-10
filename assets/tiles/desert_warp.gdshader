shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_enable;
uniform sampler2D warp_noise : repeat_enable;
uniform float texture_scale = 0.08;
uniform float warp_strength = 0.12;
uniform float warp_scale = 0.025;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.95;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Weltkoordinaten als Basis, damit über alle 9 Tiles hinweg keine Kante entsteht
	vec2 base_uv = world_pos.xz * texture_scale;
	
	// Weiche N64-artige UV-Verzerrung aus einem großflächigen Noise
	vec2 offset = texture(warp_noise, world_pos.xz * warp_scale).rg - vec2(0.5);
	vec2 warped_uv = base_uv + offset * warp_strength;
	
	ALBEDO = texture(albedo_tex, warped_uv).rgb;
	ROUGHNESS = roughness_val;
}