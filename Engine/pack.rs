// SPDX-License-Identifier: MIT
//! 語の辞書 (読み TAB 表記 TAB 種類) を、ファイルのまま読める .mdict にする。build.sh が Mac の上で動かす。

use std::path::Path;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    for pair in args.chunks_exact(2) {
        let stats = mitsume_core::extra_dict::compile_file(Path::new(&pair[0]), Path::new(&pair[1])).expect("辞書を作れない");
        println!("{}: {} 語 (読めない行 {})", pair[1], stats.entry_count, stats.skipped_lines);
    }
}
