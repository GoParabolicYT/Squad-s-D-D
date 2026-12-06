// A river laid by a site (WorldMeshes "river": flat ribbons that follow the ground). Rippled, glossy water;
// at night (`night`, set by WorldAtmosphere.set_night) the ripple crests catch the moon in soft silver.
// World-space ripples, so the pieces join seamlessly. Each vertex is drawn a little toward the eye (`pull`,
// a share of its distance; the picture doesn't move, only the depth), so the coarser far terrain never
// cuts the water into dashes.
shader_type spatial;
render_mode cull_disabled;

uniform float night = 0.0;
uniform float pull = 0.005;
uniform vec3 deep : source_color = vec3(0.09, 0.15, 0.17);
uniform vec3 deep_night : source_color = vec3(0.03, 0.05, 0.075);
uniform vec3 silver : source_color = vec3(0.7, 0.76, 0.88);

varying vec3 v_w;

void vertex() {
	v_w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 vp = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	POSITION = PROJECTION_MATRIX * vec4(vp * (1.0 - pull), 1.0);
}

void fragment() {
	vec2 p = v_w.xz;
	float t = TIME;
	float r1 = sin(p.x * 0.85 + t * 1.5) * sin(p.y * 1.21 - t * 1.05);
	float r2 = sin(p.x * 2.6 - t * 2.2 + p.y * 1.8) * 0.5;
	float r3 = sin(p.x * 6.1 + p.y * 4.7 + t * 3.1) * 0.25;
	vec3 n = normalize(vec3(r1 * 0.11 + r2 * 0.07 + r3 * 0.05, 1.0, r2 * 0.09 - r3 * 0.04));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 5.0);
	ALBEDO = mix(deep, deep_night, night);
	METALLIC = 0.1;
	ROUGHNESS = mix(0.08, 0.18, night);
	SPECULAR = mix(0.75, 0.5, night);
	float glint = smoothstep(0.78, 1.0, r1 * 0.5 + 0.5 + r2 * 0.3 + r3 * 0.35);
	EMISSION = silver * (fres * 0.12 + glint * 0.2 + 0.015) * night + silver * fres * 0.03 * (1.0 - night);
}
