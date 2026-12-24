shader_type canvas_item;

uniform sampler2D terrain_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float spin_angle = 0.0;
uniform float time_sec = 0.0;

uniform vec3 bg_color : source_color = vec3(0.004, 0.008, 0.015);
uniform vec3 ocean_color : source_color = vec3(0.035294, 0.035294, 0.211765);
uniform vec3 sun_dir = vec3(-0.9848077, 0.17364821, 0.0);
uniform vec3 sun_color : source_color = vec3(1.0, 0.9075061, 0.7100272);
uniform vec3 ambient_color : source_color = vec3(0.015, 0.018, 0.035);
uniform float normal_scale = 0.15;
uniform float land_sun_gain = 1.15;
uniform float land_roughness = 0.03;
uniform float ocean_sun_gain = 0.55;
uniform float ocean_roughness = 0.7;
uniform float ocean_spec_strength = 0.095;
uniform float ocean_spec_power = 5.5;
uniform vec3 ocean_spec_color : source_color = vec3(0.65, 0.58, 0.58);

uniform vec3 scattering_wavelengths = vec3(700.0, 530.0, 440.0);
uniform float halo_intensity = 0.58;
uniform float halo_falloff_power = 2.6;
uniform float rayleigh_depth = 2.05;

float random2(vec2 st) {
	return fract(sin(dot(st, vec2(12.9898, 78.233))) * 43759.5453123);
}

vec3 star_sky(vec3 dir, float t) {
	float longitude = atan(dir.x, dir.z) * 5.0;
	float latitude = asin(clamp(dir.y, -1.0, 1.0)) * 5.0;
	vec2 st = vec2(fract(longitude / (2.0 * PI) + 1.0), latitude / PI * 0.5 + 0.5);
	vec3 col = vec3(0.0);
	for (int layer = 0; layer < 4; layer++) {
		float scale = exp(float(layer + 1) * 2.9999999241);
		vec2 l_st = st * scale - t * (vec2(0.1, 0.0) * (1.0 + float(layer) * 0.3));
		float l_size = 3.0 * (1.0 - float(layer) * 0.2);
		vec2 gid = floor(l_st);
		vec2 gst = fract(l_st);
		float seed = random2(gid);
		vec2 spos = vec2(0.5 + 0.3 * sin(seed * 6.28), 0.5 + 0.2 * cos(seed * 12.56));
		float dist = distance(gst, spos);
		float sz = l_size * 0.01 * (0.5 + 0.5 * seed);
		float star = exp(-(dist * dist) / max(sz * sz, 0.000001));
		float twinkle = 0.4 + 0.6 * (sin(seed * 100.0 + t * 0.3) * cos(seed * 120.0 + t * 2.3));
		vec3 ctype = vec3(random2(gid - 3.0), random2(gid + 7.0), random2(gid + 5.0));
		col += star * twinkle * (1.0 - float(layer) * 0.3) * ctype;
	}
	return bg_color + col * 0.6;
}

