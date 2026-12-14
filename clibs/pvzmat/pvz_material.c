// 本文件派生自 soluna 的 extlua/extlua_sample.c（示例模块），由我们维护：
//  1) perspective_quad 支持 scale_x / scale_y（非均匀几何缩放，骨骼部件的茎需要）；
//  2) 配套的 perspective_quad.glsl 对采样点做 clamp（避免图集边缘越界）。
// 不走 patch 上游示例，避免上游改 sample 时冲突；上游的 extlua.c / materialapi.c
// 仍直接编译进本模块，机制变动可自动跟随。

#include <lua.h>
#include <lauxlib.h>
#include <limits.h>
#include <stdint.h>
#include <string.h>

#include "materialapi.h"
#include "perspective_quad.glsl.h"

LUA_API void luaapi_init(lua_State *L);
void materialapi_init(lua_State *L);

#if defined(_WIN32)
#define EXTLUA_EXPORT __declspec(dllexport)
#else
#define EXTLUA_EXPORT __attribute__((visibility("default")))
#endif

#define PQUAD_CORNER_N 4
#define PQUAD_EPSILON 0.000001f
#define PQUAD_DEPTH 460.0f

struct color {
	unsigned char channel[4];
};

struct pquad_payload {
	float sin_angle;
	float cos_angle;
	/* channel[0]/channel[1]：几何缩放 sx/sy（定点 ×100，1..255），
	 * channel[2]=0 标记启用；channel[3] 是亮度（定点 ×10，10..40）。
	 * 几何只乘缩放值，uv_rect 保持原始图集矩形。 */
	struct color color;
};

typedef char pquad_payload_size_check[sizeof(struct pquad_payload) == MATERIAL_DATA_SIZE ? 1 : -1];

// 12 字节：全部长度单位是设备像素（Lua 侧已经乘过 canvas 缩放）
struct rrect_payload {
	uint16_t w4, h4;     // 宽高 ×4（最大 16383px）
	uint16_t rim565;     // 描边色 RGB565
	uint8_t radius;      // 圆角半径
	uint8_t rim;         // 描边宽度
	uint32_t fill;       // 0xAARRGGBB（与主题调色板同格式）
};

typedef char rrect_payload_size_check[sizeof(struct rrect_payload) == MATERIAL_DATA_SIZE ? 1 : -1];

struct pquad_inst {
	float pos_h0[3];
	float pos_h1[3];
	float pos_h2[3];
	float position[3];
	float uv_rect[4];
	float q[4];
	float brightness;
	// 圆角矩形分支（与 glsl 的属性声明顺序一致）
	float rr_kind;
	float rr_half[2];
	float rr_radius;
	float rr_rim;
	float rr_fill[4];
	float rr_rimc[4];
};

static int perspective_quad_material_id = 0;
static int sdf_rrect_material_id = 0;

static void
set_position_homography(const float pos[PQUAD_CORNER_N][2], struct pquad_inst *inst) {
	const float x0 = pos[0][0], y0 = pos[0][1];
	const float x1 = pos[1][0], y1 = pos[1][1];
	const float x2 = pos[2][0], y2 = pos[2][1];
	const float x3 = pos[3][0], y3 = pos[3][1];
	const float sx = x0 - x1 + x3 - x2;
	const float sy = y0 - y1 + y3 - y2;
	const float dx1 = x1 - x3;
	const float dx2 = x2 - x3;
	const float dy1 = y1 - y3;
	const float dy2 = y2 - y3;
	const float det = dx1 * dy2 - dx2 * dy1;
	float m31 = 0.0f;
	float m32 = 0.0f;
	float abs_det = det < 0.0f ? -det : det;
	if (abs_det > PQUAD_EPSILON) {
		m31 = (sx * dy2 - sy * dx2) / det;
		m32 = (sy * dx1 - sx * dy1) / det;
	}
	const float m11 = x1 - x0 + m31 * x1;
	const float m12 = x2 - x0 + m32 * x2;
	const float m13 = x0;
	const float m21 = y1 - y0 + m31 * y1;
	const float m22 = y2 - y0 + m32 * y2;
	const float m23 = y0;
	inst->pos_h0[0] = m11;
	inst->pos_h0[1] = m21;
	inst->pos_h0[2] = m31;
	inst->pos_h1[0] = m12;
	inst->pos_h1[1] = m22;
	inst->pos_h1[2] = m32;
	inst->pos_h2[0] = m13;
	inst->pos_h2[1] = m23;
	inst->pos_h2[2] = 1.0f;
}

