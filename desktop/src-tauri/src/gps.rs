//! Removes GPS location from photo metadata without re-encoding, like PhotoMetadataSanitizer in the
//! macOS app: orientation and every other EXIF tag stay. Handles EXIF in JPEG (APP1), PNG (eXIf) and
//! WebP (EXIF) and drops XMP packets that carry GPS tags. EXIF that cannot be parsed is dropped whole,
//! so a location never stays behind.

const GPS_POINTER: u16 = 0x8825;

pub fn strip_gps(data: &[u8]) -> Vec<u8> {
    if data.starts_with(&[0xFF, 0xD8]) {
        jpeg(data)
    } else if data.starts_with(b"\x89PNG\r\n\x1a\n") {
        png(data)
    } else if data.len() >= 12 && &data[0..4] == b"RIFF" && &data[8..12] == b"WEBP" {
        webp(data)
    } else {
        data.to_vec()
    }
}

fn xmp_has_gps(data: &[u8]) -> bool {
    [&b"GPSLatitude"[..], b"GPSLongitude"].iter().any(|n| data.windows(n.len()).any(|w| w == *n))
}

/// Clears the GPS IFD of a TIFF block (EXIF payload) and removes its pointer from IFD0.
/// Returns false if the block is malformed.
fn strip_tiff(t: &mut [u8]) -> bool {
    let le = match t.get(0..2) {
        Some(b"II") => true,
        Some(b"MM") => false,
        _ => return false,
    };
    let u16_at = |t: &[u8], o: usize| t.get(o..o + 2).map(|b| if le { u16::from_le_bytes([b[0], b[1]]) } else { u16::from_be_bytes([b[0], b[1]]) });
    let u32_at = |t: &[u8], o: usize| {
        t.get(o..o + 4).map(|b| {
            let a = [b[0], b[1], b[2], b[3]];
            (if le { u32::from_le_bytes(a) } else { u32::from_be_bytes(a) }) as usize
        })
    };
    let Some(ifd0) = u32_at(t, 4) else { return false };
    let Some(n) = u16_at(t, ifd0).map(usize::from) else { return false };
    let entries = ifd0 + 2;
    let end = entries + n * 12;
    if t.len() < end + 4 {
        return false;
    }
    let Some(i) = (0..n).find(|i| u16_at(t, entries + i * 12) == Some(GPS_POINTER)) else { return true };
    let Some(gps) = u32_at(t, entries + i * 12 + 8) else { return false };
    if let Some(gn) = u16_at(t, gps).map(usize::from) {
        for j in 0..gn {
            let e = gps + 2 + j * 12;
            let (Some(kind), Some(count), Some(off)) = (u16_at(t, e + 2), u32_at(t, e + 4), u32_at(t, e + 8)) else { break };
            let unit = match kind { 1 | 2 | 6 | 7 => 1, 3 | 8 => 2, 4 | 9 | 11 => 4, 5 | 10 | 12 => 8, _ => 0 };
            let size = count.saturating_mul(unit);
            if size > 4 {
                if let Some(v) = t.get_mut(off..off.saturating_add(size)) {
                    v.fill(0);
                }
            }
        }
        let stop = (gps + 2 + gn * 12 + 4).min(t.len());
        t[gps..stop].fill(0);
    }
    // Drop the pointer entry: later entries and the next-IFD offset move up by one entry.
    t.copy_within(entries + (i + 1) * 12..end + 4, entries + i * 12);
    t[end - 8..end + 4].fill(0);
    let count = (n - 1) as u16;
    t[ifd0..ifd0 + 2].copy_from_slice(&if le { count.to_le_bytes() } else { count.to_be_bytes() });
    true
}

fn jpeg(d: &[u8]) -> Vec<u8> {
    let mut out = d[..2].to_vec();
    let mut i = 2;
    while i + 4 <= d.len() && d[i] == 0xFF {
        let marker = d[i + 1];
        if marker == 0xDA || marker == 0xD9 {
            break; // image data follows unchanged
        }
        if marker == 0xFF || marker == 0x01 || (0xD0..=0xD7).contains(&marker) {
            out.push(d[i]);
            i += 1;
            continue;
        }
        let len = u16::from_be_bytes([d[i + 2], d[i + 3]]) as usize;
        if len < 2 || i + 2 + len > d.len() {
            break;
        }
        let seg = &d[i..i + 2 + len];
        let body = &seg[4..];
        if marker == 0xE1 && body.starts_with(b"Exif\0\0") {
            let mut s = seg.to_vec();
            if strip_tiff(&mut s[10..]) {
                out.extend(s);
            }
        } else if !(marker == 0xE1 && body.starts_with(b"http://ns.adobe.com/xap/1.0/\0") && xmp_has_gps(body)) {
            out.extend(seg);
        }
        i += 2 + len;
    }
    out.extend(&d[i..]);
    out
}

