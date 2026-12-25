//
//  Weather.metal
//  Rocketry
//
//  Draws the sun, clouds, fog, rain, snow and lightning over a sky gradient.
//

#include <metal_stdlib>
using namespace metal;

// MARK: - Noise

static float hash1(float2 p) {
    float3 q = fract(float3(p.x, p.y, p.x) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

static float2 hash2(float2 p) {
    float3 q = fract(float3(p.x, p.y, p.x) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.xx + q.yz) * q.zy);
}

static float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = p - i;
    float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    return mix(mix(hash1(i), hash1(i + float2(1.0, 0.0)), u.x),
               mix(hash1(i + float2(0.0, 1.0)), hash1(i + float2(1.0, 1.0)), u.x), u.y);
}

/// Reads layered noise from an image that repeats. One unit is an eighth of the image.
/// Red and green hold soft noise and blue holds fine noise, each from 0 to 1.
static float3 noiseAt(texture2d<half> noise, float2 p) {
    constexpr sampler repeating(address::repeat, filter::linear);
    return float3(noise.sample(repeating, p / 8.0).rgb);
}

// MARK: - Clouds

/// Returns the thickness of the clouds in x and how much light reaches them in y.
static float2 cloudLayer(texture2d<half> noise, float2 p, float2 toLight, float cover, float time) {
    // Bending the coordinates with noise gives the billowing edges, and changes their shape over time.
    float2 bend = noiseAt(noise, p * 0.8 + float2(time * 0.006, -time * 0.009)).xy - 0.5;
    float2 q = p + bend * 0.75;
    float3 detail = noiseAt(noise, q * 3.1 + 2.7);
    float field = noiseAt(noise, q).x * 0.74 + detail.y * 0.18 + detail.z * 0.08;

    float threshold = mix(0.80, 0.10, cover);
    float density = smoothstep(threshold, threshold + mix(0.30, 0.45, cover), field);
    if (density <= 0.0) { return float2(0.0, 1.0); }
    // Comparing with a point nearer the light tells the bright side from the shaded one.
    float nearer = noiseAt(noise, q + toLight * 0.26).x;
    float light = clamp(0.66 + (field - nearer) * 1.05 - density * 0.22, 0.0, 1.0);
    return float2(density, light);
}

// MARK: - Rain and snow

static float rainLayer(float2 p, float time, float amount, float wind, float depth, float seed) {
    // Nearer drops are bigger, faster and further apart.
    float2 cell = mix(float2(9.0, 95.0), float2(30.0, 260.0), depth);
    float speed = mix(620.0, 1150.0, depth);
    p.x += p.y * wind * 0.22;
    float column = floor(p.x / cell.x);
    float jitter = hash1(float2(column, seed));
    float y = (p.y - time * speed * (0.85 + 0.3 * jitter)) / cell.y + jitter * 37.0;
    float row = floor(y);
    float2 random = hash2(float2(column + seed * 7.0, row));
    if (random.x > amount) { return 0.0; }

    float width = mix(0.45, 1.0, depth);
    float x = (fract(p.x / cell.x) - 0.5) * cell.x - (random.y - 0.5) * cell.x * 0.6;
    float across = 1.0 - smoothstep(width * 0.3, width + 0.5, abs(x));
    float along = fract(y);
    float streakLength = 0.16 + 0.14 * random.y;
    float streak = smoothstep(0.5 - streakLength, 0.5, along) * (1.0 - smoothstep(0.5, 0.515, along));
    return across * streak * mix(0.22, 0.5, depth);
}

static float snowLayer(float2 p, float time, float amount, float wind, float depth, float seed) {
    float cell = mix(26.0, 92.0, depth);
    float speed = mix(20.0, 74.0, depth);
    p.x += time * wind * speed * 1.6;
    p.y -= time * speed * (1.0 + wind * 0.5);
    p.x += sin(p.y * 0.012 + time * 0.35 + seed) * 12.0 * (0.4 + depth);
    float2 id = floor(p / cell);
    float2 random = hash2(id + seed * 13.0);
    if (hash1(id + seed * 5.0 + 0.5) > amount) { return 0.0; }

    float radius = mix(0.8, 3.4, depth) * (0.65 + 0.7 * random.x);
    float2 center = 0.15 + 0.7 * random;
    float distanceToFlake = length((fract(p / cell) - center) * cell);
    return (1.0 - smoothstep(radius * 0.25, radius * 1.25, distanceToFlake)) * mix(0.45, 0.85, depth);
}

