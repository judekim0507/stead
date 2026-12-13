//! A site's colour, read from its favicon: the hue most of its coloured
//! pixels share (YouTube's red), or none for a grey or black-and-white
//! icon (Wikipedia, GitHub).

/// The RGB (0..1) of a straight-alpha BGRA bitmap's accent.
pub fn accent(bgra: &[u8]) -> Option<[f32; 3]> {
    const BINS: usize = 24;
    let mut weight = [0f32; BINS];
    let mut sum = [[0f32; 3]; BINS];
    let mut opaque = 0f32;
    for px in bgra.chunks_exact(4) {
        let a = f32::from(px[3]) / 255.;
        if a < 0.5 {
            continue;
        }
        opaque += a;
        let [b, g, r] = [px[0], px[1], px[2]].map(|c| f32::from(c) / 255.);
        let (max, min) = (r.max(g).max(b), r.min(g).min(b));
        let chroma = max - min;
        // Greys, near-black and near-white say nothing about the brand.
        if chroma < 0.2 || max < 0.15 {
            continue;
        }
        let hue = if max == r {
            ((g - b) / chroma).rem_euclid(6.)
        } else if max == g {
            (b - r) / chroma + 2.
        } else {
            (r - g) / chroma + 4.
        } / 6.;
        let bin = ((hue * BINS as f32) as usize).min(BINS - 1);
        let w = a * chroma;
        weight[bin] += w;
        for (total, c) in sum[bin].iter_mut().zip([r, g, b]) {
            *total += c * w;
        }
    }
    // A hue spans neighbouring bins; judge each with its neighbours.
    let around = |i: usize| weight[(i + BINS - 1) % BINS] + weight[i] + weight[(i + 1) % BINS];
    let best = (0..BINS).max_by(|&a, &b| around(a).total_cmp(&around(b)))?;
    // Too little colour (a few tinted pixels) reads as grey.
    if opaque == 0. || around(best) < opaque * 0.12 {
        return None;
    }
    let (mut w, mut rgb) = (0f32, [0f32; 3]);
    for i in [(best + BINS - 1) % BINS, best, (best + 1) % BINS] {
        w += weight[i];
        for (c, s) in rgb.iter_mut().zip(sum[i]) {
            *c += s;
        }
    }
    Some(rgb.map(|c| c / w))
}

#[cfg(test)]
mod tests {
    use super::accent;

    fn icon(pixels: impl Fn(usize, usize) -> [u8; 4]) -> Vec<u8> {
        (0..32 * 32)
            .flat_map(|i| {
                let [r, g, b, a] = pixels(i % 32, i / 32);
                [b, g, r, a]
            })
            .collect()
    }

    #[test]
    fn a_red_icon_with_a_white_mark_is_red() {
        let bgra = icon(|x, y| {
            if (12..20).contains(&x) && (12..20).contains(&y) {
                [255, 255, 255, 255]
            } else {
                [255, 0, 51, 255]
            }
        });
        let [r, g, b] = accent(&bgra).unwrap();
        assert!(r > 0.95 && g < 0.05 && (b - 0.2).abs() < 0.01);
    }

    #[test]
    fn grey_and_transparent_icons_have_none() {
        assert!(accent(&icon(|_, _| [40, 40, 40, 255])).is_none());
        assert!(accent(&icon(|_, _| [255, 0, 0, 0])).is_none());
        // A few coloured pixels on a grey icon.
        assert!(accent(&icon(|x, y| if x + y < 4 { [0, 0, 255, 255] } else { [90, 90, 90, 255] })).is_none());
    }
}
