shader_type canvas_item;

// from: https://godotshaders.com/shader/web-safe-darkened-gaussian-blur/

uniform sampler2D SCREEN_TEXTURE: hint_screen_texture, repeat_disable, filter_linear_mipmap;
/**
* How blurry the result should be.
* Limited to 20 because of performance, if you want feel free to break it.
*/
uniform float strength : hint_range(0.1, 20.0) = 3.3;
/** 
* Whether blurring should be used at all.
*/
uniform bool enable_blur = true;
/**
* How dark the blur will be
*/
uniform float mix_percentage: hint_range(0.0, 1.0) = 0.3;

void fragment() {
	vec3 pixel;
	if (enable_blur) {
		float radius = max(strength, 1.0);
		float lod = clamp(log2(radius), 0.0, 4.0);
		vec2 step_uv = SCREEN_PIXEL_SIZE * radius;
		vec3 sum = textureLod(SCREEN_TEXTURE, SCREEN_UV, lod).rgb * 0.25;
		sum += (
			textureLod(SCREEN_TEXTURE, SCREEN_UV + vec2(step_uv.x, 0.0), lod).rgb
			+ textureLod(SCREEN_TEXTURE, SCREEN_UV - vec2(step_uv.x, 0.0), lod).rgb
			+ textureLod(SCREEN_TEXTURE, SCREEN_UV + vec2(0.0, step_uv.y), lod).rgb
			+ textureLod(SCREEN_TEXTURE, SCREEN_UV - vec2(0.0, step_uv.y), lod).rgb
		) * 0.125;
		sum += (
			textureLod(SCREEN_TEXTURE, SCREEN_UV + step_uv, lod).rgb
			+ textureLod(SCREEN_TEXTURE, SCREEN_UV - step_uv, lod).rgb
			+ textureLod(SCREEN_TEXTURE, SCREEN_UV + vec2(step_uv.x, -step_uv.y), lod).rgb
			+ textureLod(SCREEN_TEXTURE, SCREEN_UV + vec2(-step_uv.x, step_uv.y), lod).rgb
		) * 0.0625;
		pixel = sum;
	} else {
		pixel = texture(SCREEN_TEXTURE, SCREEN_UV).rgb;
	}
	vec3 color = mix(pixel, vec3(0.0), mix_percentage);
	COLOR = vec4(color, 1.0);
}
