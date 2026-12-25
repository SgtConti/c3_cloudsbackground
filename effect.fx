// Clouds Background (WebGL GLSL ES 1.0)
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif

varying vec2 vTex;
uniform sampler2D samplerFront;
uniform sampler2D samplerBack;
uniform vec2 srcOriginStart;
uniform vec2 srcOriginEnd;
uniform vec2 layoutStart;
uniform vec2 layoutEnd;
uniform vec2 pixelSize;
uniform float seconds;
uniform float uOpacity;
uniform float uDensity;
uniform float uCloudScale;
uniform float uSpeedX;
uniform float uSpeedY;
uniform float uDrift;
uniform float uBob;
uniform float uContrast;
uniform float uSoftness;
uniform float uSkyTint;
uniform float uMask;
uniform float uSeed;
uniform vec3 uSkyTop;
uniform vec3 uSkyBottom;
uniform float uCloudType;
uniform float uHorizon;
uniform float uHorizonY;
uniform float uStored;
uniform float uScrollX;
uniform float uScrollY;
uniform float uCloudRed;
uniform float uCloudGreen;
uniform float uCloudBlue;

mat2 m = mat2(1.6, 1.2, -1.2, 1.6);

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
const float MODULUS = 289.0;

float mod289(float x){ return x - floor(x * (1.0 / MODULUS)) * MODULUS; }
vec2 mod289(vec2 x){ return x - floor(x * (1.0 / MODULUS)) * MODULUS; }
float permute(float x){ return mod289(((x * 34.0) + 1.0) * x); }

vec2 hash2(vec2 p){
    vec2 pi = mod289(p);
    float h = permute(permute(pi.x) + pi.y);
    float a = h * (6.283185307179586 / MODULUS);
    // 0.8165 is the RMS length of the old square-distributed gradient, so the
    // noise keeps the amplitude every cloud type is tuned against.
    return vec2(cos(a), sin(a)) * 0.8165;
}

float noise(vec2 p){
    const float K1 = 0.366025404;
    const float K2 = 0.211324865;
    vec2 i = floor(p + (p.x + p.y) * K1);
    vec2 a = p - i + (i.x + i.y) * K2;
    vec2 o = (a.x > a.y) ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
    vec2 b = a - o + K2;
    vec2 c = a - 1.0 + 2.0 * K2;
    vec3 h = max(0.5 - vec3(dot(a, a), dot(b, b), dot(c, c)), 0.0);
    vec3 n = h * h * h * h * vec3(dot(a, hash2(i)), dot(b, hash2(i + o)), dot(c, hash2(i + 1.0)));
    return dot(n, vec3(70.0));
}

float fbm(vec2 n){
    float total = 0.0;
    float amplitude = 0.1;
    for (int i = 0; i < 6; i++){
        total += noise(n) * amplitude;
        n = m * n;
        amplitude *= 0.45;
    }
    return total;
}

