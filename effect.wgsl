// Clouds Background (WebGPU WGSL)
%%FRAGMENTINPUT_STRUCT%%
%%FRAGMENTOUTPUT_STRUCT%%
%%C3PARAMS_STRUCT%%
%%C3_UTILITY_FUNCTIONS%%

struct ShaderParams {
    opacity: f32,
    density: f32,
    cloudScale: f32,
    speedX: f32,
    speedY: f32,
    drift: f32,
    bob: f32,
    contrast: f32,
    softness: f32,
    skyTint: f32,
    mask: f32,
    seed: f32,
    skyTop: vec3<f32>,
    _pad0: f32,
    skyBottom: vec3<f32>,
    cloudType: f32,
    horizon: f32,
    horizonY: f32,
    stored: f32,
    scrollX: f32,
    scrollY: f32,
    cloudRed: f32,
    cloudGreen: f32,
    cloudBlue: f32
};

%%SAMPLERFRONT_BINDING%% var samplerFront: sampler;
%%TEXTUREFRONT_BINDING%% var textureFront: texture_2d<f32>;
%%SAMPLERBACK_BINDING%% var samplerBack: sampler;
%%TEXTUREBACK_BINDING%% var textureBack: texture_2d<f32>;
%%SHADERPARAMS_BINDING%% var<uniform> shaderParams: ShaderParams;

// Matches the GLSL `mat2 m = mat2(1.6, 1.2, -1.2, 1.6)` multiply. GLSL builds
// that matrix column by column, so writing the product out by hand here keeps
// the WebGPU cloud field identical to the WebGL one.
fn rot(p: vec2<f32>) -> vec2<f32> {
    return vec2<f32>(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y);
}

// Lattice hash. The usual fract(sin(dot(p, k)) * 43758.5453) needs sin() to stay
// accurate for arguments in the millions - this field reaches 1e5 immediately and
// 1e7 after an hour of wind - and drivers range-reduce sin() very differently
// there. Some collapse it to a handful of values, which turns the cloud field
// into a static repeating pattern with no structure.
//
// This permutation hash uses only exact float arithmetic instead. Every
// intermediate stays under 2^24, the largest being (2*289*34 + 1) * 2*289 =
// 1.14e7, so it is bit-identical on every GPU and driver. cos/sin only ever see
// arguments in [0, 2pi). The cost is that the field repeats every 289 lattice
// cells - about 150,000 layout px at the default Scale, far past what is visible.
fn mod289f(x: f32) -> f32 { return x - floor(x * (1.0 / 289.0)) * 289.0; }
fn mod289v(x: vec2<f32>) -> vec2<f32> { return x - floor(x * (1.0 / 289.0)) * 289.0; }
fn permute(x: f32) -> f32 { return mod289f(((x * 34.0) + 1.0) * x); }

fn hash2(p: vec2<f32>) -> vec2<f32> {
    let pi = mod289v(p);
    let h = permute(permute(pi.x) + pi.y);
    let a = h * (6.283185307179586 / 289.0);
    // 0.8165 is the RMS length of the old square-distributed gradient, so the
    // noise keeps the amplitude every cloud type is tuned against.
    return vec2<f32>(cos(a), sin(a)) * 0.8165;
}

fn noise(p: vec2<f32>) -> f32 {
    let K1 = 0.366025404;
    let K2 = 0.211324865;
    let i = floor(p + (p.x + p.y) * K1);
    let a = p - i + (i.x + i.y) * K2;
    let o = select(vec2<f32>(0.0, 1.0), vec2<f32>(1.0, 0.0), a.x > a.y);
    let b = a - o + K2;
    let c = a - 1.0 + 2.0 * K2;
    let h = max(vec3<f32>(0.5) - vec3<f32>(dot(a, a), dot(b, b), dot(c, c)), vec3<f32>(0.0));
    let h4 = h * h * h * h;
    let n = h4 * vec3<f32>(dot(a, hash2(i)), dot(b, hash2(i + o)), dot(c, hash2(i + vec2<f32>(1.0))));
    return dot(n, vec3<f32>(70.0));
}

