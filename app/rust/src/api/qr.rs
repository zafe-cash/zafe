#[flutter_rust_bridge::frb(sync)]
pub fn decode_qr_image(bytes: Vec<u8>) -> Option<String> {
    reader::decode(&bytes)
}

pub fn decode_qr_frame(bgra: Vec<u8>, width: u32, height: u32, stride: u32) -> Option<String> {
    reader::frame(&bgra, width, height, stride)
}

#[cfg(any(target_os = "android", target_os = "ios"))]
mod reader {
    pub(super) fn decode(_bytes: &[u8]) -> Option<String> {
        None
    }

    pub(super) fn frame(_bgra: &[u8], _width: u32, _height: u32, _stride: u32) -> Option<String> {
        None
    }
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
mod reader {
    use image::imageops::{self, FilterType};
    use image::GrayImage;

    const MAX_IMAGE_BYTES: usize = 20 * 1024 * 1024;
    const WORK_SIDE: u32 = 1000;

    pub(super) fn decode(bytes: &[u8]) -> Option<String> {
        if bytes.len() > MAX_IMAGE_BYTES {
            return None;
        }
        let gray = image::load_from_memory(bytes).ok()?.to_luma8();
        let gray = fit(gray);
        let found = candidates(&gray).find_map(|img| read_rqrr(&img).or_else(|| read_zxing(&img)));
        found
    }

    pub(super) fn frame(bgra: &[u8], width: u32, height: u32, stride: u32) -> Option<String> {
        let row = stride as usize;
        if width == 0 || height == 0 || row < width as usize * 4 {
            return None;
        }
        if bgra.len() < row * height as usize {
            return None;
        }
        let gray = GrayImage::from_fn(width, height, |x, y| {
            let i = y as usize * row + x as usize * 4;
            let (b, g, r) = (
                u32::from(bgra[i]),
                u32::from(bgra[i + 1]),
                u32::from(bgra[i + 2]),
            );
            image::Luma([((r * 77 + g * 150 + b * 29) >> 8) as u8])
        });
        read_rqrr(&gray)
            .or_else(|| read_zxing(&gray))
            .or_else(|| read_zxing(&threshold(&gray)))
    }

    fn fit(gray: GrayImage) -> GrayImage {
        let (w, h) = gray.dimensions();
        let side = w.max(h).max(1);
        if (WORK_SIDE / 2..=WORK_SIDE * 2).contains(&side) {
            return gray;
        }
        let scale = WORK_SIDE as f32 / side as f32;
        let (nw, nh) = (
            ((w as f32 * scale).round() as u32).max(1),
            ((h as f32 * scale).round() as u32).max(1),
        );
        imageops::resize(&gray, nw, nh, FilterType::Triangle)
    }

    fn candidates(gray: &GrayImage) -> impl Iterator<Item = GrayImage> + '_ {
        let side = gray.width().max(gray.height());
        std::iter::once(gray.clone())
            .chain(std::iter::once(threshold(gray)))
            .chain([120u32, 80, 50].into_iter().map(move |div| {
                let radius = (side / div).max(1);
                threshold(&close_dark(gray, radius))
            }))
    }

    fn threshold(gray: &GrayImage) -> GrayImage {
        let (lo, hi) = gray.pixels().fold((u8::MAX, u8::MIN), |(lo, hi), p| {
            (lo.min(p[0]), hi.max(p[0]))
        });
        let cut = u16::from(lo) + (u16::from(hi) - u16::from(lo)) / 2;
        GrayImage::from_fn(gray.width(), gray.height(), |x, y| {
            image::Luma([if u16::from(gray.get_pixel(x, y)[0]) < cut {
                0
            } else {
                255
            }])
        })
    }

    fn close_dark(gray: &GrayImage, radius: u32) -> GrayImage {
        let grown = filter(gray, radius, |a, b| a.min(b));
        filter(&grown, radius, |a, b| a.max(b))
    }

    fn filter(gray: &GrayImage, radius: u32, pick: fn(u8, u8) -> u8) -> GrayImage {
        let pass = |src: &GrayImage, horizontal: bool| {
            let (w, h) = src.dimensions();
            GrayImage::from_fn(w, h, |x, y| {
                let (c, max) = if horizontal { (x, w) } else { (y, h) };
                let from = c.saturating_sub(radius);
                let to = (c + radius).min(max - 1);
                image::Luma([(from..=to).fold(src.get_pixel(x, y)[0], |acc, i| {
                    let v = if horizontal {
                        src.get_pixel(i, y)[0]
                    } else {
                        src.get_pixel(x, i)[0]
                    };
                    pick(acc, v)
                })])
            })
        };
        let across = pass(gray, true);
        pass(&across, false)
    }

    pub(super) fn read_rqrr(gray: &GrayImage) -> Option<String> {
        let (w, h) = gray.dimensions();
        let mut prepared =
            rqrr::PreparedImage::prepare_from_greyscale(w as usize, h as usize, |x, y| {
                gray.get_pixel(x as u32, y as u32)[0]
            });
        prepared
            .detect_grids()
            .into_iter()
            .find_map(|grid| grid.decode().ok().map(|(_, text)| text))
    }

    pub(super) fn read_zxing(gray: &GrayImage) -> Option<String> {
        let (w, h) = gray.dimensions();
        rxing::helpers::detect_in_luma(
            gray.as_raw().clone(),
            w,
            h,
            Some(rxing::BarcodeFormat::QR_CODE),
        )
        .ok()
        .map(|found| found.getText().to_string())
    }
}

#[cfg(all(test, not(any(target_os = "android", target_os = "ios"))))]
mod tests {
    use super::decode_qr_image;

    const DOTTED: &str = "https://zafe.cash/join#zafe-invite-v3:1d0a93015c486a3b718935d46114733a0b07f030b77deab4a77f61db97e55c0f0116687474703a2f2f3132372e302e302e313a3338383030";

    const ADDRESS: &str =
        "turegtest1r9mkaft588f84h32nk44szqaa7vvsl4m3ywnn6hw8fnylca6j738560q88l4s5ucwzus2rd65vk2nwqm85qkjy2e";

    #[test]
    fn junk_is_not_a_code() {
        assert_eq!(decode_qr_image(vec![1, 2, 3]), None);
    }

    #[test]
    fn short_frames_are_refused() {
        assert_eq!(super::decode_qr_frame(vec![0; 10], 4, 4, 16), None);
    }

    #[test]
    fn reads_the_phone_dotted_style() {
        let png = include_bytes!("qr_dotted.png").to_vec();
        assert_eq!(decode_qr_image(png).as_deref(), Some(DOTTED));
    }

    #[test]
    fn both_readers_read_the_address_at_the_size_of_a_short_phone() {
        let shown = image::load_from_memory(include_bytes!("qr_receive_short.png")).unwrap();
        let shown = shown.to_luma8();
        for reader in [super::reader::read_rqrr, super::reader::read_zxing] {
            assert_eq!(reader(&shown).as_deref(), Some(ADDRESS));
        }
        let png = include_bytes!("qr_receive_short.png").to_vec();
        assert_eq!(decode_qr_image(png).as_deref(), Some(ADDRESS));
    }

    #[test]
    fn reads_the_vault_address_from_the_receive_page() {
        let png = include_bytes!("qr_receive.png").to_vec();
        assert_eq!(decode_qr_image(png).as_deref(), Some(ADDRESS));
    }
}
