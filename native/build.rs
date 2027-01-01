use std::{env, fs, path::PathBuf};

fn main() {
    const SHADER: &str = "src/renderer/canvas.wgsl";
    println!("cargo:rerun-if-changed={SHADER}");
    let source = fs::read_to_string(SHADER).expect("read UI shader");
    let module = naga::front::wgsl::parse_str(&source)
        .unwrap_or_else(|error| panic!("{}", error.emit_to_string(&source)));
    let info = naga::valid::Validator::new(
        naga::valid::ValidationFlags::all(),
        naga::valid::Capabilities::IMMEDIATES,
    )
    .validate(&module)
    .expect("validate UI shader");
    let out = PathBuf::from(env::var_os("OUT_DIR").expect("Cargo output directory"));
    let options = naga::back::spv::Options {
        flags: naga::back::spv::WriterFlags::empty(),
        ..Default::default()
    };
    for (stage, entry) in [
        (naga::ShaderStage::Vertex, "vertex"),
        (naga::ShaderStage::Fragment, "fragment"),
    ] {
        let pipeline = naga::back::spv::PipelineOptions {
            shader_stage: stage,
            entry_point: entry.into(),
        };
        let words = naga::back::spv::write_vec(&module, &info, &options, Some(&pipeline))
            .expect("emit Vulkan shader");
        let bytes: Vec<_> = words.into_iter().flat_map(u32::to_le_bytes).collect();
        fs::write(out.join(format!("{entry}.spv")), bytes).expect("write Vulkan shader");
    }
    match env::var("CARGO_CFG_TARGET_OS").as_deref() {
        Ok("android") => println!("cargo:rustc-link-arg-cdylib=-Wl,-z,max-page-size=16384"),
        Ok("macos") if env::var_os("CARGO_FEATURE_DESKTOP").is_some() => {
            println!("cargo:rerun-if-env-changed=ARCADIA_MOLTENVK_DIR");
            let library = env::var_os("ARCADIA_MOLTENVK_DIR")
                .map(PathBuf::from)
                .unwrap_or_else(|| {
                    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
                        .join("ios/vendor/MoltenVK.xcframework/macos-arm64_x86_64")
                })
                .join("libMoltenVK.a");
            assert!(
                library.is_file(),
                "Run bash native/ios/fetch-moltenvk.sh to install the macOS Vulkan implementation"
            );
            println!("cargo:rerun-if-changed={}", library.display());
            let arch = if env::var("CARGO_CFG_TARGET_ARCH").as_deref() == Ok("aarch64") {
                "arm64"
            } else {
                "x86_64"
            };
            let architectures = std::process::Command::new("xcrun")
                .args(["lipo", "-archs"])
                .arg(&library)
                .output()
                .expect("read the macOS MoltenVK architectures");
            let values = String::from_utf8_lossy(&architectures.stdout);
            assert!(
                architectures.status.success()
                    && values.split_whitespace().any(|value| value == arch),
                "MoltenVK has no {arch} slice"
            );
            let thin = out.join("libMoltenVK.a");
            if values.split_whitespace().count() == 1 {
                fs::copy(&library, &thin).expect("stage MoltenVK for the Rust linker");
            } else {
                let status = std::process::Command::new("xcrun")
                    .args(["lipo", "-thin", arch])
                    .arg(&library)
                    .arg("-output")
                    .arg(&thin)
                    .status()
                    .expect("select the macOS MoltenVK slice");
                assert!(status.success(), "could not extract MoltenVK for {arch}");
            }
            println!("cargo:rustc-link-search=native={}", out.display());
            println!("cargo:rustc-link-lib=static=MoltenVK");
            for framework in [
                "Metal",
                "QuartzCore",
                "Foundation",
                "CoreGraphics",
                "IOSurface",
                "IOKit",
            ] {
                println!("cargo:rustc-link-lib=framework={framework}");
            }
            println!("cargo:rustc-link-lib=c++");
        }
        _ => {}
    }
}