static struct color
get_color(lua_State *L, int index) {
	uint32_t color;
	struct color c;
	lua_getfield(L, index, "color");
	color = (uint32_t)luaL_optinteger(L, -1, 0xffffffff);
	if (!(color & 0xff000000)) {
		color |= 0xff000000;
	}
	c.channel[0] = (color >> 16) & 0xff;
	c.channel[1] = (color >> 8) & 0xff;
	c.channel[2] = color & 0xff;
	c.channel[3] = (color >> 24) & 0xff;
	lua_pop(L, 1);
	return c;
}

static float
get_number_field(lua_State *L, int index, const char *field, float defv) {
	lua_getfield(L, index, field);
	float v = luaL_optnumber(L, -1, defv);
	lua_pop(L, 1);
	return v;
}

static material_error
submit_rrect(const struct material_item *item, void *out) {
	const struct rrect_payload *pl = (const struct rrect_payload *)item->data;
	struct pquad_inst *inst = (struct pquad_inst *)out;
	float w = (float)pl->w4 * 0.25f;
	float h = (float)pl->h4 * 0.25f;
	inst->rr_kind = 1.0f;
	inst->brightness = 1.0f;
	inst->rr_half[0] = w * 0.5f;
	inst->rr_half[1] = h * 0.5f;
	inst->rr_radius = (float)pl->radius;
	inst->rr_rim = (float)pl->rim;
	inst->rr_fill[0] = (float)((pl->fill >> 16) & 0xff) / 255.0f;
	inst->rr_fill[1] = (float)((pl->fill >> 8) & 0xff) / 255.0f;
	inst->rr_fill[2] = (float)(pl->fill & 0xff) / 255.0f;
	inst->rr_fill[3] = (float)((pl->fill >> 24) & 0xff) / 255.0f;
	inst->rr_rimc[0] = (float)((pl->rim565 >> 11) & 0x1f) / 31.0f;
	inst->rr_rimc[1] = (float)((pl->rim565 >> 5) & 0x3f) / 63.0f;
	inst->rr_rimc[2] = (float)(pl->rim565 & 0x1f) / 31.0f;
	inst->rr_rimc[3] = 1.0f;
	// position 是 quad 左上角（batch 已经把它换算成设备像素），vs 里 + half 得到中心
	inst->position[0] = item->x;
	inst->position[1] = item->y;
	inst->position[2] = 0.0f;
	return NULL;
}

static material_error
submit_perspective_quad(const struct material_item *item, void *out) {
	if (item->sprite < 0) {
		return "Perspective quad needs a sprite";
	}
	const struct pquad_payload *payload = (const struct pquad_payload *)item->data;
	float sx = 1.0f;
	float sy = 1.0f;
	if (payload->color.channel[2] == 0 && payload->color.channel[0] > 0 && payload->color.channel[1] > 0) {
		sx = (float)payload->color.channel[0] * (1.0f / 100.0f);
		sy = (float)payload->color.channel[1] * (1.0f / 100.0f);
	}
	float depth = PQUAD_DEPTH;
	float focal = depth;
	float s = payload->sin_angle;
	float c = payload->cos_angle;
	float pos[PQUAD_CORNER_N][2];
	struct pquad_inst *inst = (struct pquad_inst *)out;
	int corner;
	for (corner = 0; corner < PQUAD_CORNER_N; corner++) {
		float x = ((corner & 1) ? (item->rect.w - item->rect.ox) : -item->rect.ox) * sx;
		float y = ((corner >> 1) ? (item->rect.h - item->rect.oy) : -item->rect.oy) * sy;
		float rx = x * c;
		float rz = -x * s;
		float w = depth + rz;
		if (w <= PQUAD_EPSILON) {
			w = PQUAD_EPSILON;
		}
		float scale = focal / w;
		pos[corner][0] = rx * scale;
		pos[corner][1] = y * scale;
		inst->q[corner] = 1.0f / w;
	}
	set_position_homography(pos, inst);
	inst->position[0] = item->x;
	inst->position[1] = item->y;
	inst->position[2] = (float)item->transform_index;
	inst->uv_rect[0] = item->rect.u;
	inst->uv_rect[1] = item->rect.v;
	inst->uv_rect[2] = item->rect.w;
	inst->uv_rect[3] = item->rect.h;
	inst->rr_kind = 0.0f;
	inst->brightness = (float)payload->color.channel[3] / 10.0f;
	return NULL;
}