void fragment() {
	float aspect = SCREEN_PIXEL_SIZE.y / max(SCREEN_PIXEL_SIZE.x, 0.000001);
	vec2 ndc = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	float tan_half_fov = 0.76732699; // tan(75 deg / 2)
	vec3 ro = vec3(0.0, 0.0, 10.1639385);
	vec3 rd = normalize(vec3(ndc.x * aspect * tan_half_fov, ndc.y * tan_half_fov, -1.0));
	vec3 v_dir = -rd;
	vec3 s_dir = normalize(sun_dir);

	vec3 final_col = star_sky(rd, time_sec);

	// Exact Earth base transform from original background.tscn
	mat3 earth_basis = mat3(
		vec3(0.13917327, 0.0, 0.99026805),
		vec3(-0.3789592, 0.9238795, 0.05325931),
		vec3(-0.9148884, -0.38268346, 0.12857933)
	);
	float cs = cos(spin_angle);
	float sn = sin(spin_angle);
	mat3 spin = mat3(
		vec3(cs, 0.0, -sn),
		vec3(0.0, 1.0, 0.0),
		vec3(sn, 0.0, cs)
	);
	mat3 model = earth_basis * spin;
	mat3 model_inv = transpose(model);

	float b = dot(ro, rd);
	float r_planet = 5.01;
	float r_halo = 5.13;
	float c_p = dot(ro, ro) - r_planet * r_planet;
	float disc_p = b * b - c_p;

	if (disc_p >= 0.0) {
		float t_p = -b - sqrt(disc_p);
		vec3 hit = ro + t_p * rd;
		vec3 n_w = normalize(hit);
		vec3 n_l = normalize(model_inv * n_w);

		// Godot SphereMesh equirectangular UV
		float u = fract(atan(n_l.x, n_l.z) / (2.0 * PI));
		float v = 0.5 - asin(clamp(n_l.y, -1.0, 1.0)) / PI;
		vec2 suv = vec2(u, v);

		vec4 land = texture(terrain_tex, suv);
		float is_land = step(0.5, land.a);
		vec3 base = mix(ocean_color, land.rgb, is_land);

		vec3 t_l = normalize(vec3(n_l.z, 0.0, -n_l.x));
		vec3 b_l = normalize(cross(n_l, t_l));
		vec3 t_w = normalize(model * t_l);
		vec3 b_w = normalize(model * b_l);

		vec3 n_map = texture(normal_tex, suv).xyz * 2.0 - 1.0;
		n_map.xy *= normal_scale * is_land;
		vec3 n_perturbed = normalize(t_w * n_map.x + b_w * n_map.y + n_w * max(n_map.z, 0.05));

		float ndotl_geom = dot(n_w, s_dir);
		float ndotl_bump = dot(n_perturbed, s_dir);

		float land_toon = smoothstep(-0.08, 0.08, ndotl_bump);
		float ocean_toon = smoothstep(-ocean_roughness, ocean_roughness, ndotl_geom);
		float land_horizon = smoothstep(-0.85, -0.25, ndotl_geom);

		vec3 land_lit = base * (ambient_color + sun_color * (land_toon * land_horizon * land_sun_gain));
		vec3 ocean_lit = base * (ambient_color + sun_color * (ocean_toon * ocean_sun_gain));

		vec3 half_v = normalize(s_dir + v_dir);
		float spec = pow(clamp(dot(n_w, half_v), 0.0, 1.0), ocean_spec_power);
		ocean_lit += ocean_spec_color * spec * ocean_spec_strength * smoothstep(-0.15, 0.35, ndotl_geom);

		final_col = mix(ocean_lit, land_lit, is_land);
	} else {
		// Exact outer Rayleigh halo matching stylized_halo.gdshader on back face of R=5.13 sphere
		float c_h = dot(ro, ro) - r_halo * r_halo;
		float disc_h = b * b - c_h;
		if (disc_h >= 0.0) {
			float t_h = -b + sqrt(disc_h);
			vec3 hit_h = ro + t_h * rd;
			vec3 n_h = normalize(hit_h);
			float inner_ndotv = 0.215;
			float edge = clamp(abs(dot(n_h, v_dir)) / inner_ndotv, 0.0, 1.0);
			float glow = pow(edge, halo_falloff_power);
			float ndotl_w = dot(n_h, s_dir);

			vec3 inv_l4 = pow(vec3(440.0) / scattering_wavelengths, vec3(4.0));
			float optical_depth = smoothstep(0.50, -0.18, ndotl_w) * rayleigh_depth;
			vec3 transmittance = exp(-inv_l4 * optical_depth * 3.0);
			vec3 scatter_col = normalize(inv_l4 * transmittance + vec3(0.001)) * 1.45;
			vec3 hcol = mix(vec3(0.26, 0.68, 1.0), scatter_col, smoothstep(0.32, -0.12, ndotl_w));
			float vis = smoothstep(-0.36, 0.25, ndotl_w);
			float alpha = clamp(glow * halo_intensity * vis, 0.0, 1.0);
			final_col += hcol * alpha;
		}
	}

	COLOR = vec4(clamp(final_col, vec3(0.0), vec3(1.0)), 1.0);
}
