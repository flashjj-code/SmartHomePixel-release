shader_type canvas_item;
render_mode unshaded;
uniform sampler2D room_mask_tex : filter_nearest, repeat_disable;
uniform vec2 viewport_size_px;
uniform vec2 camera_origin_px;
uniform float k_iso = 0.5;
uniform float zoom = 1.0;
uniform float night_power = 1.0;
uniform vec2 point_positions[16];
uniform vec4 point_colors[16];
uniform int point_room_id[16];
uniform vec4 band_positions[8];
uniform vec4 band_colors[8];
uniform int band_room_id[8];
// Positions in cm, offsets folded to the ground plane. Profiles are sigma, k, weight.
uniform vec2 wall_offset_cm = vec2(-132.0);
uniform vec2 floor_offset_cm = vec2(143.0,63.0);
uniform vec3 wall_profile = vec3(200.0,1.65,0.54);
uniform vec3 floor_profile = vec3(340.0,1.75,0.22);
uniform vec3 band_profile = vec3(70.0,1.35,0.24);

float decay(vec2 d, vec3 profile) {
	return profile.z * exp(-dot(d,d) * profile.y / max(1.0,profile.x*profile.x));
}

void fragment() {
	vec4 base = texture(TEXTURE,UV);
	int room = int(round(texture(room_mask_tex,SCREEN_UV).r*255.0));
	vec2 uv_px = (SCREEN_UV*viewport_size_px-camera_origin_px)/(2.0*k_iso*zoom);
	vec2 p = vec2(2.0*uv_px.y+uv_px.x,2.0*uv_px.y-uv_px.x);
	vec3 energy = vec3(0.0);
	float total = 0.0;
	if (room != 0 && night_power > 0.001) {
		for (int i=0; i<16; i++) {
			if (room == point_room_id[i] && point_colors[i].a > 0.0) {
				vec2 d = p-point_positions[i];
				float w = point_colors[i].a*(decay(d-wall_offset_cm,wall_profile)+decay(d-floor_offset_cm,floor_profile));
				energy += point_colors[i].rgb*w;
				total += w;
			}
		}
		for (int i=0; i<8; i++) {
			if (room == band_room_id[i] && band_colors[i].a > 0.0) {
				vec2 d = p-band_positions[i].xy;
				vec2 line = band_positions[i].zw-band_positions[i].xy;
				float t = clamp(dot(d,line)/max(dot(line,line),1.0),0.0,1.0);
				float w = band_colors[i].a*decay(d-t*line,band_profile);
				energy += band_colors[i].rgb*w;
				total += w;
			}
		}
	}
	COLOR = vec4(base.rgb*(1.0+energy*night_power*min(1.0,1.35/max(total,0.0001))),base.a);
}
