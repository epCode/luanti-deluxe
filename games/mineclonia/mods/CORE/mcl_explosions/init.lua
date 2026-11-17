--[[
Explosion API mod for Minetest (adapted to Mineclonia)

This mod is based on the Minetest explosion API mod, but has been changed
to have the same explosion mechanics as Minecraft and work with Mineclonia.
The computation-intensive parts of the mod has been optimized to allow for
larger explosions and faster world updating.

This mod was created by Elias Astrom <ryvnf@riseup.net> and is released
under the LGPLv2.1 license.
--]]

mcl_explosions = {}


-- Saved sphere explosion shapes for various radiuses
local sphere_shapes = {}

-- Saved node definitions in table using cid-keys for faster look-up.
local node_blastres = {}
local node_on_blast = {}
local node_walkable = {}
local node_has_after_dig_node = {}

-- The step length for the rays (Minecraft uses 0.3)
local STEP_LENGTH = 0.3

-- How many rays to compute entity exposure to explosion
local N_EXPOSURE_RAYS = 16

-- Nodes having a blast resistance of this value or higher are treated as
-- indestructible
local INDESTRUCT_BLASTRES = 1000000

core.register_on_mods_loaded(function()
	-- Store blast resistance values by content ids to improve performance.
	for name, def in pairs(core.registered_nodes) do
		local id = core.get_content_id(name)
		node_blastres[id] = def._mcl_blast_resistance
			or def._mcl_hardness or 0
		node_on_blast[id] = def.on_blast
		node_walkable[id] = def.walkable
		node_has_after_dig_node[id] = def.after_dig_node
	end
end)