static float hailLayer(float2 p, float time, float amount, float wind, float depth, float seed) {
    float2 cell = mix(float2(24.0, 60.0), float2(58.0, 150.0), depth);
    p.x += p.y * wind * 0.2;
    float column = floor(p.x / cell.x);
    float y = p.y - time * mix(420.0, 760.0, depth) * (0.85 + 0.3 * hash1(float2(column, seed + 3.0)));
    float2 q = float2(p.x, y) / cell;
    float2 random = hash2(floor(q) + seed * 11.0);
    if (random.x > amount) { return 0.0; }

    float2 offset = (fract(q) - (0.2 + 0.6 * random.yx)) * cell;
    float radius = mix(0.9, 2.3, depth);
    return (1.0 - smoothstep(radius * 0.6, radius * 1.2, length(offset * float2(1.0, 0.6)))) * mix(0.35, 0.75, depth);
}

// MARK: - Lightning

/// The brightness of the current flash. Strikes are seconds apart, with one soft echo.
static float flash(float time, float period, float seed) {
    float strike = floor(time / period);
    float start = 0.2 + 0.6 * hash1(float2(strike, seed));
    float t = (fract(time / period) - start) * period;
    if (t < 0.0) { return 0.0; }
    return smoothstep(0.0, 0.05, t) * exp(-t * 4.5) + 0.35 * smoothstep(0.28, 0.4, t) * exp(-max(t - 0.4, 0.0) * 4.0);
}

static float bolt(texture2d<half> noise, float2 uv, float strike, float seed) {
    float2 random = hash2(float2(strike, seed + 9.0));
    float reach = 0.42 + 0.25 * random.y;
    if (uv.y > reach) { return 0.0; }
    float3 bends = noiseAt(noise, float2(uv.y * 3.0, strike * 1.7 + seed));
    float path = 0.15 + 0.7 * random.x + (bends.x - 0.5) * 0.35 + (bends.z - 0.5) * 0.05;
    float offset = abs(uv.x - path);
    float fade = 1.0 - smoothstep(reach * 0.55, reach, uv.y);
    return ((1.0 - smoothstep(0.001, 0.007, offset)) * 1.4 + exp(-offset * 22.0) * 0.35) * fade;
}

// MARK: - Weather

/// Puts `color` over what has been drawn so far. Colors are premultiplied.
static float4 over(float4 base, float3 color, float alpha) {
    return float4(color * alpha + base.rgb * (1.0 - alpha), alpha + base.a * (1.0 - alpha));
}