fn fbm(p0: vec2<f32>) -> f32 {
    var p = p0;
    var total = 0.0;
    var amp = 0.1;
    for (var i: i32 = 0; i < 6; i = i + 1) {
        total = total + noise(p) * amp;
        p = rot(p);
        amp = amp * 0.45;
    }
    return total;
}

fn ridged(uv0: vec2<f32>, t: f32) -> f32 {
    var uv = uv0;
    var r = 0.0;
    var w = 0.8;
    for (var i: i32 = 0; i < 7; i = i + 1) {
        r = r + abs(w * noise(uv));
        uv = rot(uv) + vec2<f32>(t, 0.0);
        w = w * 0.72;
    }
    return r;
}

// --- Stored noise -------------------------------------------------------------------
// The clouds of "Stored noise": the object draws clouds-noise.png, and four reads of it
// take the place of the 19 to 32 noise evaluations per pixel below.
//
// The effect has to be on a Tiled Background that shows the image at 100 % and covers
// the view. Construct draws the object first and hands the effect the result, so the
// noise is not read from the image but from where the object has put it: one whole tile
// in the middle of the object. There a read on the seam has the neighbouring tile next to
// it, and the edges of the object may hang over the edges of the screen. The two
// rectangles say where that is, whichever way up the renderer keeps its surfaces.
//
// The object itself is not shown and neither is the background touched: what comes out
// is cloud alone, premultiplied, for the ordinary blend to put over whatever is there.
//
//   noise red    puffs: round heads that touch, smaller heads on them
//   noise green  field: slow, where there is cloud at all, and what bends the rest
//   noise blue   fibres: fine soft creases, for edges and wisps
const NOISE_SIZE : f32 = 1024.0;    // width and height of clouds-noise.png

fn storedNoise(p : vec2<f32>) -> vec4<f32> {
	let size = max(abs(c3Params.layoutEnd - c3Params.layoutStart), vec2<f32>(1.0));
	let inset = (size - NOISE_SIZE) * 0.5;
	let at = (inset + fract(p - inset / NOISE_SIZE) * NOISE_SIZE) / size;
	return textureSample(textureFront, samplerFront, c3Params.srcOriginStart + at * (c3Params.srcOriginEnd - c3Params.srcOriginStart));
}

