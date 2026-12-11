local render = require "soluna.render"
local matext = require "soluna.material.ext"

return function(ctx, material, label, textured)
	local inst_buffer = render.buffer {
		type = "vertex",
		label = label .. "-instance",
		size = material.instance_size * ctx.settings.draw_instance,
	}

	local bindings = render.bindings()
	bindings:vbuffer(0, inst_buffer)
	bindings:view(0, ctx.views.storage)
	bindings:sampler(0, ctx.default_sampler)

	local keepalive
	if not textured then
		-- 圆角与骨骼共用 shader；圆角批次没有图集，仍需给 shader 的纹理槽绑定合法 view。
		-- bindings 只存句柄，保留 image 和 view，避免 GC 让圆角整批消失。
		local img = render.image {
			width = 1,
			height = 1,
			pixel_format = "RGBA8",
			label = label .. "-placeholder",
		}
		local view = render.view { texture = img }
		bindings:view(1, view)
		keepalive = { img, view }
	end

	local cobj = matext.new {
		id = ctx.id,
		instance_size = material.instance_size,
		inst_buffer = inst_buffer,
		transient_buffer = ctx.transient_buffer,
		bindings = bindings,
		uniform_slot = 0,
		sr_buffer = ctx.sr_buffer,
		sprite_bank = textured and ctx.bank_ptr or nil,
		texture_view_slot = textured and 1 or nil,
		hooks = material.hooks,
		label = label .. "-pipeline",
	}
	material.set_material_id(ctx.id)
	return { cobj = cobj, keepalive = keepalive }
end
