-- 外部材质：perspective_quad（soluna 官方 extlua 方案，cloudwu/soluna#69 / #73）。
--
-- 骨骼动画需要部件级水平镜像，而核心 batch 的变换恒为 s·R(θ)（det >= 0），做不出反射。
-- 这个材质由 ext.material.perspective_quad（3rd/soluna/extlua/extlua_sample.c）提供 C 钩子：
-- 每个实例在 CPU 侧把 sprite rect 的四个角算成局部坐标，写进 3x3 单应矩阵，
-- 所以 cos_angle = -1 就是绕 pivot 的水平翻转，不需要复制图集、不改引擎源码。
--
-- 本文件是材质工厂：render 服务建材质时以 mctx 为参数执行，返回 { cobj = ... }。
-- 挂载点见 main.game 的 extlua_material / extlua_material_path。
local render = require "soluna.render"
local matext = require "soluna.material.ext"
local pqmat = require "ext.material.perspective_quad"

local ctx = ...

pqmat.set_material_id(ctx.id)

local inst_buffer = render.buffer {
        type = "vertex",
        label = "pvz-perspective-quad-instance",
        size = pqmat.instance_size * ctx.settings.draw_instance,
}

local bindings = render.bindings()
bindings:vbuffer(0, inst_buffer)
bindings:view(0, ctx.views.storage)
bindings:sampler(0, ctx.default_sampler)

-- 纹理槽 1 必须从一开始就有合法 view。骨骼部件（kind=0）每次绘制会把图集页写进这个
-- 槽，但 SDF 圆角（kind=1）不采样纹理：drawmgr 给它的 texid = -1，render.lua 不会更新
-- 这一槽；空句柄会让 sg_apply_bindings 校验失败、整批静默丢掉（主菜单没有精灵时圆角
-- 全消失，战斗里因为前面画过骨骼才看不出来）。占位 view/image 还必须挂在返回表上
-- （keepalive）——bindings 只存裸句柄，GC 的 __gc 会 sg_destroy_view。
local placeholder_img = render.image {
        width = 1,
        height = 1,
        pixel_format = "RGBA8",
        label = "pvz-perspective-quad-placeholder",
}
local placeholder_view = render.view { texture = placeholder_img }
bindings:view(1, placeholder_view)

return {
        cobj = matext.new {
                id = ctx.id,
                instance_size = pqmat.instance_size,
                inst_buffer = inst_buffer,
                transient_buffer = ctx.transient_buffer,
                bindings = bindings,
                uniform_slot = 0,
                sr_buffer = ctx.sr_buffer,
                sprite_bank = ctx.bank_ptr,
                texture_view_slot = 1,
                hooks = pqmat.hooks,
                label = "pvz-perspective-quad-pipeline",
        },
        -- 仅用于钉住占位纹理/视图（见上），不参与绘制。
        keepalive = { placeholder_img, placeholder_view, bindings, inst_buffer },
}
