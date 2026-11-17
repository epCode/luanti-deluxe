-- Minecraft's smoke particles (smoke, large_smoke, poof): the generic_7 ..
-- generic_0 sprites of mcl_particles_smoke_anim.png played once over the
-- particle's life, with a random grey per particle.

mcl_util.smoke_animation = {
	type = "vertical_frames",
	aspect_w = 8,
	aspect_h = 8,
	length = -1,
}

-- Four greys evenly covering lo .. hi (MC picks rCol = gCol = bCol at random)
local function greys(lo, hi)
	local t = {}
	for i = 0, 3 do
		local c = math.floor((lo + (hi - lo) * (i + 0.5) / 4) * 255 + 0.5)
		t[#t + 1] = string.format("mcl_particles_smoke_anim.png^[multiply:#%02x%02x%02x", c, c, c)
	end
	return t
end

-- SmokeParticle: random * 0.3
mcl_util.smoke_textures = greys(0, 0.3)
-- ExplodeParticle (poof): random * 0.3 + 0.7
mcl_util.poof_textures = greys(0.7, 1)

function mcl_util.random_smoke_texture(textures)
	return textures[math.random(#textures)]
end
