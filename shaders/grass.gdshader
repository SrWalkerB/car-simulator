shader_type spatial;
// Tufos de grama low-poly com vento. A cor vem do vértice (base escura,
// ponta clara) multiplicada pela cor da instância do MultiMesh.
render_mode cull_disabled, specular_disabled, diffuse_lambert_wrap;

uniform float wind_strength = 0.35;
uniform float wind_speed = 1.7;
uniform float gust_scale = 0.045;

vec3 srgb_to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float gust = sin(TIME * 0.5 + origin.x * gust_scale) * 0.5 + 0.5;
	float wave = sin(TIME * wind_speed + origin.x * 0.21 + origin.z * 0.17);
	float bend = VERTEX.y * VERTEX.y * wind_strength * (0.4 + gust);
	VERTEX.x += wave * bend;
	VERTEX.z += wave * bend * 0.5;
	// Normal para cima: o tufo é iluminado como o chão (sem faces escuras).
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	ALBEDO = srgb_to_linear(COLOR.rgb);
	ROUGHNESS = 1.0;
}
