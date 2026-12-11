-- 外部材质：perspective_quad（soluna 官方 extlua 方案，cloudwu/soluna#69 / #73）。
--
-- 骨骼动画需要部件级水平镜像，而核心 batch 的变换恒为 s·R(θ)（det >= 0），做不出反射。
-- ext.material.perspective_quad 提供 C 钩子：
-- 每个实例在 CPU 侧把 sprite rect 的四个角算成局部坐标，写进 3x3 单应矩阵，
-- 所以 cos_angle = -1 就是绕 pivot 的水平翻转，不需要复制图集、不改引擎源码。
--
-- 本文件是材质工厂：render 服务建材质时以 mctx 为参数执行，返回 { cobj = ... }。
-- 挂载点见 main.game 的 extlua_material / extlua_material_path。
local new_material = require "src.material.pvzmat"
local pqmat = require "ext.material.perspective_quad"

local ctx = ...
return new_material(ctx, pqmat, "pvz-perspective-quad", true)
