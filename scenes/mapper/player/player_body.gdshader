shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_always, blend_mix;

uniform vec4 albedo_color : source_color = vec4(0.907145, 0.907145, 0.907145, 1.0);
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D face_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 sun_direction = vec3(-0.76604444, 0.6427876, 0.0);
uniform vec3 sun_color : source_color = vec3(1.0, 0.9666667, 0.9);
uniform vec3 sky_ambient : source_color = vec3(0.55, 0.62, 0.72);
uniform vec3 ground_ambient : source_color = vec3(0.08, 0.06, 0.05);
uniform float sun_energy = 1.0;
uniform vec3 outline_color : source_color = vec3(0.0, 0.0, 0.0);
uniform float outline_thickness : hint_range(0.0, 0.7) = 0.34;

varying vec3 world_normal;

void vertex() {
	world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	vec4 tex = texture(albedo_texture, UV);
	vec3 base_color = tex.rgb * albedo_color.rgb;
	vec3 n = normalize(world_normal);
	float ndotl = dot(n, normalize(sun_direction));
	float toon = smoothstep(-0.015, 0.015, ndotl);
	vec3 ambient = mix(ground_ambient, sky_ambient, clamp(n.y * 0.5 + 0.5, 0.0, 1.0));
	vec3 body_lit = base_color * (ambient + sun_color * (toon * sun_energy));
	vec4 face = texture(face_texture, UV);
	vec3 color = mix(body_lit, face.rgb, face.a);
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fw = max(fwidth(ndotv), 0.01);
	float outline = 1.0 - smoothstep(outline_thickness - fw, outline_thickness + fw, ndotv);
	ALBEDO = mix(color, outline_color, outline);
	ALPHA = tex.a * albedo_color.a;
}
