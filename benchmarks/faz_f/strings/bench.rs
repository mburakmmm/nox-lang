use std::env;
use std::time::Instant;

fn report(name: &str, t0: Instant, chk: i64) {
    let dt = t0.elapsed().as_secs_f64() * 1000.0;
    println!("BENCH\t{}\t{:.6}\t{}", name, dt, chk);
}

fn main() {
    let sc: i64 = env::args()
        .nth(1)
        .and_then(|s| s.parse::<i64>().ok())
        .filter(|&v| v > 0)
        .unwrap_or(1);
    let n1m = (1_000_000 * sc) as usize;
    let n300k = (300_000 * sc) as usize;
    let n500k = 500_000 * sc;
    let n2m = 2_000_000 * sc;

    let mut t0 = Instant::now();
    let mut acc = String::new();
    for _ in 0..n1m {
        acc.push('a');
    }
    report("str_concat_plus_1m", t0, acc.len() as i64);

    t0 = Instant::now();
    let parts: Vec<String> = (0..n300k).map(|i| i.to_string()).collect();
    let joined = parts.join(",");
    report("str_join_300k", t0, joined.len() as i64);

    t0 = Instant::now();
    let mut fsum: i64 = 0;
    for i in 0..n500k {
        let fs = format!("user_{}:val={}", i, i * 3);
        fsum = (fsum + fs.len() as i64) & 0x3FFFFFFF;
    }
    report("str_fstring_500k", t0, fsum);

    let ascii_s = "abcdefghij".repeat(1000);
    let ab = ascii_s.as_bytes();
    let alen = ab.len() as i64;
    t0 = Instant::now();
    let mut isum: i64 = 0;
    for i in 0..n2m {
        if ab[((i * 7919) % alen) as usize] == b'a' {
            isum += 1;
        }
    }
    report("str_index_ascii_2m", t0, isum);

    let utf8_s = "ğüşöçıİ🚀".repeat(1250);
    t0 = Instant::now();
    let mut iu: i64 = 0;
    for _ in 0..(50 * sc) {
        for ch in utf8_s.chars() {
            if ch == 'ğ' {
                iu += 1;
            }
        }
    }
    report("str_iter_utf8_500k", t0, iu);

    t0 = Instant::now();
    let sp: Vec<&str> = joined.split(',').collect();
    let rp = joined.replace("12", "XY");
    let up = rp.to_uppercase();
    let lo = up.to_lowercase();
    let fd = lo.find("xy").map(|x| x as i64).unwrap_or(-1);
    report("str_ops_large_text", t0, sp.len() as i64 + lo.len() as i64 + fd);
}