fn png(d: &[u8]) -> Vec<u8> {
    let mut out = d[..8].to_vec();
    let mut i = 8;
    while i + 12 <= d.len() {
        let len = u32::from_be_bytes([d[i], d[i + 1], d[i + 2], d[i + 3]]) as usize;
        let Some(chunk) = d.get(i..i + 12 + len) else { break };
        let kind = &chunk[4..8];
        let body = &chunk[8..8 + len];
        if kind == b"eXIf" {
            let mut c = chunk.to_vec();
            if strip_tiff(&mut c[8..8 + len]) {
                let crc = crc32fast::hash(&c[4..8 + len]);
                c[8 + len..].copy_from_slice(&crc.to_be_bytes());
                out.extend(c);
            }
        } else if !(matches!(kind, b"iTXt" | b"tEXt") && body.starts_with(b"XML:com.adobe.xmp\0") && xmp_has_gps(body)) {
            out.extend(chunk);
        }
        i += 12 + len;
    }
    out.extend(&d[i..]);
    out
}

fn webp(d: &[u8]) -> Vec<u8> {
    let mut out = d[..12].to_vec();
    let mut i = 12;
    let mut dropped_flags = 0u8;
    while i + 8 <= d.len() {
        let len = u32::from_le_bytes([d[i + 4], d[i + 5], d[i + 6], d[i + 7]]) as usize;
        let padded = len + (len & 1);
        let Some(chunk) = d.get(i..(i + 8 + padded).min(d.len())) else { break };
        if chunk.len() < 8 + len {
            break;
        }
        match &chunk[0..4] {
            b"EXIF" => {
                let mut c = chunk.to_vec();
                let start = if c[8..].starts_with(b"Exif\0\0") { 14 } else { 8 };
                if strip_tiff(&mut c[start..8 + len]) {
                    out.extend(c);
                } else {
                    dropped_flags |= 0x08;
                }
            }
            b"XMP " if xmp_has_gps(&chunk[8..8 + len]) => dropped_flags |= 0x04,
            _ => out.extend(chunk),
        }
        i += 8 + padded;
    }
    out.extend(d.get(i..).unwrap_or(&[]));
    if dropped_flags != 0 && out.get(12..16) == Some(b"VP8X") && out.len() > 20 {
        out[20] &= !dropped_flags;
    }
    let size = (out.len() - 8) as u32;
    out[4..8].copy_from_slice(&size.to_le_bytes());
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const LAT: [u8; 4] = [0xA1, 0xB2, 0xC3, 0xD4];

    /// Little-endian TIFF: IFD0 with Orientation=6, GPS pointer and Make; GPS IFD with a latitude.
    fn tiff() -> Vec<u8> {
        let mut t = b"II*\0".to_vec();
        t.extend(8u32.to_le_bytes());
        t.extend(3u16.to_le_bytes());
        let entry = |tag: u16, kind: u16, count: u32, value: u32| [tag.to_le_bytes(), kind.to_le_bytes()].concat().into_iter().chain(count.to_le_bytes()).chain(value.to_le_bytes()).collect::<Vec<u8>>();
        t.extend(entry(0x0112, 3, 1, 6));
        t.extend(entry(GPS_POINTER, 4, 1, 50));
        t.extend(entry(0x010F, 2, 4, u32::from_le_bytes(*b"Foo\0")));
        t.extend(0u32.to_le_bytes()); // next IFD, ends at 50
        t.extend(1u16.to_le_bytes()); // GPS IFD at 50
        t.extend(entry(0x0002, 5, 3, 68)); // GPSLatitude, 3 rationals at 68
        t.extend(0u32.to_le_bytes());
        for _ in 0..6 {
            t.extend(LAT);
        }
        t
    }

    fn tags(t: &[u8]) -> Vec<(u16, u32)> {
        let n = u16::from_le_bytes([t[8], t[9]]) as usize;
        (0..n).map(|i| {
            let e = 10 + i * 12;
            (u16::from_le_bytes([t[e], t[e + 1]]), u32::from_le_bytes([t[e + 8], t[e + 9], t[e + 10], t[e + 11]]))
        }).collect()
    }

    fn has_lat(d: &[u8]) -> bool {
        d.windows(4).any(|w| w == LAT)
    }

    #[test]
    fn tiff_keeps_orientation_and_drops_location() {
        let mut t = tiff();
        assert!(has_lat(&t));
        assert!(strip_tiff(&mut t));
        assert!(!has_lat(&t));
        assert_eq!(tags(&t), vec![(0x0112, 6), (0x010F, u32::from_le_bytes(*b"Foo\0"))]);
        assert!(strip_tiff(&mut t), "no GPS left is fine");
        assert!(!strip_tiff(&mut b"II*\0\xff\xff\0\0".to_vec()), "bad offset");
    }

    #[test]
    fn jpeg_png_webp_lose_gps_but_keep_image_data() {
        let exif = [b"Exif\0\0".to_vec(), tiff()].concat();
        let xmp = b"http://ns.adobe.com/xap/1.0/\0<x:xmpmeta exif:GPSLatitude=\"52,31N\"/>".to_vec();
        let seg = |m: u8, body: &[u8]| [vec![0xFF, m], ((body.len() + 2) as u16).to_be_bytes().to_vec(), body.to_vec()].concat();
        let jpg = [vec![0xFF, 0xD8], seg(0xE1, &exif), seg(0xE1, &xmp), seg(0xDB, b"table"), vec![0xFF, 0xDA, 0, 2, 9, 9, 0xFF, 0xD9]].concat();
        let out = strip_gps(&jpg);
        assert!(!has_lat(&out) && !xmp_has_gps(&out));
        assert_eq!(tags(&out[12..]).len(), 2);
        assert!(out.ends_with(&[0xFF, 0xDB, 0, 7, b't', b'a', b'b', b'l', b'e', 0xFF, 0xDA, 0, 2, 9, 9, 0xFF, 0xD9]));

        let chunk = |k: &[u8], body: &[u8]| {
            let crc = crc32fast::hash(&[k, body].concat());
            [(body.len() as u32).to_be_bytes().to_vec(), k.to_vec(), body.to_vec(), crc.to_be_bytes().to_vec()].concat()
        };
        let png_in = [b"\x89PNG\r\n\x1a\n".to_vec(), chunk(b"IHDR", &[1; 13]), chunk(b"eXIf", &tiff()), chunk(b"IEND", b"")].concat();
        let out = strip_gps(&png_in);
        assert!(!has_lat(&out));
        assert_eq!(out.len(), png_in.len());
        let exif_at = 8 + 25;
        let len = u32::from_be_bytes(out[exif_at..exif_at + 4].try_into().unwrap()) as usize;
        let crc = u32::from_be_bytes(out[exif_at + 8 + len..exif_at + 12 + len].try_into().unwrap());
        assert_eq!(crc, crc32fast::hash(&out[exif_at + 4..exif_at + 8 + len]), "CRC recomputed");

        let wchunk = |k: &[u8], body: &[u8]| {
            let mut c = [k.to_vec(), (body.len() as u32).to_le_bytes().to_vec(), body.to_vec()].concat();
            if body.len() % 2 == 1 { c.push(0); }
            c
        };
        let body = [wchunk(b"VP8X", &[0x0C, 0, 0, 0, 0, 0, 0, 0, 0, 0]), wchunk(b"VP8L", b"pixels!"), wchunk(b"EXIF", &exif), wchunk(b"XMP ", &xmp[29..])].concat();
        let webp_in = [b"RIFF".to_vec(), ((body.len() + 4) as u32).to_le_bytes().to_vec(), b"WEBP".to_vec(), body].concat();
        let out = strip_gps(&webp_in);
        assert!(!has_lat(&out) && !xmp_has_gps(&out));
        assert_eq!(out[20], 0x08, "XMP flag cleared, EXIF flag kept");
        assert_eq!(u32::from_le_bytes(out[4..8].try_into().unwrap()) as usize, out.len() - 8);
        assert!(out.windows(7).any(|w| w == b"pixels!"));
    }

    #[test]
    fn unparsable_exif_is_dropped_and_other_formats_pass() {
        let seg = [vec![0xFF, 0xE1, 0, 12], b"Exif\0\0XX\0\0".to_vec()].concat();
        let jpg = [vec![0xFF, 0xD8], seg, vec![0xFF, 0xDA, 0, 2, 0xFF, 0xD9]].concat();
        assert_eq!(strip_gps(&jpg), vec![0xFF, 0xD8, 0xFF, 0xDA, 0, 2, 0xFF, 0xD9]);
        assert_eq!(strip_gps(b"GIF89a..."), b"GIF89a...".to_vec());
    }

    /// Real photos: `KM_GPS_SAMPLES=<dir> cargo test real_photos -- --ignored` writes each
    /// stripped photo to `<dir>/out/` for a check with exiftool.
    #[test]
    #[ignore]
    fn real_photos() {
        let dir = std::path::PathBuf::from(std::env::var("KM_GPS_SAMPLES").expect("KM_GPS_SAMPLES"));
        std::fs::create_dir_all(dir.join("out")).unwrap();
        for entry in std::fs::read_dir(&dir).unwrap().flatten().filter(|e| e.path().is_file()) {
            let out = strip_gps(&std::fs::read(entry.path()).unwrap());
            std::fs::write(dir.join("out").join(entry.file_name()), out).unwrap();
        }
    }
}
