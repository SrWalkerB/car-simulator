shader_type sky;
// Céu estilizado: degradê, brilho do sol, halo e nuvens fofas perto do
// horizonte (ruído). Estático (sem TIME) para o reflexo/ambiente ser barato.

uniform vec3 top_color : source_color = vec3(0.33, 0.56, 0.86);
uniform vec3 horizon_color : source_color = vec3(0.80, 0.87, 0.93);
uniform vec3 ground_color : source_color = vec3(0.45, 0.52, 0.42);
uniform vec3 cloud_color : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 cloud_shadow : source_color = vec3(0.72, 0.78, 0.86);
uniform sampler2D cloud_noise : repeat_enable, filter_linear_mipmap;
uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.48;
uniform float cloud_softness : hint_range(0.01, 0.5) = 0.18;
uniform float cloud_scale = 0.32;
uniform float sun_size = 0.9994;
uniform float sun_glow = 0.35;

void sky() {
	vec3 d = EYEDIR;
	float h = d.y;
	vec3 col = mix(horizon_color, top_color, smoothstep(0.0, 0.55, h));
	col = mix(col, ground_color, smoothstep(0.0, -0.12, h));

	float sun_dot = LIGHT0_ENABLED ? max(dot(d, LIGHT0_DIRECTION), 0.0) : 0.0;
	if (h > -0.02) {
		vec2 uv = d.xz / (h + 0.12) * cloud_scale;
		float n = texture(cloud_noise, uv).r * 0.7 + texture(cloud_noise, uv * 2.7 + 0.37).r * 0.3;
		float c = smoothstep(1.0 - cloud_coverage, 1.0 - cloud_coverage + cloud_softness, n);
		c *= smoothstep(-0.02, 0.12, h) * (1.0 - smoothstep(0.45, 0.85, h) * 0.6);
		// Parte de baixo da nuvem levemente sombreada; perto do sol, brilha.
		float shade = smoothstep(0.35, 0.95, n);
		vec3 cc = mix(cloud_shadow, cloud_color, shade);
		cc += LIGHT0_COLOR * pow(sun_dot, 6.0) * 0.35;
		col = mix(col, cc, c * 0.92);
	}

	// Sol e halo.
	if (LIGHT0_ENABLED) {
		col += LIGHT0_COLOR * smoothstep(sun_size, sun_size + 0.0004, sun_dot) * 6.0;
		col += LIGHT0_COLOR * pow(sun_dot, 18.0) * sun_glow;
		col += LIGHT0_COLOR * pow(sun_dot, 3.0) * 0.06;
	}
	COLOR = col;
}
