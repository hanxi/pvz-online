@vs vs
layout(binding=0) uniform vs_params {
	vec4 framesize;
	vec2 texsize;
};

in vec3 pos_h0;
in vec3 pos_h1;
in vec3 pos_h2;
in vec3 position;
in vec4 uv_rect;
in vec4 q;

in float brightness;

// 圆角矩形分支（kind=1）：只用到 position + 下面这些；kind=0 时全 0
in float rr_kind;
in vec2 rr_half;
in float rr_radius;
in float rr_rim;
in vec4 rr_fill;
in vec4 rr_rimc;

out vec3 uvq;
out vec4 frag_color;
out flat vec2 tex_scale;

out float v_kind;
out vec2 v_local;
out vec2 v_half;
out float v_radius;
out float v_rim;
out vec4 v_fill;
out vec4 v_rimc;

struct sr_mat {
	mat2 m;
};

layout(binding=0) readonly buffer sr_lut {
	sr_mat sr[];
};

void main() {
	vec2 corner = vec2(float(gl_VertexIndex & 1), float(gl_VertexIndex >> 1));
	vec2 pos;
	if (rr_kind > 0.5) {
		// 形状自己算 quad：外扩 1px 给解析抗锯齿留过渡带
		vec2 h = rr_half;
		vec2 p = (corner * 2.0 - 1.0) * (h + vec2(1.0));
		pos = position.xy + h + p;
		v_local = p;
		v_half = h;
		v_radius = rr_radius;
		v_rim = rr_rim;
		v_fill = rr_fill;
		v_rimc = rr_rimc;
		uvq = vec3(0.0);
	} else {
		mat3 pos_h = mat3(pos_h0, pos_h1, pos_h2);
		vec3 pos_hv = pos_h * vec3(corner, 1.0);
		float pos_w = max(pos_hv.z, 1e-6);
		pos = (pos_hv.xy / pos_w) * sr[int(position.z)].m + position.xy;
		vec2 uv = uv_rect.xy + uv_rect.zw * corner;
		float qx0 = mix(q.x, q.y, corner.x);
		float qx1 = mix(q.z, q.w, corner.x);
		float qv = max(mix(qx0, qx1, corner.y), 1e-6);
		uvq = vec3(uv * qv, qv);
		v_local = vec2(0.0);
		v_half = vec2(0.0);
		v_radius = 0.0;
		v_rim = 0.0;
		v_fill = vec4(0.0);
		v_rimc = vec4(0.0);
	}
	gl_Position = vec4(pos * framesize.xy + framesize.zw, 0.0, 1.0);
	frag_color = vec4(vec3(brightness), 1.0);
	tex_scale = texsize;
	v_kind = rr_kind;
}

@end

@fs fs
layout(binding=1) uniform texture2D tex;
layout(binding=0) uniform sampler smp;

in vec3 uvq;
in vec4 frag_color;
in flat vec2 tex_scale;

in float v_kind;
in vec2 v_local;
in vec2 v_half;
in float v_radius;
in float v_rim;
in vec4 v_fill;
in vec4 v_rimc;

out vec4 out_color;

// 圆角矩形有向距离场：内部为负
float sd_rbox(vec2 p, vec2 b, float r) {
	vec2 q = abs(p) - b + vec2(r);
	return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - r;
}

void main() {
	if (v_kind > 0.5) {
		float inside = -sd_rbox(v_local, v_half, v_radius);
		// 1px 解析覆盖（等价于 Skia/Cairo 的矢量光栅化边缘）
		float cov = clamp(inside + 0.5, 0.0, 1.0);
		// 描边：inside 从 0 到 rim 是描边带；两边各 1px 过渡
		float t = clamp(inside - v_rim + 0.5, 0.0, 1.0);
		vec4 col = mix(v_rimc, v_fill, t);
		out_color = vec4(col.rgb, col.a * cov);
		return;
	}
	vec3 proj_uv = vec3(uvq.xy * tex_scale, uvq.z);
	vec2 uv = proj_uv.xy / proj_uv.z;
	out_color = texture(sampler2D(tex, smp), uv) * frag_color;
}
@end

@program perspective_quad vs fs
