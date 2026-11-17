local S = core.get_translator(core.get_current_modname())
local explosions_griefing = core.settings:get_bool("mcl_explosions_griefing", true)

mcl_tnt = {}

-- Keep alias for compatibility with mods which use it
tnt = mcl_tnt --luacheck: globals tnt

mcl_tnt.BOOMTIMER = 4
mcl_tnt.BLINKTIMER = 0.25

local function spawn_tnt(pos, entname)
	core.sound_play("tnt_ignite", { pos = pos, gain = 1.0, max_hear_distance = 15 }, true)
	local ent = core.add_entity(pos, entname)
	if ent then
		ent:set_armor_groups({ immortal = 1 })
	end
	return ent
end

-- `source` is the entity priming it or nil (TntBlock.prime); explosions
-- (TntBlock.wasExploded) pass `exploded` and are no prime_fuse event
function mcl_tnt.ignite(pos, source, exploded)
	core.remove_node(pos)
	local e = spawn_tnt(pos, "mcl_tnt:tnt")
	core.check_for_falling(pos)
	if e and not exploded and mcl_gameevent then
		if source and not core.is_player(source)
				and not (type(source) == "userdata" and source:get_luaentity()) then
			source = nil
		end
		mcl_gameevent.emit("prime_fuse", pos, {source = source})
	end
	return e
end

---Add smoke particle of entity at pos.
---
---Intended to be called every step.
function mcl_tnt.smoke_step(pos)
	-- SmokeParticle: lifetime 8 / (rand * 0.8 + 0.2) ticks, friction 0.96,
	-- rising with gravity -0.1
	core.add_particle({
		pos                = vector.offset(pos, 0, 0.5, 0),
		velocity           = vector.new(math.random() * 0.6 - 0.3, math.random() * 0.6 - 0.1, math.random() * 0.6 - 0.3),
		acceleration       = vector.new(0, 1.6, 0),
		drag               = vector.new(0.82, 0.82, 0.82),
		expirationtime     = 0.4 / (math.random() * 0.8 + 0.2),
		size               = 1.5 + math.random() * 1.5,
		collisiondetection = true,
		texture            = mcl_util.random_smoke_texture(mcl_util.smoke_textures),
		animation          = mcl_util.smoke_animation,
	})
end

-- TntBlock.prime: the primed TNT entity at the block, which is removed
-- by the caller
local function prime(pos)
	local e = spawn_tnt(pos, "mcl_tnt:tnt")
	if e and mcl_gameevent then
		mcl_gameevent.emit("prime_fuse", pos, {})
	end
	return e
end

local TNT_RANGE = 3

local sounds = mcl_sounds.node_sound_wood_defaults()

local longdesc
if explosions_griefing then
	longdesc = S("An explosive device. When it explodes, it will hurt living beings and destroy blocks around it. TNT has an explosion power of @1. With a small chance, blocks may drop as an item (as if being mined) rather than being destroyed. TNT can be ignited by tools, explosions, fire, lava and redstone signals."
		, TNT_RANGE)
else
	longdesc = S("An explosive device. When it explodes, it will hurt living beings. TNT has an explosion power of @1. TNT can be ignited by tools, explosions, fire, lava and redstone signals."
		, TNT_RANGE)
end

core.register_node("mcl_tnt:tnt", {
	tiles = {
		"default_tnt_top.png",
		"default_tnt_bottom.png",
		"default_tnt_side.png",
		"default_tnt_side.png",
		"default_tnt_side.png",
		"default_tnt_side.png",
	},
	is_ground_content = false,
	description = S("TNT"),
	paramtype = "light",
	sunlight_propagates = true,
	_tt_help = S("Ignited by tools, explosions, fire, lava, redstone power") ..
		"\n" .. S("Explosion power: @1", tostring(TNT_RANGE)),
	_doc_items_longdesc = longdesc,
	_doc_items_usagehelp = S("Place the TNT and ignite it with one of the methods above. Quickly get in safe distance. The TNT will start to be affected by gravity and explodes in 4 seconds."),
	groups = { dig_immediate = 3, tnt = 1, enderman_takable = 1, flammable = -1 },
	on_blast = function(pos, _)
		local e = mcl_tnt.ignite(pos, nil, true)
		if e then
			e:get_luaentity().timer = mcl_tnt.BOOMTIMER - (0.5 + math.random())
		end
	end,
	_on_ignite = function(user, pointed_thing)
		mcl_tnt.ignite(pointed_thing.under, user)
		return true
	end,
	_on_burn = function(pos)
		mcl_tnt.ignite(pos)
		return true
	end,
	_on_dispense = function(_, _, droppos, dropnode)
		local name = dropnode.name
		if core.get_item_group(name, "solid") ~= 1 and core.get_item_group(name, "opaque") ~= 1 then
			local fr = mcl_util.float_random
			local pos = vector.offset(droppos, fr(-0.025, 0.025), 0, fr(-0.025, 0.025))
			spawn_tnt(pos, "mcl_tnt:tnt")
			if mcl_gameevent then
				mcl_gameevent.emit("entity_place", droppos, {})
			end
		end
	end,
	_on_arrow_hit = function(_, arrowent)
		if mcl_burning.is_burning(arrowent.object) then
			mcl_tnt.ignite(arrowent._stuckin, mcl_gameevent
				and mcl_gameevent.get_projectile_owner(arrowent.object))
		end
	end,
	-- TntBlock.onPlace and TntBlock.neighborChanged: primed by a signal
	_mcl_redstone = {
		on_place = function(pos, node, oldnode)
			if oldnode.name ~= node.name and mcl_redstone.has_neighbor_signal(pos) then
				prime(pos)
				mcl_redstone.remove_block(pos, false)
			end
		end,
		neighbor_changed = function(pos)
			if mcl_redstone.has_neighbor_signal(pos) then
				prime(pos)
				mcl_redstone.remove_block(pos, false)
			end
		end,
	},
	sounds = sounds,
})

