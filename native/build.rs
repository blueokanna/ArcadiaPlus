use std::{
    env, fs,
    path::{Path, PathBuf},
};

const STAGES: [(naga::ShaderStage, &str); 2] = [
    (naga::ShaderStage::Vertex, "vertex"),
    (naga::ShaderStage::Fragment, "fragment"),
];

fn main() {
    let canvas = shader_source("canvas");
    let (module, info) = validate_shader(&format!("{canvas}\n{}", shader_source("vulkan")));
    let out = PathBuf::from(env::var_os("OUT_DIR").expect("Cargo output directory"));
    service_marks(&out);
    let options = naga::back::spv::Options {
        flags: naga::back::spv::WriterFlags::empty(),
        ..Default::default()
    };
    for (stage, entry) in STAGES {
        let pipeline = naga::back::spv::PipelineOptions {
            shader_stage: stage,
            entry_point: entry.into(),
        };
        let words = naga::back::spv::write_vec(&module, &info, &options, Some(&pipeline))
            .expect("emit Vulkan shader");
        let bytes: Vec<_> = words.into_iter().flat_map(u32::to_le_bytes).collect();
        fs::write(out.join(format!("{entry}.spv")), bytes).expect("write Vulkan shader");
    }
    #[cfg(feature = "experimental-opengl")]
    opengl_shaders(&out, &canvas);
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
            let lipo = || {
                if cfg!(target_os = "macos") {
                    let mut command = std::process::Command::new("xcrun");
                    command.arg("lipo");
                    command
                } else {
                    std::process::Command::new("llvm-lipo")
                }
            };
            let architectures = lipo()
                .arg("-archs")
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
                let status = lipo()
                    .args(["-thin", arch])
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

fn shader_source(name: &str) -> String {
    let path = format!("src/renderer/{name}.wgsl");
    println!("cargo:rerun-if-changed={path}");
    fs::read_to_string(path).expect("read UI shader")
}

fn validate_shader(source: &str) -> (naga::Module, naga::valid::ModuleInfo) {
    let module = naga::front::wgsl::parse_str(source)
        .unwrap_or_else(|error| panic!("{}", error.emit_to_string(source)));
    let info = naga::valid::Validator::new(
        naga::valid::ValidationFlags::all(),
        naga::valid::Capabilities::IMMEDIATES,
    )
    .validate(&module)
    .unwrap_or_else(|error| panic!("{}", error.emit_to_string(source)));
    (module, info)
}

#[cfg(feature = "experimental-opengl")]
fn opengl_shaders(out: &Path, canvas: &str) {
    use naga::back::glsl::{Options, PipelineOptions, Version, Writer, WriterFlags};

    const TEXTURE_WIDTH: u32 = 1024;
    let backend = shader_source("opengl");
    let source = format!("const texture_width = {TEXTURE_WIDTH}u;\n{canvas}\n{backend}");
    let (module, info) = validate_shader(&source);
    let options = Options {
        version: Version::Desktop(330),
        writer_flags: WriterFlags::empty(),
        ..Options::default()
    };
    let mut samplers = Vec::new();
    let mut immediates = Vec::new();
    for (stage, entry) in STAGES {
        let mut source = String::new();
        let pipeline = PipelineOptions {
            shader_stage: stage,
            entry_point: entry.into(),
            multiview: None,
        };
        let reflection = Writer::new(
            &mut source,
            &module,
            &info,
            &options,
            &pipeline,
            Default::default(),
        )
        .expect("create OpenGL shader writer")
        .write()
        .expect("emit OpenGL shader");
        fs::write(out.join(format!("{entry}.glsl")), source).expect("write OpenGL shader");
        samplers.extend(
            reflection
                .texture_mapping
                .into_iter()
                .map(|(name, mapping)| {
                    let binding = module.global_variables[mapping.texture]
                        .binding
                        .as_ref()
                        .expect("texture binding");
                    (name, binding.binding)
                }),
        );
        immediates.extend(
            reflection
                .immediates_items
                .into_iter()
                .map(|value| (value.access_path, value.offset)),
        );
    }
    samplers.sort_unstable();
    samplers.dedup();
    immediates.sort_unstable();
    immediates.dedup();
    let bindings = format!(
        "const TEXTURE_WIDTH: u32 = {TEXTURE_WIDTH};\nconst SAMPLERS: &[(&str, u32)] = &{samplers:?};\nconst CONSTANTS: &[(&str, u32)] = &{immediates:?};\n"
    );
    fs::write(out.join("gl_bindings.rs"), bindings).expect("write OpenGL shader bindings");
}

fn service_marks(out: &Path) {
    use png::{ColorType, Transformations};
    use std::borrow::Cow;
    use std::io::BufReader;

    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../assets/service_marks");
    for name in [
        "disney", "google", "github", "gemini", "claude", "muse", "youtube", "chatgpt",
    ] {
        let path = dir.join(format!("{name}.png"));
        println!("cargo:rerun-if-changed={}", path.display());
        let mut decoder = png::Decoder::new(BufReader::new(
            fs::File::open(path).expect("open service mark"),
        ));
        decoder.set_transformations(Transformations::normalize_to_color8());
        let mut reader = decoder.read_info().expect("read service mark");
        let mut pixels = vec![0; reader.output_buffer_size().expect("service mark size")];
        let info = reader.next_frame(&mut pixels).expect("decode service mark");
        assert!(matches!(info.width, 32 | 64) && info.width == info.height);
        let pixels = &pixels[..info.buffer_size()];
        let rgba: Cow<'_, [u8]> = match info.color_type {
            ColorType::Rgba => Cow::Borrowed(pixels),
            ColorType::Rgb => Cow::Owned(
                pixels
                    .chunks_exact(3)
                    .flat_map(|rgb| [rgb[0], rgb[1], rgb[2], 255])
                    .collect(),
            ),
            ColorType::GrayscaleAlpha => Cow::Owned(
                pixels
                    .chunks_exact(2)
                    .flat_map(|ga| [ga[0], ga[0], ga[0], ga[1]])
                    .collect(),
            ),
            ColorType::Grayscale => Cow::Owned(
                pixels
                    .iter()
                    .flat_map(|&gray| [gray, gray, gray, 255])
                    .collect(),
            ),
            ColorType::Indexed => unreachable!("PNG expansion converts indexed service marks"),
        };
        fs::write(out.join(format!("{name}.rgba")), rgba.as_ref())
            .expect("write service mark pixels");
    }
}