-- Compute the rays which make up a sphere with radius.	Returns a list of rays
-- which can be used to trace explosions. This function is not efficient
-- (especially for larger radiuses), so the generated rays for various radiuses
-- should be cached and reused.
--
-- Should be possible to improve by using a midpoint circle algorithm multiple
-- times to create the sphere, currently uses more of a brute-force approach.
local function compute_sphere_rays(radius)
	local rays = {}
	local sphere = {}

	local function add_ray(pos)
		sphere[core.hash_node_position(pos)] = pos
	end

	for y = -radius, radius do
		for z = -radius, radius do
			for x = -radius, 0 do
				local d = x * x + y * y + z * z
				if d <= radius * radius then
					add_ray(vector.new(x, y, z))
					add_ray(vector.new(-x, y, z))
					break
				end
			end
		end
	end

	for x = -radius, radius do
		for z = -radius, radius do
			for y = -radius, 0 do
				local d = x * x + y * y + z * z
				if d <= radius * radius then
					add_ray(vector.new(x, y, z))
					add_ray(vector.new(x, -y, z))
					break
				end
			end
		end
	end

	for x = -radius, radius do
		for y = -radius, radius do
			for z = -radius, 0 do
				local d = x * x + y * y + z * z
				if d <= radius * radius then
					add_ray(vector.new(x, y, z))
					add_ray(vector.new(x, y, -z))
					break
				end
			end
		end
	end

	for _, pos in pairs(sphere) do
		rays[#rays + 1] = vector.normalize(pos)
	end

	return rays
end

-- HugeExplosionParticle: explosion.png (4x4 frames) played once over 6-9
-- ticks, fullbright, grey rand * 0.6 + 0.4
local EXPLOSION_ANIMATION = {
	type = "sheet_2d",
	frames_w = 4,
	frames_h = 4,
	frame_length = -1,
}
local EXPLOSION_TEXTURES = {
	"mcl_particles_explosion.png^[multiply:#787878",
	"mcl_particles_explosion.png^[multiply:#9e9e9e",
	"mcl_particles_explosion.png^[multiply:#c5c5c5",
	"mcl_particles_explosion.png^[multiply:#ececec",
}

-- Spawns `amount` explosion particles over `time` seconds, up to `spread`
-- nodes from pos on each axis. `size` is a particle size or range (MC quad
-- size 2 * (1 - xa * 0.5), so 40 for xa = 0 down to 20 for xa = 1).
local function explosion_particles(pos, amount, time, spread, size)
	core.add_particlespawner({
		amount = amount,
		time = time,
		pos = {min = vector.offset(pos, -spread, -spread, -spread),
			max = vector.offset(pos, spread, spread, spread)},
		exptime = {min = 0.3, max = 0.45},
		size = size,
		glow = 15,
		texpool = EXPLOSION_TEXTURES,
		animation = EXPLOSION_ANIMATION,
	})
end

-- ClientExplosionTracker: poof and smoke in the air of the blast sphere, at
-- cbrt(random) * radius from the centre (poof at half that distance), moving
-- outwards at 0.5 / (d / radius + 0.1) * rand * rand + 0.3 blocks per tick.
-- One spawner per shell of the sphere, with particle counts by shell volume
-- (half poof, half smoke). Speed comes from the shell's middle distance; the
-- innermost shell starts a little off the centre to keep it finite.
local SHELLS = {0, 0.5, 0.7, 0.85, 1}

local function block_particles(pos, radius, count)
	for i = 1, #SHELLS - 1 do
		local a, b = SHELLS[i], SHELLS[i + 1]
		local n = math.floor(count * (b ^ 3 - a ^ 3) / 2 + 0.5)
		a = math.max(a, 0.15)
		local u = (a + b) / 2
		local d = u * radius
		local speed_min = 0.3 * 20
		local speed_max = (0.5 / (u + 0.1) + 0.3) * 20
		if n > 0 then
			-- SmokeParticle: friction 0.96, gravity -0.1, 8 / (rand * 0.8 + 0.2) ticks
			core.add_particlespawner({
				amount = n,
				time = 0.05,
				pos = pos,
				radius = {min = a * radius, max = b * radius},
				attract = {
					kind = "point",
					origin = pos,
					strength = {min = -speed_min / d, max = -speed_max / d, bias = 2},
					die_on_contact = false,
				},
				acc = vector.new(0, 1.6, 0),
				drag = vector.new(0.82, 0.82, 0.82),
				exptime = {min = 0.4, max = 2, bias = 1},
				size = {min = 1.5, max = 3},
				collisiondetection = true,
				texpool = mcl_util.smoke_textures,
				animation = mcl_util.smoke_animation,
			})
			-- ExplodeParticle (poof): friction 0.9, gravity -0.1,
			-- 16 / (rand * 0.8 + 0.2) + 2 ticks, 0.1 * (rand * rand * 6 + 1) quad
			core.add_particlespawner({
				amount = n,
				time = 0.05,
				pos = pos,
				radius = {min = a * radius / 2, max = b * radius / 2},
				attract = {
					kind = "point",
					origin = pos,
					strength = {min = -speed_min / (d / 2), max = -speed_max / (d / 2), bias = 2},
					die_on_contact = false,
				},
				acc = vector.new(0, 1.6, 0),
				drag = vector.new(2.1, 2.1, 2.1),
				exptime = {min = 0.9, max = 4.1, bias = 1},
				size = {min = 2, max = 14, bias = 2},
				collisiondetection = true,
				texpool = mcl_util.poof_textures,
				animation = mcl_util.smoke_animation,
			})
		end
	end
end

-- Add particles from explosion, like Minecraft 26.3: one explosion particle
-- for small explosions, else an emitter that spawns 6 of them per tick for 8
-- ticks within 4 blocks, plus poof and smoke throughout the blast.
--
-- Parameters:
-- pos - The position of the explosion
-- radius - The radius (power) of the explosion
-- small - Spawn a single explosion particle (MC: radius < 2 or the explosion
--         does not affect blocks)
-- block_count - Number of positions the blast reaches; spawns
--               min(block_count, 512) poof and smoke particles (default: none)
local function add_particles(pos, radius, small, block_count)
	if small then
		explosion_particles(pos, 1, 0.05, 0, 20)
	else
		-- quad size 2 * (1 - age / 8 * 0.5)
		explosion_particles(pos, 48, 0.4, 2.8, {min = 22.5, max = 40})
	end
	if block_count and block_count > 0 then
		block_particles(pos, radius, math.min(block_count, 512))
	end
end
mcl_explosions.add_particles = add_particles
mcl_explosions.explosion_particles = explosion_particles

-- Traces the rays of an explosion, and updates the environment.
--
-- Parameters:
-- pos - Where the rays in the explosion should start from
-- strength - The strength of each ray
-- raydirs - The directions for each ray
-- radius - The maximum distance each ray will go
-- info - Table containing information about explosion
-- direct - direct source object of the damage (optional)
-- source - indirect source object of the damage (optional)
--
-- Values in info:
-- drop_chance - The chance that destroyed nodes will drop their items
-- fire - If true, 1/3 nodes become fire
-- griefing - If true, the explosion will destroy nodes (default: true)
-- max_blast_resistance - The explosion will treat all non-indestructible nodes
--                        as having a blast resistance of no more than this
--                        value
-- grief_protected - If true, the explosion will also destroy nodes which have
--                   been protected
--
-- damage_type - Overrides the mcl_damage type used for entity damage
--               (default: "explosion")
--
-- Note that this function has been optimized, it contains code which has been
-- inlined to avoid function calls and unnecessary table creation. This was
-- measured to give a significant performance increase.
local function trace_explode(pos, strength, raydirs, radius, info, direct, source)
	local vm = core.get_voxel_manip()

	local emin, emax = vm:read_from_map(vector.subtract(pos, radius),
		vector.add(pos, radius))
	local emin_x = emin.x
	local emin_y = emin.y
	local emin_z = emin.z

	local ystride = (emax.x - emin_x + 1)
	local zstride = ystride * (emax.y - emin_y + 1)

	--[[local area = VoxelArea:new {
		MinEdge = emin,
		MaxEdge = emax
	}]]
	local data = vm:get_data()
	local destroy = {}
	-- Positions the rays reach, air included (ServerExplosion's toBlow)
	local reached = {}
	local reached_count = 0

	local drop_chance = info.drop_chance
	local fire = info.fire
	local max_blast_resistance = info.max_blast_resistance
	local grief_protected = info.grief_protected

	-- Trace rays for environment destruction
	if info.griefing and core.settings:get_bool("mcl_explosions_griefing", true) then
		for i = 1, #raydirs do
			local rpos_x = pos.x
			local rpos_y = pos.y
			local rpos_z = pos.z
			local rdir_x = raydirs[i].x
			local rdir_y = raydirs[i].y
			local rdir_z = raydirs[i].z
			local rstr = (0.7 + math.random() * 0.6) * strength

			for _ = 0, math.ceil(radius * (1.0 / STEP_LENGTH)) do
				local npos_x = math.floor(rpos_x + 0.5)
				local npos_y = math.floor(rpos_y + 0.5)
				local npos_z = math.floor(rpos_z + 0.5)
				local npos = { x = npos_x, y = npos_y, z = npos_z }
				local idx = (npos_z - emin_z) * zstride + (npos_y - emin_y) * ystride +
					npos_x - emin_x + 1

				local cid = data[idx]
				local br = node_blastres[cid] or INDESTRUCT_BLASTRES
				if br < INDESTRUCT_BLASTRES and br > max_blast_resistance then
					br = max_blast_resistance
				end

				local hash = core.hash_node_position(npos)

				rpos_x = rpos_x + STEP_LENGTH * rdir_x
				rpos_y = rpos_y + STEP_LENGTH * rdir_y
				rpos_z = rpos_z + STEP_LENGTH * rdir_z

				rstr = rstr - 0.75 * STEP_LENGTH - (br + 0.3) * STEP_LENGTH

				if rstr <= 0 then
					break
				end

				if not reached[hash] then
					reached[hash] = true
					reached_count = reached_count + 1
				end

				if cid ~= core.CONTENT_AIR then
					if not core.is_protected(npos, "") or grief_protected then
						destroy[hash] = idx
					end
				end
			end
		end
	end

	-- Entities in radius of explosion
	local punch_radius = 2 * strength

	-- Trace rays for entity damage
	for obj in core.objects_inside_radius(pos, punch_radius) do
		local ent = obj:get_luaentity()
		local immortal = tonumber(obj:get_armor_groups().immortal) or 0

		-- Ignore immortal entities to lower lag
		if obj:get_hp() > 0 and ((ent and ent.is_mob) or immortal == 0) or obj:is_player() or ent.tnt_knockback
		-- It doesn't make sense to damage the direct source.
			and obj ~= direct then
			local opos = obj:get_pos()
			local collisionbox = obj:get_properties().collisionbox

			if collisionbox then
				-- Create rays from random points in the collision box
				local x1 = collisionbox[1]
				local y1 = collisionbox[2]
				local z1 = collisionbox[3]
				local x2 = collisionbox[4]
				local y2 = collisionbox[5]
				local z2 = collisionbox[6]
				local x_len = math.abs(x2 - x1)
				local y_len = math.abs(y2 - y1)
				local z_len = math.abs(z2 - z1)

				-- Move object position to the center of its bounding box
				opos.x = opos.x + 0.5 * (x1 + x2)
				opos.y = opos.y + 0.5 * (y1 + y2)
				opos.z = opos.z + 0.5 * (z1 + z2)

				-- Count number of rays from collision box which are unobstructed
				local count = N_EXPOSURE_RAYS

				for _ = 1, N_EXPOSURE_RAYS do
					local rpos_x = opos.x + math.random() * x_len - x_len / 2
					local rpos_y = opos.y + math.random() * y_len - y_len / 2
					local rpos_z = opos.z + math.random() * z_len - z_len / 2
					local rdir_x = pos.x - rpos_x
					local rdir_y = pos.y - rpos_y
					local rdir_z = pos.z - rpos_z
					local rdir_len = math.hypot(rdir_x, math.hypot(rdir_y, rdir_z))
					rdir_x = rdir_x / rdir_len
					rdir_y = rdir_y / rdir_len
					rdir_z = rdir_z / rdir_len

					for _ = 0, rdir_len / STEP_LENGTH do
						rpos_x = rpos_x + rdir_x * STEP_LENGTH
						rpos_y = rpos_y + rdir_y * STEP_LENGTH
						rpos_z = rpos_z + rdir_z * STEP_LENGTH
						local npos_x = math.floor(rpos_x + 0.5)
						local npos_y = math.floor(rpos_y + 0.5)
						local npos_z = math.floor(rpos_z + 0.5)
						local idx = (npos_z - emin_z) * zstride + (npos_y - emin_y) * ystride +
							npos_x - emin_x + 1


						local cid = data[idx]
						local walkable = node_walkable[cid]

						if walkable then
							count = count - 1
							break
						end
					end
				end

				-- Punch entity with damage depending on explosion exposure and
				-- distance to explosion
				local exposure = count / N_EXPOSURE_RAYS
				local punch_vec = vector.subtract(opos, pos)
				local punch_dir = vector.normalize(punch_vec)
				local impact = (1 - vector.length(punch_vec) / punch_radius) * exposure
				if impact < 0 then
					impact = 0
				end
				local damage = math.floor((impact * impact + impact) * 7 * strength + 1)

				mcl_util.deal_damage(obj, damage, { type = info.damage_type or "explosion", direct = direct, source = source })

				if obj:is_player() or ent.tnt_knockback then
					obj:add_velocity(vector.multiply(punch_dir, impact * 20))
				end
			end
		end

		-- Punch End Crystals to make them explode
		if ent and ent.name == "mcl_end:crystal" then
			-- Trigger end crystals.
			ent.object:punch (direct, 1.0, {
				full_punch_interval = 1.0,
				damage_groups = {fleshy = 1},
			}, nil, nil)
		end
	end

	local airs, fires = {}, {}

	-- Remove destroyed blocks and drop items
	for hash, idx in pairs(destroy) do
		local do_drop = math.random() <= drop_chance
		local cid = data[idx]
		local on_blast = node_on_blast[cid]
		local call_dig_node = node_has_after_dig_node[cid]
		local remove = true
		local npos = core.get_position_from_hash(hash)

		if on_blast then
			local npos = core.get_position_from_hash(hash)
			on_blast(npos, 1.0, do_drop)
			remove = false
		elseif call_dig_node then
			core.dig_node(npos)
		elseif do_drop then
			local name = core.get_name_from_content_id(cid)
			local drop = core.get_node_drops(name, "")

			for _, item in ipairs(drop) do
				if type(item) ~= "string" then
					item = item:get_name() .. item:get_count()
				end
				core.add_item(npos, item)
			end
		end
		if remove then
			if fire and math.random(1, 3) == 1 then
				table.insert(fires, npos)
			else
				table.insert(airs, npos)
			end
		end
	end
	-- We use core.bulk_set_node instead of LVM because we want to have on_destruct and
	-- on_construct being called
	if #airs > 0 then
		core.bulk_set_node(airs, { name = "air" })
	end
	if #fires > 0 then
		core.bulk_set_node(fires, { name = "mcl_fire:fire" })
	end
	-- Update falling nodes
	for a = 1, #airs do
		local p = airs[a]
		core.check_for_falling(vector.offset(p, 0, 1, 0))
	end
	for f = 1, #fires do
		local p = fires[f]
		core.check_for_falling(vector.offset(p, 0, 1, 0))
	end

	-- Log explosion
	core.log("action", "Explosion at " .. core.pos_to_string(pos) .. " with strength " .. strength .. " and radius " ..
		radius)

	return reached_count
end

-- Create an explosion with strength at pos.
--
-- Parameters:
-- pos - The position where the explosion originates from
-- strength - The blast strength of the explosion (a TNT explosion uses 4)
-- info - Table containing information about explosion
-- direct - direct source object of the damage (optional)
-- source - indirect source object of the damage (optional)
--
-- Values in info:
-- drop_chance - If specified becomes the drop chance of all nodes in the
--               explosion (default: 1.0 / strength)
-- max_blast_resistance - If specified the explosion will treat all
--                        non-indestructible nodes as having a blast resistance
--                        of no more than this value
-- sound - If true, the explosion will play a sound (default: true)
-- particles - If true, the explosion will create particles (default: true)
-- fire - If true, 1/3 nodes become fire (default: false)
-- griefing - If true, the explosion will destroy nodes (default: true)
-- grief_protected - If true, the explosion will also destroy nodes which have
--                   been protected (default: false)
-- damage_type - Overrides the mcl_damage type used for entity damage
--               (default: "explosion")
function mcl_explosions.explode(pos, strength, info, direct, source)
	if info == nil then
		info = {}
	end

	-- The maximum blast radius (in the air)
	local radius = math.ceil(1.3 * strength / (0.3 * 0.75) * 0.3)

	if not sphere_shapes[radius] then
		sphere_shapes[radius] = compute_sphere_rays(radius)
	end
	local shape = sphere_shapes[radius]

	-- Default values
	if info.drop_chance == nil then info.drop_chance = 1 / strength end
	if info.particles == nil then info.particles = true end
	if info.sound == nil then info.sound = true end
	if info.fire == nil then info.fire = false end
	if info.griefing == nil then info.griefing = true end
	if info.grief_protected == nil then info.grief_protected = false end
	if info.max_blast_resistance == nil then
		info.max_blast_resistance = INDESTRUCT_BLASTRES
	end

	-- Dont do drops in creative mode
	if core.is_creative_enabled("") then
		info.drop_chance = 0
	end

	-- ServerExplosion.explode: at the center, with the exploding
	-- entity (TNT, creeper, fireball...) as source
	if mcl_gameevent then
		mcl_gameevent.emit("explode", pos, {
			source = type(direct) == "userdata" and direct:get_pos() and direct or nil,
		})
	end

	local block_count = trace_explode(pos, strength, shape, radius, info, direct, source)

	if info.particles then
		local griefing = info.griefing and core.settings:get_bool("mcl_explosions_griefing", true)
		if not griefing then
			-- No rays were traced: the positions within reach in the air
			block_count = math.floor(4 / 3 * math.pi * (0.95 * strength) ^ 3)
		end
		add_particles(pos, strength, strength < 2 or not griefing, block_count)
	end
	if info.sound then
		core.sound_play("tnt_explode", {
			pos = pos, gain = 1.0,
			max_hear_distance = strength * 16
		}, true)
	end
end