fn storedClouds(n : vec2<f32>) -> vec4<f32> {
	let size = max(abs(c3Params.layoutEnd - c3Params.layoutStart), vec2<f32>(1.0));
	let density = clamp(shaderParams.density, 0.0, 1.0);
	let contrast = clamp(shaderParams.contrast, 0.0, 1.0);
	let softness = clamp(shaderParams.softness, 0.0, 1.0);
	let kind = floor(clamp(shaderParams.cloudType, 0.0, 3.0) + 0.5);

	// Horizon. The clouds are a flat deck seen from below: the nearer a row is to the
	// horizon line, the further along the deck it looks, up to six times as far.
	let horizon = clamp(shaderParams.horizon, 0.0, 1.0);
	let low = clamp(n.y / max(clamp(shaderParams.horizonY, 0.0, 1.0), 0.05), 0.0, 1.0);
	let far = 1.0 / (1.0 - 0.84 * horizon * low);

	// Position on the deck in layout pixels, then in units of a cloud.
	let time = c3Params.seconds;
	let layoutMid = vec2<f32>((c3Params.layoutStart.x + c3Params.layoutEnd.x) * 0.5, min(c3Params.layoutStart.y, c3Params.layoutEnd.y));
	let deck = (layoutMid + vec2<f32>(shaderParams.scrollX, shaderParams.scrollY))
		+ vec2<f32>((n.x - 0.5) * far, n.y * far) * size
		+ vec2<f32>(shaderParams.speedX, shaderParams.speedY) * time;
	let p = deck * max(shaderParams.cloudScale, 0.01) * 0.001
		+ vec2<f32>(0.7549, 0.5698) * shaderParams.seed;
	let change = time * mix(0.0004, 0.004, clamp(shaderParams.drift, 0.0, 1.0));

	// How each kind of cloud reads the noise: the stretch of its field, its puffs and its
	// fibres, and how far the slow noise bends them.
	var fieldScale = vec2<f32>(0.24, 0.38);
	var puffScale = vec2<f32>(0.62, 0.92);
	var fibreScale = vec2<f32>(1.70, 2.10);
	var bend = 0.10;
	if (kind == 1.0) {
		fieldScale = vec2<f32>(0.10, 0.62);
		puffScale = vec2<f32>(0.16, 1.05);
		fibreScale = vec2<f32>(0.34, 1.90);
		bend = 0.06;
	} else if (kind == 2.0) {
		fieldScale = vec2<f32>(0.17, 0.60);
		puffScale = vec2<f32>(0.30, 1.60);
		fibreScale = vec2<f32>(0.26, 2.40);
		bend = 0.22;
	} else if (kind == 3.0) {
		fieldScale = vec2<f32>(0.15, 0.13);
		puffScale = vec2<f32>(0.38, 0.46);
		fibreScale = vec2<f32>(1.15, 1.30);
		bend = 0.08;
	}

	// All the noise there is: the field, the puffs, the fibres, and the puffs again a
	// little nearer the light. The layers slide past each other, which is what makes the
	// clouds change shape.
	let field = storedNoise(p * fieldScale + vec2<f32>(change, 0.0)).g;
	let shift = vec2<f32>(field - 0.5, 0.5 - field) * bend;
	let puffAt = p * puffScale + shift + vec2<f32>(-change * 1.7, change * 0.6);
	let puff = storedNoise(puffAt).rgb;
	let fibre = storedNoise(p * fibreScale + shift * 2.0 + vec2<f32>(change * 3.1, -change)).b;
	let above = storedNoise(puffAt - vec2<f32>(0.010, 0.028) * puffScale).r;

	let sky = mix(shaderParams.skyTop, shaderParams.skyBottom, clamp(n.y, 0.0, 1.0));
	let lit = vec3<f32>(shaderParams.cloudRed, shaderParams.cloudGreen, shaderParams.cloudBlue);
	var tint = clamp(shaderParams.skyTint, 0.0, 1.0);
	var cover = 0.0;
	var light = 1.0;
	var dark = 0.42;

	if (kind == 0.0) {
		// Cumulus: heads of puff wherever the field is high enough, frayed by the fibres.
		let body = field * 0.62 + puff.r * 0.46 - fibre * 0.10 - mix(0.80, 0.42, density);
		cover = smoothstep(0.0, mix(0.10, 0.34, softness), body);
		// Bright where the puff falls away towards the light, darker in the deep of it.
		light = 0.70 + (puff.r - above) * mix(0.8, 2.6, contrast) - smoothstep(0.05, 0.42, body) * 0.26 + (fibre - 0.5) * 0.10;
	} else if (kind == 1.0) {
		// Altostratus: a closed sheet. Density is how little light it lets through.
		let bands = (field - 0.5) * 0.75 + (puff.g - 0.5) * 0.45 + (fibre - 0.5) * 0.22;
		cover = clamp(mix(0.42, 0.96, density) + bands * mix(0.35, 0.9, contrast) * mix(1.25, 0.75, softness), 0.0, 1.0);
		light = 0.56 + bands * 0.55;
		tint = tint * 0.6;
	} else if (kind == 2.0) {
		// Cirrus: combed fibres in loose patches, thinning out downwards.
		let patches = smoothstep(mix(0.72, 0.38, density), mix(1.02, 0.92, density), field * 0.72 + puff.g * 0.34);
		let strands = smoothstep(mix(0.45, 0.20, softness), 1.0, fibre * 0.72 + puff.b * 0.34);
		cover = patches * mix(0.25, 1.0, strands) * mix(0.75, 1.0, contrast) * mix(1.0, 0.6, low);
		light = 0.92 + strands * 0.12;
		tint = tint * 0.7;
	} else {
		// Cumulonimbus: a towering mass, spread out at the top, dark and flat below.
		let up = 1.0 - clamp(n.y, 0.0, 1.0);
		let anvil = smoothstep(0.62, 1.0, up) * 0.16;
		let body = field * 0.70 + puff.r * 0.40 - fibre * 0.08 + anvil - mix(0.70, 0.26, density);
		cover = smoothstep(0.0, mix(0.10, 0.30, softness), body);
		let deep = smoothstep(0.04, 0.50, body);
		light = 0.62 + (puff.r - above) * mix(1.0, 3.0, contrast) + 0.26 * up - 0.72 * deep;
		dark = 0.30;
		tint = tint * 0.8;
	}

	// Shaded cloud is the sky's own colour gone grey; lit cloud is the cloud colour.
	let shade = mix(lit * dark, sky * (dark + 0.30), 0.5);
	var colour = mix(shade, lit, clamp(light, 0.0, 1.0));
	colour = mix(colour, colour * (sky + vec3<f32>(0.35)), tint * 0.55);

	// Distance washes cloud out into the sky it stands in front of.
	let haze = horizon * smoothstep(0.25, 1.0, low);
	colour = mix(colour, sky, haze * 0.55);
	let alpha = clamp(cover * shaderParams.opacity * (1.0 - haze * 0.45), 0.0, 1.0);

	return vec4<f32>(clamp(colour, vec3<f32>(0.0), vec3<f32>(1.0)) * alpha, alpha);
}
// --- end of stored noise -------------------------------------------------------------