static void
pipeline_perspective_quad(sg_pipeline_desc *desc) {
	desc->layout.attrs[ATTR_perspective_quad_pos_h0].format = SG_VERTEXFORMAT_FLOAT3;
	desc->layout.attrs[ATTR_perspective_quad_pos_h1].format = SG_VERTEXFORMAT_FLOAT3;
	desc->layout.attrs[ATTR_perspective_quad_pos_h2].format = SG_VERTEXFORMAT_FLOAT3;
	desc->layout.attrs[ATTR_perspective_quad_position].format = SG_VERTEXFORMAT_FLOAT3;
	desc->layout.attrs[ATTR_perspective_quad_uv_rect].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_perspective_quad_q].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_perspective_quad_brightness].format = SG_VERTEXFORMAT_FLOAT;
	desc->layout.attrs[ATTR_perspective_quad_rr_kind].format = SG_VERTEXFORMAT_FLOAT;
	desc->layout.attrs[ATTR_perspective_quad_rr_half].format = SG_VERTEXFORMAT_FLOAT2;
	desc->layout.attrs[ATTR_perspective_quad_rr_radius].format = SG_VERTEXFORMAT_FLOAT;
	desc->layout.attrs[ATTR_perspective_quad_rr_rim].format = SG_VERTEXFORMAT_FLOAT;
	desc->layout.attrs[ATTR_perspective_quad_rr_fill].format = SG_VERTEXFORMAT_FLOAT4;
	desc->layout.attrs[ATTR_perspective_quad_rr_rimc].format = SG_VERTEXFORMAT_FLOAT4;
}

static const struct material_hook perspective_quad_hooks[] = {
	{ "shader", { .shader = perspective_quad_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_perspective_quad } },
	{ "submit", { .submit = submit_perspective_quad } },
	{ NULL, { NULL } },
};

static const struct material_hook sdf_rrect_hooks[] = {
	{ "shader", { .shader = perspective_quad_shader_desc } },
	{ "pipeline", { .pipeline = pipeline_perspective_quad } },
	{ "submit", { .submit = submit_rrect } },
	{ NULL, { NULL } },
};

static int
set_material_id(lua_State *L, int *material_id) {
	int id = luaL_checkinteger(L, 1);
	if (id <= 0) {
		return luaL_error(L, "Invalid material id %d", id);
	}
	*material_id = id;
	return 0;
}

static int
lset_perspective_quad_material_id(lua_State *L) {
	return set_material_id(L, &perspective_quad_material_id);
}

static int
lset_sdf_rrect_material_id(lua_State *L) {
	return set_material_id(L, &sdf_rrect_material_id);
}

static int
lperspective_quad_sprite(lua_State *L) {
	if (perspective_quad_material_id <= 0) {
		return luaL_error(L, "Perspective quad material is not registered");
	}
	lua_Integer sprite = luaL_checkinteger(L, 1);
	luaL_argcheck(L, sprite > 0 && sprite <= INT_MAX, 1, "invalid sprite id");
	luaL_checktype(L, 2, LUA_TTABLE);
	struct pquad_payload payload;
	memset(&payload, 0, sizeof(payload));
	payload.sin_angle = get_number_field(L, 2, "sin_angle", 0.0f);
	payload.cos_angle = get_number_field(L, 2, "cos_angle", 1.0f);
	float brightness = get_number_field(L, 2, "brightness", 1.0f);
	if (!(brightness >= 1.0f)) brightness = 1.0f;
	if (brightness > 4.0f) brightness = 4.0f;
	payload.color.channel[3] = (unsigned char)(brightness * 10.0f + 0.5f);
	{
		float sx = get_number_field(L, 2, "scale_x", 1.0f);
		float sy = get_number_field(L, 2, "scale_y", 1.0f);
		int qx = (int)(sx * 100.0f + 0.5f);
		int qy = (int)(sy * 100.0f + 0.5f);
		if (qx < 1) qx = 1;
		if (qx > 255) qx = 255;
		if (qy < 1) qy = 1;
		if (qy > 255) qy = 255;
		payload.color.channel[0] = (unsigned char)qx;
		payload.color.channel[1] = (unsigned char)qy;
		payload.color.channel[2] = 0;
	}
	struct material_push_item item = {
		.sprite = (int)sprite - 1,
		.data = &payload,
	};
	return material_push(L, perspective_quad_material_id, &item);
}

