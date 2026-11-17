// The screen effect of standing in a Nether portal (Java Edition 26.3) as a
// post-processing pass: GameRenderer.renderLevel warps the projection and
// Gui.renderPortalOverlay draws the portal texture over the screen, both by
// the player's portalEffectIntensity.
uniform sampler2D texture0;
// mcl_portals_portal.png: vertical animation frames
uniform sampler2D texture2;
uniform mat4 mViewProj;
uniform float elapsedTime;
// LocalPlayer.portalEffectIntensity
uniform float portalIntensity;
uniform float portalFrames;
uniform float portalFrameSize;
uniform float portalAnimLength;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

// Rotates v by angle around the unit vector axis
vec3 rotate(vec3 v, vec3 axis, float angle)
{
	float c = cos(angle);
	return v * c + cross(axis, v) * sin(angle) + axis * dot(axis, v) * (1.0 - c);
}

void main(void)
{
	vec2 uv = varTexCoord.st;
	float g = portalIntensity;

	// The projection gets rotate(k, axis).scale(1 / j, 1, 1).rotate(-k, axis)
	// in eye space (x right, y up, looking along -z). The warp is linear, so
	// each pixel's view direction maps through its inverse to the direction
	// it shows in the unwarped image, whatever the depth.
	float j = 5.0 / (g * g + 5.0) - g * 0.04;
	j *= j;
	// confusionAnimationTick * 20 degrees, 20 ticks per second
	float k = elapsedTime * 400.0 * (3.14159265 / 180.0);
	const vec3 axis = vec3(0.0, 0.70710678, 0.70710678);
	// Focal lengths: projection rows 0 and 1 relative to row 3 (the view direction)
	vec2 focal = vec2(
			length(vec3(mViewProj[0][0], mViewProj[1][0], mViewProj[2][0])),
			length(vec3(mViewProj[0][1], mViewProj[1][1], mViewProj[2][1])))
		/ length(vec3(mViewProj[0][3], mViewProj[1][3], mViewProj[2][3]));
	vec3 dir = vec3((uv * 2.0 - 1.0) / focal, -1.0);
	dir = rotate(dir, axis, -k);
	dir.x *= j;
	dir = rotate(dir, axis, k);
	vec2 src = dir.xy / max(-dir.z, 1.0e-3) * focal * 0.5 + 0.5;
	// Minecraft renders the warped world; here the edges of the image mirror
	src = 1.0 - abs(1.0 - mod(src, 2.0));
	vec4 color = texture2D(texture0, src);

	// Gui.renderPortalOverlay: the sprite stretched over the screen
	float alpha = g;
	if (alpha < 1.0) {
		alpha *= alpha;
		alpha *= alpha;
		alpha = alpha * 0.8 + 0.2;
	}
	float frame = floor(fract(elapsedTime / portalAnimLength) * portalFrames);
	// Texel centers, so that it stays pixelated
	vec2 texel = (floor(vec2(uv.x, 1.0 - uv.y) * portalFrameSize) + 0.5) / portalFrameSize;
	vec4 portal = texture2D(texture2, vec2(texel.x, (frame + texel.y) / portalFrames));
	gl_FragColor = vec4(mix(color.rgb, portal.rgb, portal.a * alpha), color.a);
}