@fragment
fn main(input: FragmentInput) -> FragmentOutput {
    // A game saved with version 1.3 has no value here, and Construct then hands WebGL a
    // NaN. As a whole number that is never 1, so such a save keeps the clouds it had.
    if (i32(shaderParams.stored) == 1) {
        var clouds: FragmentOutput;
        clouds.color = storedClouds(c3_srcOriginToNorm(input.fragUV));
        return clouds;
    }

    let front = textureSample(textureFront, samplerFront, input.fragUV);
    let back = textureSample(textureBack, samplerBack, input.fragUV);
    let base = front + back * (1.0 - front.a);
    var output: FragmentOutput;

    // Nothing the cloud field produces can survive this, so skip it entirely.
    // Matters most with "Only on transparent" turned up, where the covered part
    // of the screen would otherwise pay for a cloud it then throws away.
    let mask = mix(1.0, 1.0 - front.a, clamp(shaderParams.mask, 0.0, 1.0));
    let visible = clamp(shaderParams.opacity, 0.0, 1.0) * mask;
    if (visible < 0.002) {
        output.color = base;
        return output;
    }

    let nrm = c3_srcOriginToNorm(input.fragUV);

    // Perspective toward a horizon line. A row lower in the view looks further
    // along a flat cloud deck, so it must sample further into the field: the
    // pattern compresses vertically, spreads from the view centre horizontally,
    // and - because the wind is still added in field space afterwards - distant
    // clouds drift across the screen more slowly than overhead ones. Strength 0
    // leaves the field exactly as it was.
    let horizon = clamp(shaderParams.horizon, 0.0, 1.0);
    var horizonT = 0.0;
    var layoutPos = c3_getLayoutPos(input.fragUV);
    if (horizon > 0.0) {
        horizonT = clamp(nrm.y / max(clamp(shaderParams.horizonY, 0.0, 1.0), 1e-3), 0.0, 1.0);
        // Capped at ~6x. True perspective is 1/(1-t), whose slope grows far
        // faster than the curve itself: left uncapped, one screen row near the
        // horizon spans hundreds of layout px and the far field sparkles.
        let d = 1.0 / max(1.0 - horizonT * horizon * 0.84, 0.16);
        let pn = vec2<f32>((nrm.x - 0.5) * d + 0.5, nrm.y * d);
        let layoutSpan = c3Params.layoutEnd - c3Params.layoutStart;
        layoutPos = c3Params.layoutStart + layoutSpan * pn;
    }
    let wind = vec2<f32>(shaderParams.speedX, shaderParams.speedY) * c3Params.seconds;
    let bob = sin(c3Params.seconds * 0.35 + shaderParams.seed * 3.1) * (0.0025 * clamp(shaderParams.bob, 0.0, 1.0));
    let basePos = layoutPos + wind;
    let cloudScale = max(shaderParams.cloudScale, 0.01);
    var uv = (basePos * 0.0016) * (cloudScale * 1.1) + vec2<f32>(shaderParams.seed, shaderParams.seed);
    uv = uv + vec2<f32>(0.0, bob);

    let density = clamp(shaderParams.density, 0.0, 1.0);
    let softness = clamp(shaderParams.softness, 0.0, 1.0);
    let contrastN = clamp(shaderParams.contrast, 0.0, 1.0);
    let driftN = clamp(shaderParams.drift, 0.0, 1.0);
    let up = 1.0 - clamp(nrm.y, 0.0, 1.0);
    let ct = floor(clamp(shaderParams.cloudType, 0.0, 3.0) + 0.5);

    // All four cloud types run one shared noise pipeline and differ only in how
    // the domain is shaped and how the result is read. Keeping the expensive
    // part branch-free means no duplicated noise work, no extra register
    // pressure, and no dependence on the driver folding uniform branches.
    var stretch = vec2<f32>(1.0);       // domain anisotropy
    var warpVec = vec2<f32>(-1.0);      // how the warp field displaces the domain
    var ridgeScale = vec2<f32>(1.0);    // extra anisotropy for the turbulence term
    var qScale = 0.5;
    var driftLo = 0.002;
    var driftHi = 0.02;
    var needDetail = 1.0;               // the fine-detail pair is only used by 0 and 3

    if (ct > 0.5 && ct < 1.5) {
        stretch = vec2<f32>(0.55, 3.2);
        warpVec = vec2<f32>(-0.5);
        ridgeScale = vec2<f32>(1.6, 0.7);
        driftLo = 0.0012;
        driftHi = 0.012;
        needDetail = 0.0;
    } else if (ct > 1.5 && ct < 2.5) {
        stretch = vec2<f32>(0.62, 3.6);
        warpVec = vec2<f32>(2.4, -0.5);
        ridgeScale = vec2<f32>(2.2, 1.0);
        qScale = 0.6;
        driftLo = 0.0015;
        driftHi = 0.015;
        needDetail = 0.0;
    } else if (ct > 2.5) {
        stretch = vec2<f32>(0.80, 0.52);
        driftLo = 0.003;
        driftHi = 0.028;
    }

    let time = c3Params.seconds * mix(driftLo, driftHi, driftN);
    let timeVec = vec2<f32>(time, 0.0);
    let p = uv * stretch;
    let q = fbm(p * qScale - timeVec);
    let sh = p + warpVec * q + timeVec;
    let r = ridged(sh * ridgeScale, time);
    let f = fbm(sh);

    // Sheets and wisps have no billowing interior to describe, so they skip the
    // fine-detail pair and cost two of the five noise evaluations less.
    var c = 0.0;
    if (needDetail > 0.5) {
        c = fbm(p * 2.0 - timeVec * 2.0) + 0.6 * ridged(p * 3.0 - timeVec * 3.0, time * 0.7);
    }

    let sky = mix(shaderParams.skyTop, shaderParams.skyBottom, clamp(nrm.y, 0.0, 1.0));
    var tintAmt = clamp(shaderParams.skyTint, 0.0, 1.0);
    var cloud = 0.0;
    var cloudCol = vec3<f32>(1.0);

    if (ct < 0.5) {
        // --- 0: Cumulus -----------------------------------------------------
        // Broken puffs over open sky. Unchanged from the original effect.
        var ff = f * 0.9;
        ff = ff * (r + ff);
        let contrast = mix(0.8, 2.2, contrastN);
        let cover = mix(-0.05, 0.28, density);
        let alphaGain = mix(1.8, 6.2, density);
        cloud = smoothstep(mix(0.35, 0.15, softness), mix(0.85, 0.60, softness),
                           (cover + alphaGain * ff * r) * contrast + c * 0.22);
        cloudCol = vec3<f32>(1.1, 1.1, 0.95) * clamp(0.55 + 0.45 * c, 0.0, 1.0);
    } else if (ct < 1.5) {
        // --- 1: Altostratus -------------------------------------------------
        // A closed grey sheet in wide flat layers with no defined cloud edges.
        // Density sets how much light gets through rather than how much of the
        // sky is covered, so the variation stays tonal instead of punching holes.
        let grain = r - 0.698;      // 0.698 is the median of ridged()
        let contrast = mix(0.5, 1.7, contrastN);
        let edge = mix(0.60, 0.24, softness);
        let thin = clamp((f * 5.0 + grain * 0.30) * contrast, -1.5, 1.5);
        let floorA = mix(0.32, 1.0, sqrt(density));
        cloud = clamp(floorA + (1.0 - floorA) * smoothstep(-edge, edge, thin), 0.0, 1.0);
        cloudCol = vec3<f32>(0.80, 0.81, 0.84) * clamp(0.72 + 1.5 * f + 0.16 * grain, 0.0, 1.0);
        tintAmt = tintAmt * 0.30;   // overcast reads grey, not sky-coloured
    } else if (ct < 2.5) {
        // --- 2: Cirrus ------------------------------------------------------
        // Sparse fibrous streaks high in the frame, drawn out along the wind.
        let cover = mix(-0.040, 0.050, density);
        var env = clamp((f - 0.016 + cover) * 22.0, 0.0, 1.0);
        // A power curve leaves the streak ends feathered instead of cut off.
        // Blending env^3 towards env gets the same falloff without a pow().
        env = mix(env * env * env, env, softness);
        let fibre = clamp((r - 0.52) * mix(0.9, 1.9, contrastN), 0.0, 1.0);
        let high = mix(0.72, 1.0, smoothstep(0.95, 0.15, nrm.y));
        cloud = env * mix(0.30, 1.0, fibre) * 0.85 * high;
        cloudCol = vec3<f32>(1.16, 1.16, 1.14) * clamp(0.80 + 6.0 * f + 0.15 * fibre, 0.0, 1.0);
    } else {
        // --- 3: Cumulonimbus ------------------------------------------------
        // A tall billowing mass: lit crown, anvil spreading across the top of
        // the frame, shadowed interior and a dark flat base.
        var ff = f * 0.95;
        ff = ff * (r + ff);
        let anvil = smoothstep(0.70, 1.0, up);
        let body = smoothstep(0.0, 0.34, up);
        let contrast = mix(1.1, 2.6, contrastN) * mix(1.0, 0.68, anvil);
        let cover = mix(-0.12, 0.32, density) + 0.18 * anvil - 0.22 * (1.0 - body);
        let alphaGain = mix(2.4, 5.4, density);
        let dens = cover + alphaGain * ff * r;
        cloud = smoothstep(mix(0.32, 0.14, softness), mix(0.78, 0.52, softness), dens * contrast + c * 0.18);
        cloud = cloud * mix(0.35, 1.0, body);

        // Volume shading for free: the warp field q is already low frequency, so
        // it doubles as a broad light/shadow mask, while dens darkens thick
        // interiors and the base.
        let thick = smoothstep(0.02, 0.55, dens);
        let shadow = smoothstep(-0.03, 0.055, q);
        let lit = clamp(0.38 + 0.30 * c - 0.60 * thick - 0.42 * shadow + 0.42 * up, 0.0, 1.0);
        cloudCol = mix(vec3<f32>(0.26, 0.29, 0.37), vec3<f32>(1.06, 1.05, 1.00), lit);
        tintAmt = tintAmt * mix(0.35, 1.0, lit);
    }

    // Atmospheric haze. Distant cloud washes out toward the sky, which is what
    // the eye expects of a receding deck and what stops whatever detail survives
    // the compression from sparkling against the sky.
    let haze = horizon * smoothstep(0.25, 1.0, horizonT);
    cloud = cloud * (1.0 - 0.30 * haze);

    var result = mix(sky, clamp(tintAmt * sky + cloudCol, vec3<f32>(0.0), vec3<f32>(1.0)), cloud);
    result = mix(result, sky, 0.85 * haze);
    let outA = cloud * visible;
    output.color = vec4<f32>(mix(base.rgb, result, outA), max(base.a, outA));
    return output;
}
