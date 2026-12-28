use corduit::engine::script::ProfileScript;

const GUEST: &[u8] = include_bytes!("../../assets/profile-js.wasm");

#[test]
fn quickjs_runs_only_inside_a_fresh_wasm_store() {
    let guest = ProfileScript::compile(GUEST).unwrap();
    let apply = |script: &str| {
        let source = format!(
            r#"{{"args":["{}",{},{{"rules":["MATCH,DIRECT"]}}]}}"#,
            format_args!("{:016x}{}", 1_700_000_000_123_000_000u64, "12".repeat(96)),
            nextjson::to_string(script).unwrap()
        );
        guest.apply_json(&source)
    };
    for _ in 0..2 {
        let out = apply(
            r#"const main = async config => {
            if (globalThis.seen || typeof fetch !== 'undefined') throw Error();
            globalThis.seen = true;
            await Promise.resolve();
            config.rules.unshift('DOMAIN,example.org,REJECT');
            return config;
        }"#,
        )
        .unwrap();
        assert!(out.contains("DOMAIN,example.org,REJECT"));
        assert!(!out.contains("globalThis"));
    }
    for code in [
        "export async function main(c) { console.info(c); return c; }",
        "const fn = c => c; export default fn;",
        "await Promise.resolve(); export default function(c) { return c; }",
        "function main(c) {console.log({toString(){throw Error()}});return c}",
        "function main(c) { if (Date.now() !== 1700000000123) throw Error(); return c; }",
    ] {
        assert!(apply(code).unwrap().contains("MATCH,DIRECT"));
    }
    for code in [
        "throw Error('private')",
        "function main(){ return null }",
        "function main(){return {rules:['MATCH,absent']}}",
        "async function main(){throw Error()}",
        "import value from './other.js'; export default value;",
        "export default async function(c){throw Error('private')}",
        "export default 7;",
        "function main() { return []; }",
    ] {
        assert!(apply(code).is_err());
    }
}
