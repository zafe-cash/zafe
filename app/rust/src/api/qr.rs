const MAX_IMAGE_BYTES: usize = 20 * 1024 * 1024;

#[flutter_rust_bridge::frb(sync)]
pub fn decode_qr_image(bytes: Vec<u8>) -> Option<String> {
    if bytes.len() > MAX_IMAGE_BYTES {
        return None;
    }
    let image = image::load_from_memory(&bytes).ok()?.to_luma8();
    decode_luma(&image).or_else(|| {
        let (w, h) = image.dimensions();
        let scale = (1200 / w.max(h).max(1)).clamp(1, 4);
        let big = image::imageops::resize(
            &image,
            w * scale,
            h * scale,
            image::imageops::FilterType::Triangle,
        );
        decode_luma(&big).or_else(|| {
            [1.0f32, 2.0, 3.5].into_iter().find_map(|sigma| {
                let soft = image::imageops::blur(&big, sigma * scale as f32);
                [0.5f32, 0.75, 0.9]
                    .into_iter()
                    .find_map(|level| decode_luma(&threshold(&soft, level)))
            })
        })
    })
}

fn threshold(image: &image::GrayImage, level: f32) -> image::GrayImage {
    let (lo, hi) = image
        .pixels()
        .fold((255u8, 0u8), |(lo, hi), p| (lo.min(p[0]), hi.max(p[0])));
    let cut = f32::from(lo) + (f32::from(hi) - f32::from(lo)) * level;
    image::GrayImage::from_fn(image.width(), image.height(), |x, y| {
        image::Luma([if f32::from(image.get_pixel(x, y)[0]) < cut {
            0
        } else {
            255
        }])
    })
}

fn decode_luma(image: &image::GrayImage) -> Option<String> {
    let (width, height) = image.dimensions();
    let mut prepared =
        rqrr::PreparedImage::prepare_from_greyscale(width as usize, height as usize, |x, y| {
            image.get_pixel(x as u32, y as u32)[0]
        });
    prepared
        .detect_grids()
        .into_iter()
        .find_map(|grid| grid.decode().ok().map(|(_, text)| text))
}

#[cfg(test)]
mod tests {
    use super::decode_qr_image;

    #[test]
    fn junk_is_not_a_code() {
        assert_eq!(decode_qr_image(vec![1, 2, 3]), None);
    }
}