/// - sun: position in points, brightness, and size of the glow in points.
/// - sunLimit: the most the sun may cover the sky, from 0 to 1.
/// - clouds: cover, opacity, wind, and how far down the clouds reach as a fraction of the height.
/// - falling: rain, snow, hail and lightning, each from 0 to 1.
/// - haze: color of the fog, smoke or dust, and its amount.
/// - scale: size of the clouds, where 1 suits a whole screen.
/// - noise: the repeating image that `noiseAt` reads.
[[ stitchable ]] half4 weather(
    float2 position, half4 current, float2 size, float time, float seed,
    float4 sun, float sunLimit, half4 sunColor, float4 clouds, half4 cloudLight, half4 cloudShade,
    float4 falling, half4 haze, float hazeAmount, float scale, texture2d<half> noise
) {
    float4 result = float4(0.0);
    float2 uv = position / size;
    float2 toSun = sun.xy - position;
    float wind = clouds.z;

    // Sun
    if (sun.z > 0.0) {
        float d = length(toSun) / sun.w;
        float disc = exp(-d * d * 60.0) * sunLimit;
        float glow = 0.55 * exp(-d * 4.0) + 0.28 * exp(-d * 1.2);
        // Moving around a circle in the noise gives rays that have no seam.
        float2 direction = toSun / max(length(toSun), 0.001);
        float rays = valueNoise(direction * 3.0 + 20.0 + time * 0.05) * valueNoise(direction * 6.0 + 50.0 - time * 0.04);
        glow += rays * 0.32 * exp(-d * 1.8);
        float amount = (disc + glow) * sun.z;
        amount = clamp(amount / (1.0 + amount * (1.0 / sunLimit - 1.0)), 0.0, 1.0);
        float3 color = mix(float3(sunColor.rgb), float3(1.0), clamp(disc, 0.0, 1.0));
        result = float4(color * amount, amount);
    }

    float strike = floor(time / 7.0);
    float light = falling.w > 0.0 ? flash(time, 7.0, seed) * falling.w : 0.0;

    // Clouds
    if (clouds.x > 0.0) {
        float2 toLight = normalize(float2(toSun.x * 0.4, -abs(toSun.y) - 60.0));
        float reach = 1.0 - smoothstep(clouds.w * 0.45, clouds.w, uv.y);
        float drift = time * (3.5 + wind * 26.0);

        // A high, thin layer behind a low, full one.
        float2 far = float2(position.x + drift * 0.45, position.y * 1.9) / (330.0 * scale) + seed * 3.1;
        float2 near = float2(position.x + drift, position.y * 1.55) / (215.0 * scale) + seed * 7.7 + 40.0;
        float2 farCloud = cloudLayer(noise, far, toLight, clouds.x * 0.85, time);
        float2 nearCloud = cloudLayer(noise, near, toLight, clouds.x * (0.55 + 0.45 * reach), time);

        float sunThrough = sun.z * exp(-length(toSun) / (sun.w * 0.9));
        float3 bright = float3(cloudLight.rgb);
        float3 shade = float3(cloudShade.rgb);

        float farAlpha = farCloud.x * 0.6 * clouds.y * mix(0.25, 1.0, reach);
        float3 farColor = mix(shade, bright, 0.35 + 0.65 * farCloud.y) + float3(sunColor.rgb) * sunThrough * 0.25;
        result = over(result, clamp(farColor + light * 0.35, 0.0, 1.0), farAlpha);

        float nearAlpha = nearCloud.x * clouds.y * reach;
        float3 nearColor = mix(shade, bright, nearCloud.y) + float3(sunColor.rgb) * sunThrough * 0.22 * (1.0 - nearCloud.x * 0.6);
        result = over(result, clamp(nearColor + light * 0.30, 0.0, 1.0), nearAlpha);
    }

    // Lightning
    if (light > 0.01) {
        float glow = light * 0.22 * (1.0 - uv.y * 0.6);
        result = over(result, float3(0.80, 0.84, 1.0), clamp(glow, 0.0, 1.0));
        result = over(result, float3(0.93, 0.94, 1.0), clamp(bolt(noise, uv, strike, seed) * light, 0.0, 1.0));
    }

    // Fog, haze, smoke and dust
    if (hazeAmount > 0.0) {
        float2 p = float2(position.x + time * (7.0 + wind * 60.0), position.y * 2.6) / (300.0 * scale) + seed;
        float banks = noiseAt(noise, p + noiseAt(noise, p * 0.7 - time * 0.015).y * 0.8).x;
        // Thick haze covers the sky evenly, and thin haze drifts in banks.
        float even = mix(0.55, 0.85, hazeAmount);
        float amount = hazeAmount * clamp(even + (banks - 0.5) * mix(0.9, 0.4, hazeAmount) + uv.y * 0.30, 0.0, 1.0);
        result = over(result, float3(haze.rgb) * (0.90 + 0.2 * banks), amount);
    }

    // Rain
    if (falling.x > 0.0) {
        float drops = 0.0;
        for (int i = 0; i < 4; i++) {
            float depth = float(i) / 3.0;
            drops += rainLayer(position, time, falling.x * mix(0.75, 0.45, depth), 0.25 + wind, depth, seed + float(i) * 3.0);
        }
        result = over(result, float3(0.82, 0.88, 0.96), clamp(drops, 0.0, 0.7));
    }

    // Snow
    if (falling.y > 0.0) {
        float flakes = 0.0;
        for (int i = 0; i < 6; i++) {
            float depth = float(i) / 5.0;
            flakes += snowLayer(position, time, falling.y * mix(1.0, 0.85, depth), wind, depth, seed + float(i) * 3.0);
        }
        result = over(result, float3(1.0), clamp(flakes, 0.0, 0.9));
    }

    // Hail
    if (falling.z > 0.0) {
        float stones = 0.0;
        for (int i = 0; i < 3; i++) {
            stones += hailLayer(position, time, falling.z * 0.5, wind, float(i) / 2.0, seed + float(i) * 3.0);
        }
        result = over(result, float3(0.95, 0.97, 1.0), clamp(stones, 0.0, 0.85));
    }

    // A little noise hides the steps in the soft gradients.
    result.rgb += (hash1(position * 3.0) - 0.5) / 255.0 * result.a;
    return half4(clamp(result, 0.0, 1.0));
}