local TNT = {
	initial_properties = {
		physical = true, -- Collides with things
		collide_with_objects = false, -- Allow stacking to other ignited TNT
		--weight = -100,
		collisionbox = { -0.5, -0.5, -0.5, 0.5, 0.5, 0.5 },
		visual = "cube",
		textures = {
			"default_tnt_top.png",
			"default_tnt_bottom.png",
			"default_tnt_side.png",
			"default_tnt_side.png",
			"default_tnt_side.png",
			"default_tnt_side.png",
		},
	},
	description = S("TNT"),
	-- Initial value for our timer
	timer = 0,
	blinktimer = 0,
	tnt_knockback = true,
	blinkstatus = true,
	_mcl_fishing_hookable = true,
	_mcl_fishing_reelable = true,
}

function TNT:check_water_flow(p)
	-- Add water flowing for TNT
	local node, nn, def
	node = core.get_node_or_nil(p)
	if node then
		nn = node.name
		def = core.registered_nodes[nn]
	end

	-- Move item around on flowing liquids
	if def and def.liquidtype == "flowing" then

		--[[ Get flowing direction (function call from flowlib), if there's a liquid.
		NOTE: According to Qwertymine, flowlib.quickflow is only reliable for liquids with a flowing distance of 7.
		Luckily, this is exactly what we need if we only care about water, which has this flowing distance. ]]
		local vec = flowlib.quick_flow(p, node)
		-- Just to make sure we don't manipulate the speed for no reason
		if vec.x ~= 0 or vec.y ~= 0 or vec.z ~= 0 then
			-- Minecraft Wiki: Flowing speed is "about 1.39 meters per second"
			local f = 1.39
			-- Set new item moving speed into the direciton of the liquid, keeping vertical acceleration untouched
			local newv = vector.multiply(vec, f)
			local yaccel = self.object:get_acceleration().y
			self.object:set_acceleration({x = 0, y = yaccel, z = 0})
			self.object:set_velocity({x = newv.x, y = -0.22, z = newv.z})

			self.physical_state = true
			self._flowing = true
			self.object:set_properties({
				physical = true
			})
			return
		end
	elseif self._flowing == true then
		-- Disable flowing physics if not on/in flowing liquid
		self._flowing = false
		return
	end
end

function TNT:on_activate(_, _)
	local phi = math.random(0, 65535) / 65535 * 2 * math.pi
	local hdir_x = math.cos(phi) * 0.02
	local hdir_z = math.sin(phi) * 0.02
	self.object:add_velocity(vector.new(hdir_x, 2, hdir_z))
	self.object:set_acceleration(vector.new(0, -10, 0))
	self.object:set_texture_mod("^mcl_tnt_blink.png")
end

--[[local function add_effects(pos, radius, drops)
	core.add_particlespawner({
		amount = 64,
		time = 0.5,
		minpos = vector.subtract(pos, radius / 2),
		maxpos = vector.add(pos, radius / 2),
		minvel = vector.new(-10, -10, -10),
		maxvel = vector.new(10, 10, 10),
		minacc = vector.new(),
		maxacc = vector.new(),
		minexptime = 1,
		maxexptime = 2.5,
		minsize = radius * 1,
		maxsize = radius * 3,
		texture = "mcl_particles_smoke.png",
	})

	-- we just dropped some items. Look at the items entities and pick
	-- one of them to use as texture
	local texture = "mcl_particles_smoke.png" --fallback texture
	local most = 0
	for name, stack in pairs(drops) do
		local count = stack:get_count()
		if count > most then
			most = count
			local def = core.registered_nodes[name]
			if def and def.tiles and def.tiles[1] then
				texture = def.tiles[1]
			end
		end
	end

	core.add_particlespawner({
		amount = 32,
		time = 0.1,
		minpos = vector.subtract(pos, radius / 2),
		maxpos = vector.add(pos, radius / 2),
		minvel = vector.new(-3, 0, -3),
		maxvel = vector.new(3, 5, 3),
		minacc = vector.new(0, -10, 0),
		minexptime = 0.8,
		maxexptime = 2.0,
		minsize = radius * 0.66,
		maxsize = radius * 2,
		texture = texture,
		collisiondetection = true,
	})
end]]

function TNT:on_step(dtime, _)
	local pos = self.object:get_pos()
	self:check_water_flow(pos)
	mcl_tnt.smoke_step(pos)
	self.timer = self.timer + dtime
	self.blinktimer = self.blinktimer + dtime
	if self.blinktimer > mcl_tnt.BLINKTIMER then
		self.blinktimer = self.blinktimer - mcl_tnt.BLINKTIMER
		if self.blinkstatus then
			self.object:set_texture_mod("")
		else
			self.object:set_texture_mod("^mcl_tnt_blink.png")
		end
		self.blinkstatus = not self.blinkstatus
	end
	if self.timer > mcl_tnt.BOOMTIMER then
		mcl_explosions.explode(self.object:get_pos(), 4, {}, self.object)
		self.object:remove()
	end
end

core.register_entity("mcl_tnt:tnt", TNT)


core.register_craft({
	output = "mcl_tnt:tnt",
	recipe = {
		{ "mcl_mobitems:gunpowder", "group:sand", "mcl_mobitems:gunpowder" },
		{ "group:sand", "mcl_mobitems:gunpowder", "group:sand" },
		{ "mcl_mobitems:gunpowder", "group:sand", "mcl_mobitems:gunpowder" }
	},
})

doc.sub.identifier.register_object("mcl_tnt:tnt", "nodes", "mcl_tnt:tnt")
