local new_material = require "src.material.pvzmat"
local rrect = require "ext.material.sdf_rrect"

local ctx = ...
return new_material(ctx, rrect, "pvz-sdf-rrect", false)