float ridged(vec2 uv, float t){
    float r = 0.0;
    float w = 0.8;
    for (int i = 0; i < 7; i++){
        r += abs(w * noise(uv));
        uv = m * uv + vec2(t, 0.0);
        w *= 0.72;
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
const float NOISE_SIZE = 1024.0;    // width and height of clouds-noise.png

vec4 storedNoise(vec2 p){
	vec2 size = max(abs(layoutEnd - layoutStart), vec2(1.0));
	vec2 inset = (size - NOISE_SIZE) * 0.5;
	vec2 at = (inset + fract(p - inset / NOISE_SIZE) * NOISE_SIZE) / size;
	return texture2D(samplerFront, srcOriginStart + at * (srcOriginEnd - srcOriginStart));
}

vec4 storedClouds(vec2 n){
	vec2 size = max(abs(layoutEnd - layoutStart), vec2(1.0));
	float density = clamp(uDensity, 0.0, 1.0);
	float contrast = clamp(uContrast, 0.0, 1.0);
	float softness = clamp(uSoftness, 0.0, 1.0);
	float kind = floor(clamp(uCloudType, 0.0, 3.0) + 0.5);

	// Horizon. The clouds are a flat deck seen from below: the nearer a row is to the
	// horizon line, the further along the deck it looks, up to six times as far.
	float horizon = clamp(uHorizon, 0.0, 1.0);
	float low = clamp(n.y / max(clamp(uHorizonY, 0.0, 1.0), 0.05), 0.0, 1.0);
	float far = 1.0 / (1.0 - 0.84 * horizon * low);

	// Position on the deck in layout pixels, then in units of a cloud.
	float time = seconds;
	vec2 layoutMid = vec2((layoutStart.x + layoutEnd.x) * 0.5, min(layoutStart.y, layoutEnd.y));
	vec2 deck = (layoutMid + vec2(uScrollX, uScrollY))
		+ vec2((n.x - 0.5) * far, n.y * far) * size
		+ vec2(uSpeedX, uSpeedY) * time;
	vec2 p = deck * max(uCloudScale, 0.01) * 0.001
		+ vec2(0.7549, 0.5698) * uSeed;
	float change = time * mix(0.0004, 0.004, clamp(uDrift, 0.0, 1.0));

	// How each kind of cloud reads the noise: the stretch of its field, its puffs and its
	// fibres, and how far the slow noise bends them.
	vec2 fieldScale = vec2(0.24, 0.38);
	vec2 puffScale = vec2(0.62, 0.92);
	vec2 fibreScale = vec2(1.70, 2.10);
	float bend = 0.10;
	if (kind == 1.0) {
		fieldScale = vec2(0.10, 0.62);
		puffScale = vec2(0.16, 1.05);
		fibreScale = vec2(0.34, 1.90);
		bend = 0.06;
	} else if (kind == 2.0) {
		fieldScale = vec2(0.17, 0.60);
		puffScale = vec2(0.30, 1.60);
		fibreScale = vec2(0.26, 2.40);
		bend = 0.22;
	} else if (kind == 3.0) {
		fieldScale = vec2(0.15, 0.13);
		puffScale = vec2(0.38, 0.46);
		fibreScale = vec2(1.15, 1.30);
		bend = 0.08;
	}

	// All the noise there is: the field, the puffs, the fibres, and the puffs again a
	// little nearer the light. The layers slide past each other, which is what makes the
	// clouds change shape.
	float field = storedNoise(p * fieldScale + vec2(change, 0.0)).g;
	vec2 shift = vec2(field - 0.5, 0.5 - field) * bend;
	vec2 puffAt = p * puffScale + shift + vec2(-change * 1.7, change * 0.6);
	vec3 puff = storedNoise(puffAt).rgb;
	float fibre = storedNoise(p * fibreScale + shift * 2.0 + vec2(change * 3.1, -change)).b;
	float above = storedNoise(puffAt - vec2(0.010, 0.028) * puffScale).r;

	vec3 sky = mix(uSkyTop, uSkyBottom, clamp(n.y, 0.0, 1.0));
	vec3 lit = vec3(uCloudRed, uCloudGreen, uCloudBlue);
	float tint = clamp(uSkyTint, 0.0, 1.0);
	float cover = 0.0;
	float light = 1.0;
	float dark = 0.42;

	if (kind == 0.0) {
		// Cumulus: heads of puff wherever the field is high enough, frayed by the fibres.
		float body = field * 0.62 + puff.r * 0.46 - fibre * 0.10 - mix(0.80, 0.42, density);
		cover = smoothstep(0.0, mix(0.10, 0.34, softness), body);
		// Bright where the puff falls away towards the light, darker in the deep of it.
		light = 0.70 + (puff.r - above) * mix(0.8, 2.6, contrast) - smoothstep(0.05, 0.42, body) * 0.26 + (fibre - 0.5) * 0.10;
	} else if (kind == 1.0) {
		// Altostratus: a closed sheet. Density is how little light it lets through.
		float bands = (field - 0.5) * 0.75 + (puff.g - 0.5) * 0.45 + (fibre - 0.5) * 0.22;
		cover = clamp(mix(0.42, 0.96, density) + bands * mix(0.35, 0.9, contrast) * mix(1.25, 0.75, softness), 0.0, 1.0);
		light = 0.56 + bands * 0.55;
		tint = tint * 0.6;
	} else if (kind == 2.0) {
		// Cirrus: combed fibres in loose patches, thinning out downwards.
		float patches = smoothstep(mix(0.72, 0.38, density), mix(1.02, 0.92, density), field * 0.72 + puff.g * 0.34);
		float strands = smoothstep(mix(0.45, 0.20, softness), 1.0, fibre * 0.72 + puff.b * 0.34);
		cover = patches * mix(0.25, 1.0, strands) * mix(0.75, 1.0, contrast) * mix(1.0, 0.6, low);
		light = 0.92 + strands * 0.12;
		tint = tint * 0.7;
	} else {
		// Cumulonimbus: a towering mass, spread out at the top, dark and flat below.
		float up = 1.0 - clamp(n.y, 0.0, 1.0);
		float anvil = smoothstep(0.62, 1.0, up) * 0.16;
		float body = field * 0.70 + puff.r * 0.40 - fibre * 0.08 + anvil - mix(0.70, 0.26, density);
		cover = smoothstep(0.0, mix(0.10, 0.30, softness), body);
		float deep = smoothstep(0.04, 0.50, body);
		light = 0.62 + (puff.r - above) * mix(1.0, 3.0, contrast) + 0.26 * up - 0.72 * deep;
		dark = 0.30;
		tint = tint * 0.8;
	}

	// Shaded cloud is the sky's own colour gone grey; lit cloud is the cloud colour.
	vec3 shade = mix(lit * dark, sky * (dark + 0.30), 0.5);
	vec3 colour = mix(shade, lit, clamp(light, 0.0, 1.0));
	colour = mix(colour, colour * (sky + vec3(0.35)), tint * 0.55);

	// Distance washes cloud out into the sky it stands in front of.
	float haze = horizon * smoothstep(0.25, 1.0, low);
	colour = mix(colour, sky, haze * 0.55);
	float alpha = clamp(cover * uOpacity * (1.0 - haze * 0.45), 0.0, 1.0);

	return vec4(clamp(colour, vec3(0.0), vec3(1.0)) * alpha, alpha);
}
// --- end of stored noise -------------------------------------------------------------

void main(void){
    // A game saved with version 1.3 has no value here, and Construct then hands WebGL a
    // NaN. As a whole number that is never 1, so such a save keeps the clouds it had.
    if (int(uStored) == 1){
        vec2 storedSpan = srcOriginEnd - srcOriginStart;
        gl_FragColor = storedClouds(all(greaterThan(abs(storedSpan), vec2(1e-4))) ? (vTex - srcOriginStart) / storedSpan : vTex);
        return;
    }

    vec4 front = texture2D(samplerFront, vTex);
    vec4 back = texture2D(samplerBack, vTex);
    vec4 base = front + back * (1.0 - front.a);

    // Nothing the cloud field produces can survive this, so skip it entirely.
    // Matters most with "Only on transparent" turned up, where the covered part
    // of the screen would otherwise pay for a cloud it then throws away.
    float mask = mix(1.0, 1.0 - front.a, clamp(uMask, 0.0, 1.0));
    float visible = clamp(uOpacity, 0.0, 1.0) * mask;
    if (visible < 0.002){
        gl_FragColor = base;
        return;
    }

    // Construct does not populate every one of these uniforms on every render
    // path, and a rectangle that arrives degenerate has to fall back rather than
    // divide by an epsilon. Dividing by 1e-6 does not guard anything: it scales
    // the field coordinate by a million, so consecutive pixels land thousands of
    // noise cells apart, every pixel hashes as its own cell, and the clouds
    // collapse into single-pixel static. The WebGPU path never hit this because
    // it uses Construct's own c3_getLayoutPos().
    vec2 srcSpan = srcOriginEnd - srcOriginStart;
    vec2 nrm = vTex;
    if (abs(srcSpan.x) > 1e-4 && abs(srcSpan.y) > 1e-4){
        nrm = (vTex - srcOriginStart) / srcSpan;
    }

    // Likewise for the layout rect. Losing it only costs scrolling with the
    // layout, which is a far better failure than not drawing clouds at all.
    vec2 layoutSpan = layoutEnd - layoutStart;

    // Perspective toward a horizon line. A row lower in the view looks further
    // along a flat cloud deck, so it must sample further into the field: the
    // pattern compresses vertically, spreads from the view centre horizontally,
    // and - because the wind is still added in field space afterwards - distant
    // clouds drift across the screen more slowly than overhead ones. Warping the
    // normalised coordinate rather than the layout position keeps this working
    // on the fallback path above. Strength 0 leaves the field exactly as it was.
    vec2 pn = nrm;
    float horizon = clamp(uHorizon, 0.0, 1.0);
    float horizonT = 0.0;
    if (horizon > 0.0){
        horizonT = clamp(nrm.y / max(clamp(uHorizonY, 0.0, 1.0), 1e-3), 0.0, 1.0);
        // Capped at ~6x. True perspective is 1/(1-t), whose slope grows far
        // faster than the curve itself: left uncapped, one screen row near the
        // horizon spans hundreds of layout px and the far field sparkles.
        float d = 1.0 / max(1.0 - horizonT * horizon * 0.84, 0.16);
        pn = vec2((nrm.x - 0.5) * d + 0.5, nrm.y * d);
    }

    vec2 layoutPos = pn * 1000.0;
    if (abs(layoutSpan.x) > 1e-4 && abs(layoutSpan.y) > 1e-4){
        layoutPos = layoutStart + layoutSpan * pn;
    }
    vec2 wind = vec2(uSpeedX, uSpeedY) * seconds;
    float bob = sin(seconds * 0.35 + uSeed * 3.1) * (0.0025 * clamp(uBob, 0.0, 1.0));
    vec2 basePos = layoutPos + wind;
    float cloudScale = max(uCloudScale, 0.01);
    vec2 uv = (basePos * 0.0016) * (cloudScale * 1.1) + vec2(uSeed, uSeed);
    uv.y += bob;

    float density = clamp(uDensity, 0.0, 1.0);
    float softness = clamp(uSoftness, 0.0, 1.0);
    float contrastN = clamp(uContrast, 0.0, 1.0);
    float driftN = clamp(uDrift, 0.0, 1.0);
    float up = 1.0 - clamp(nrm.y, 0.0, 1.0);
    float ct = floor(clamp(uCloudType, 0.0, 3.0) + 0.5);

    // All four cloud types run one shared noise pipeline and differ only in how
    // the domain is shaped and how the result is read. Keeping the expensive
    // part branch-free means no duplicated noise work, no extra register
    // pressure, and no dependence on the driver folding uniform branches.
    vec2 stretch = vec2(1.0);       // domain anisotropy
    vec2 warpVec = vec2(-1.0);      // how the warp field displaces the domain
    vec2 ridgeScale = vec2(1.0);    // extra anisotropy for the turbulence term
    float qScale = 0.5;
    float driftLo = 0.002;
    float driftHi = 0.02;
    float needDetail = 1.0;         // the fine-detail pair is only used by 0 and 3

    if (ct > 0.5 && ct < 1.5){
        stretch = vec2(0.55, 3.2);
        warpVec = vec2(-0.5);
        ridgeScale = vec2(1.6, 0.7);
        driftLo = 0.0012;
        driftHi = 0.012;
        needDetail = 0.0;
    } else if (ct > 1.5 && ct < 2.5){
        stretch = vec2(0.62, 3.6);
        warpVec = vec2(2.4, -0.5);
        ridgeScale = vec2(2.2, 1.0);
        qScale = 0.6;
        driftLo = 0.0015;
        driftHi = 0.015;
        needDetail = 0.0;
    } else if (ct > 2.5){
        stretch = vec2(0.80, 0.52);
        driftLo = 0.003;
        driftHi = 0.028;
    }

    float time = seconds * mix(driftLo, driftHi, driftN);
    vec2 timeVec = vec2(time, 0.0);
    vec2 p = uv * stretch;
    float q = fbm(p * qScale - timeVec);
    vec2 sh = p + warpVec * q + timeVec;
    float r = ridged(sh * ridgeScale, time);
    float f = fbm(sh);

    // Sheets and wisps have no billowing interior to describe, so they skip the
    // fine-detail pair and cost two of the five noise evaluations less.
    float c = 0.0;
    if (needDetail > 0.5){
        c = fbm(p * 2.0 - timeVec * 2.0) + 0.6 * ridged(p * 3.0 - timeVec * 3.0, time * 0.7);
    }

    vec3 sky = mix(uSkyTop, uSkyBottom, clamp(nrm.y, 0.0, 1.0));
    float tintAmt = clamp(uSkyTint, 0.0, 1.0);
    float cloud = 0.0;
    vec3 cloudCol = vec3(1.0);

    if (ct < 0.5){
        // --- 0: Cumulus -----------------------------------------------------
        // Broken puffs over open sky. Unchanged from the original effect.
        float ff = f * 0.9;
        ff *= (r + ff);
        float contrast = mix(0.8, 2.2, contrastN);
        float cover = mix(-0.05, 0.28, density);
        float alphaGain = mix(1.8, 6.2, density);
        cloud = smoothstep(mix(0.35, 0.15, softness), mix(0.85, 0.60, softness),
                           (cover + alphaGain * ff * r) * contrast + c * 0.22);
        cloudCol = vec3(1.1, 1.1, 0.95) * clamp(0.55 + 0.45 * c, 0.0, 1.0);
    } else if (ct < 1.5){
        // --- 1: Altostratus -------------------------------------------------
        // A closed grey sheet in wide flat layers with no defined cloud edges.
        // Density sets how much light gets through rather than how much of the
        // sky is covered, so the variation stays tonal instead of punching holes.
        float grain = r - 0.698;    // 0.698 is the median of ridged()
        float contrast = mix(0.5, 1.7, contrastN);
        float edge = mix(0.60, 0.24, softness);
        float thin = clamp((f * 5.0 + grain * 0.30) * contrast, -1.5, 1.5);
        float floorA = mix(0.32, 1.0, sqrt(density));
        cloud = clamp(floorA + (1.0 - floorA) * smoothstep(-edge, edge, thin), 0.0, 1.0);
        cloudCol = vec3(0.80, 0.81, 0.84) * clamp(0.72 + 1.5 * f + 0.16 * grain, 0.0, 1.0);
        tintAmt *= 0.30;    // overcast reads grey, not sky-coloured
    } else if (ct < 2.5){
        // --- 2: Cirrus ------------------------------------------------------
        // Sparse fibrous streaks high in the frame, drawn out along the wind.
        float cover = mix(-0.040, 0.050, density);
        float env = clamp((f - 0.016 + cover) * 22.0, 0.0, 1.0);
        // A power curve leaves the streak ends feathered instead of cut off.
        // Blending env^3 towards env gets the same falloff without a pow().
        env = mix(env * env * env, env, softness);
        float fibre = clamp((r - 0.52) * mix(0.9, 1.9, contrastN), 0.0, 1.0);
        float high = mix(0.72, 1.0, smoothstep(0.95, 0.15, nrm.y));
        cloud = env * mix(0.30, 1.0, fibre) * 0.85 * high;
        cloudCol = vec3(1.16, 1.16, 1.14) * clamp(0.80 + 6.0 * f + 0.15 * fibre, 0.0, 1.0);
    } else {
        // --- 3: Cumulonimbus ------------------------------------------------
        // A tall billowing mass: lit crown, anvil spreading across the top of
        // the frame, shadowed interior and a dark flat base.
        float ff = f * 0.95;
        ff *= (r + ff);
        float anvil = smoothstep(0.70, 1.0, up);
        float body = smoothstep(0.0, 0.34, up);
        float contrast = mix(1.1, 2.6, contrastN) * mix(1.0, 0.68, anvil);
        float cover = mix(-0.12, 0.32, density) + 0.18 * anvil - 0.22 * (1.0 - body);
        float alphaGain = mix(2.4, 5.4, density);
        float dens = cover + alphaGain * ff * r;
        cloud = smoothstep(mix(0.32, 0.14, softness), mix(0.78, 0.52, softness), dens * contrast + c * 0.18);
        cloud *= mix(0.35, 1.0, body);

        // Volume shading for free: the warp field q is already low frequency, so
        // it doubles as a broad light/shadow mask, while dens darkens thick
        // interiors and the base.
        float thick = smoothstep(0.02, 0.55, dens);
        float shadow = smoothstep(-0.03, 0.055, q);
        float lit = clamp(0.38 + 0.30 * c - 0.60 * thick - 0.42 * shadow + 0.42 * up, 0.0, 1.0);
        cloudCol = mix(vec3(0.26, 0.29, 0.37), vec3(1.06, 1.05, 1.00), lit);
        tintAmt *= mix(0.35, 1.0, lit);
    }

    // Atmospheric haze. Distant cloud washes out toward the sky, which is what
    // the eye expects of a receding deck and what stops whatever detail survives
    // the compression from sparkling against the sky.
    float haze = horizon * smoothstep(0.25, 1.0, horizonT);
    cloud *= 1.0 - 0.30 * haze;

    vec3 result = mix(sky, clamp(tintAmt * sky + cloudCol, 0.0, 1.0), cloud);
    result = mix(result, sky, 0.85 * haze);
    float outA = cloud * visible;
    gl_FragColor = vec4(mix(base.rgb, result, outA), max(base.a, outA));
}
