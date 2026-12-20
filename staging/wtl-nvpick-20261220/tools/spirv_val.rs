// Minimal spirv-val stand-in: spirv-val [--version] [--target-env ENV] file.spv
// Built on the spirv-tools crate the wrapper already dev-depends on. Exit 0 = valid.
use spirv_tools::val::{self, Validator};
fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    if a.iter().any(|x| x == "--version") { println!("spirv-val (spirv-tools crate 0.13.3 stand-in)"); return; }
    let mut env = "vulkan1.2".to_string(); let mut file = None; let mut i = 0;
    while i < a.len() { if a[i] == "--target-env" { env = a[i + 1].clone(); i += 2; } else { file = Some(a[i].clone()); i += 1; } }
    let bytes = match file.expect("file").as_str() {
        "-" => { use std::io::Read; let mut b = Vec::new(); std::io::stdin().read_to_end(&mut b).expect("stdin"); b }
        f => std::fs::read(f).expect("read"),
    };
    let words = spirv_tools::binary::to_binary(&bytes).expect("not a multiple of 4").to_vec();
    let te: spirv_tools::TargetEnv = env.parse().expect("target env");
    match val::create(Some(te)).validate(&words, None) {
        Ok(()) => {}
        Err(e) => { eprintln!("error: {e}"); std::process::exit(1); }
    }
}