// 圆角矩形（SDF）图元：w/h/radius/rim 都是设备像素，颜色为 0xAARRGGBB。
// 位置由 batch:add 和 layer 写入 stream。
static int
lrrect(lua_State *L) {
	if (sdf_rrect_material_id <= 0) {
		return luaL_error(L, "SDF rounded rectangle material is not registered");
	}
	float w = (float)luaL_checknumber(L, 1);
	float h = (float)luaL_checknumber(L, 2);
	float radius = (float)luaL_checknumber(L, 3);
	float rim = (float)luaL_checknumber(L, 4);
	uint32_t fill = (uint32_t)luaL_checkinteger(L, 5);
	uint32_t rimc = (uint32_t)luaL_checkinteger(L, 6);

	int w4 = (int)(w * 4.0f + 0.5f);
	int h4 = (int)(h * 4.0f + 0.5f);
	if (w4 < 1) w4 = 1;
	if (w4 > 0xffff) w4 = 0xffff;
	if (h4 < 1) h4 = 1;
	if (h4 > 0xffff) h4 = 0xffff;
	int r = (int)(radius + 0.5f);
	int rw = (int)(rim + 0.5f);
	if (r < 0) r = 0;
	if (rw < 0) rw = 0;
	if (rw > 255) rw = 255;
	// 圆角半径不能超过半宽 / 半高（w4/h4 是 ×4 像素，所以半宽是 /8）
	int maxr = (w4 < h4 ? w4 : h4) / 8;
	if (r > maxr) r = maxr;
	if (r > 255) r = 255;

	unsigned r8 = (rimc >> 16) & 0xff;
	unsigned g8 = (rimc >> 8) & 0xff;
	unsigned b8 = rimc & 0xff;

	struct rrect_payload pl;
	pl.w4 = (uint16_t)w4;
	pl.h4 = (uint16_t)h4;
	pl.rim565 = (uint16_t)(((r8 >> 3) << 11) | ((g8 >> 2) << 5) | (b8 >> 3));
	pl.radius = (uint8_t)r;
	pl.rim = (uint8_t)rw;
	pl.fill = fill;

	struct material_push_item item = {
		.sprite = -1,
		.data = &pl,
	};
	return material_push(L, sdf_rrect_material_id, &item);
}

static int
finish_material_module(lua_State *L, const struct material_hook *hooks) {
	lua_pushinteger(L, sizeof(struct pquad_inst));
	lua_setfield(L, -2, "instance_size");
	material_push_hooks(L, hooks);
	lua_setfield(L, -2, "hooks");
	return 1;
}

// wasm side module 的 web_init.c 也会注册这两个模块。
int
luaopen_ext_material_perspective_quad(lua_State *L) {
	luaL_checkversion(L);
	luaL_Reg l[] = {
		{ "set_material_id", lset_perspective_quad_material_id },
		{ "sprite", lperspective_quad_sprite },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	lua_pushboolean(L, 1);
	lua_setfield(L, -2, "supports_brightness");
	return finish_material_module(L, perspective_quad_hooks);
}

int
luaopen_ext_material_sdf_rrect(lua_State *L) {
	luaL_checkversion(L);
	luaL_Reg l[] = {
		{ "set_material_id", lset_sdf_rrect_material_id },
		{ "rrect", lrrect },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	return finish_material_module(L, sdf_rrect_hooks);
}

static int
lhello(lua_State *L) {
	lua_pushstring(L, "Hello World From Sample");
	return 1;
}

static int
luaopen_foobar(lua_State *L) {
	luaL_Reg l[] = {
		{ "hello", lhello },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	return 1;
}

#if !defined(PVZ_MAT_WEB_COMBINED)
// wasm 构建把材质与网络桥合并进一个 side module，入口由 web_init.c 提供。
EXTLUA_EXPORT int
extlua_init(lua_State *L) {
	luaapi_init(L);
	materialapi_init(L);
	luaL_Reg l[] = {
		{ "ext.foobar", luaopen_foobar },
		{ "ext.material.perspective_quad", luaopen_ext_material_perspective_quad },
		{ "ext.material.sdf_rrect", luaopen_ext_material_sdf_rrect },
		{ NULL, NULL },
	};
	luaL_newlib(L, l);
	return 1;
}
#endif
