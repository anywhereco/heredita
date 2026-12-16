shader_type canvas_item;

uniform sampler2D t0 : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform vec2 blur_size = vec2(.5, .5);

void fragment() {
	float lod = clamp(log2(max(max(blur_size.x, blur_size.y), 1.0) * 1.5), 0.0, 3.0);
	vec2 step_uv = SCREEN_PIXEL_SIZE * blur_size * 1.5;
	vec4 sum = textureLod(t0, SCREEN_UV, lod) * 0.25;
	sum += (
		textureLod(t0, SCREEN_UV + vec2(step_uv.x, 0.0), lod)
		+ textureLod(t0, SCREEN_UV - vec2(step_uv.x, 0.0), lod)
		+ textureLod(t0, SCREEN_UV + vec2(0.0, step_uv.y), lod)
		+ textureLod(t0, SCREEN_UV - vec2(0.0, step_uv.y), lod)
	) * 0.125;
	sum += (
		textureLod(t0, SCREEN_UV + step_uv, lod)
		+ textureLod(t0, SCREEN_UV - step_uv, lod)
		+ textureLod(t0, SCREEN_UV + vec2(step_uv.x, -step_uv.y), lod)
		+ textureLod(t0, SCREEN_UV + vec2(-step_uv.x, step_uv.y), lod)
	) * 0.0625;
	COLOR = sum;
}
