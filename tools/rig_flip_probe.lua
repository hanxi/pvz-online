-- 镜像对齐探针：同一骨骼、同一动画时刻，分别正常/镜像绘制，检查 pivot 与脚底是否落在同一根轴线上。
-- 用法：./run.sh entry=tools/rig_flip_probe.lua
-- 判定：x=300 处正常/镜像两帧重叠，脚底中心应都在红线（x=300）上；x=600/900 给肉眼对比朝向。
local soluna = require "soluna"
local rig = require "src.view.rig"
local rigs = require "gen.rigs"
local quad = require "soluna.material.quad"

local args = ...
local batch = args.batch
if not batch then
        print("PROBE no batch")
        return nil
end

local KEY <const> = "NormalZombie"
local info = assert(rigs[KEY], "rig data missing: " .. KEY .. " (run: make rigs)")
local H <const> = 190
local T <const> = 0.4   -- 固定的动画时刻，保证两次绘制姿态完全一致

local function make()
        local r = assert(rig.new(KEY, { unit = H / info.height }))
        r:play("walk")
        r:update(T)
        r:update(0)     -- 再推一帧但时间不前进：把插值结果定格
        return r
end

local normal = make()
local flipped = make()

local RED <const> = 0xffff0000
local function marker(x)
        batch:add(quad.quad(1, 260, RED), x, 560)
end

local callback = {}

function callback.frame(count)
        -- x=300：两帧重叠，用来看 pivot 是否重合（正常先画，镜像后画，重合处应看到镜像轮廓）
        marker(300)
        normal:draw(batch, 300, 560)
        flipped:draw(batch, 300, 560, nil, true)
        -- 并排对比
        marker(600)
        marker(900)
        normal:draw(batch, 600, 560)
        flipped:draw(batch, 900, 560, nil, true)
        if count == 1 then
                print("PROBE drawn")
        end
end

return callback
