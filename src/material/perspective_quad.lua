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
        }
}
