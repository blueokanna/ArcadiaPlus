use corduit::engine::config::{Config, OutboundConfig, OutboundType, RuleConfig, RuleType};
use corduit::engine::routing::{
    Router, proxy_mode, set_runtime_proxy_mode, set_runtime_rule_providers,
};
use corduit::engine::rule_provider::{
    RuleMatchInput, RuleProvider, RuleProviderBehavior, RuleProviderConfig,
};
use parking_lot::RwLock;
use std::sync::Arc;

// Exercise the serialized provider contract shared by both core versions.
fn file_provider(
    name: &str,
    path: &std::path::Path,
    behavior: RuleProviderBehavior,
) -> RuleProviderConfig {
    let document = format!(
        r#"{{"type":"file","name":{},"behavior":"{}","path":{},"interval":86400}}"#,
        nextjson::to_string(&name).unwrap(),
        behavior.as_str(),
        nextjson::to_string(&path.to_str().unwrap()).unwrap()
    );
    nextjson::from_str(&document).unwrap()
}

#[test]
fn bilibili_domain_set_routes_direct_without_overriding_prior_rejections() {
    let file = std::env::temp_dir().join(format!(
        "arcadia-domain-routing-{}.rules",
        std::process::id()
    ));
    std::fs::write(&file, "+.bilibili.com\n+.bilivideo.com\n+.biliapi.net\n").unwrap();
    struct Cleanup(std::path::PathBuf);
    impl Drop for Cleanup {
        fn drop(&mut self) {
            set_runtime_rule_providers(Vec::new());
            set_runtime_proxy_mode(proxy_mode::CONFIG);
            let _ = std::fs::remove_file(&self.0);
        }
    }
    let _cleanup = Cleanup(file.clone());
    set_runtime_rule_providers(vec![file_provider(
        "cn",
        &file,
        RuleProviderBehavior::Domain,
    )]);
    set_runtime_proxy_mode(proxy_mode::RULE);
    let config = Config {
        outbounds: vec![
            outbound("Domestic", OutboundType::Selector),
            outbound("DIRECT", OutboundType::Direct),
            outbound("REJECT", OutboundType::Reject),
            outbound("PROXY", OutboundType::Socks5),
            outbound("GLOBAL", OutboundType::Selector),
        ],
        rules: vec![
            RuleConfig {
                rule_type: RuleType::DomainSuffix,
                payload: "ads.bilibili.com".into(),
                outbound: "REJECT".into(),
                ..RuleConfig::default()
            },
            RuleConfig {
                rule_type: RuleType::RuleSet,
                payload: "cn".into(),
                outbound: "DIRECT".into(),
                ..RuleConfig::default()
            },
            RuleConfig {
                rule_type: RuleType::Match,
                outbound: "PROXY".into(),
                ..RuleConfig::default()
            },
        ],
        ..Config::default()
    };
    let router = Router::new(Arc::new(RwLock::new(config))).unwrap();
    let route = |domain| {
        router.match_outbound(
            Some(domain),
            Some("203.0.113.1".parse().unwrap()),
            Some(443),
            None,
        )
    };
    assert_eq!(route("api.bilibili.com"), "DIRECT");
    assert_eq!(route("video.bilivideo.com"), "DIRECT");
    assert_eq!(route("ads.bilibili.com"), "REJECT");
    assert_eq!(route("bilibili.com.evil.test"), "PROXY");
    assert_eq!(route("example.net"), "PROXY");
    set_runtime_proxy_mode(proxy_mode::GLOBAL);
    for domain in ["api.bilibili.com", "ads.bilibili.com", "weixin.qq.com"] {
        assert_eq!(route(domain), "GLOBAL");
    }
    set_runtime_proxy_mode(proxy_mode::RULE);
    assert_eq!(route("api.bilibili.com"), "DIRECT");
    assert_eq!(route("ads.bilibili.com"), "REJECT");

    let empty = Router::new(Arc::new(RwLock::new(Config::default()))).unwrap();
    set_runtime_proxy_mode(proxy_mode::GLOBAL);
    assert_eq!(
        empty.match_outbound(Some("example.com"), None, Some(443), None),
        "REJECT"
    );
}

fn outbound(tag: &str, outbound_type: OutboundType) -> OutboundConfig {
    OutboundConfig {
        tag: tag.into(),
        outbound_type,
        server: None,
        port: None,
        options: Default::default(),
    }
}

#[test]
#[ignore = "requires METACUBEX_FIXTURE_DIR with the geosite-cn and geoip-cn MRS snapshots"]
fn published_mrs_sets_match_domestic_domains_and_both_address_families() {
    let root = std::path::PathBuf::from(std::env::var_os("METACUBEX_FIXTURE_DIR").unwrap());
    let load = |name: &str, behavior| {
        let provider = RuleProvider::new(file_provider(name, &root.join(name), behavior));
        provider.load().unwrap();
        provider
    };
    let domains = load("geosite-cn.mrs", RuleProviderBehavior::Domain);
    for (domain, expected) in [
        ("api.bilibili.com", true),
        ("weixin.qq.com", true),
        ("bilibili.com.example.net", false),
    ] {
        assert_eq!(
            domains.matches(&RuleMatchInput {
                domain: Some(domain),
                ..Default::default()
            }),
            expected,
            "{domain}"
        );
    }
    let ips = load("geoip-cn.mrs", RuleProviderBehavior::IpCidr);
    for (ip, expected) in [
        ("223.5.5.5", true),
        ("2400:3200::1", true),
        ("1.1.1.1", false),
        ("2606:4700:4700::1111", false),
    ] {
        assert_eq!(
            ips.matches(&RuleMatchInput {
                dst_ip: Some(ip.parse().unwrap()),
                ..Default::default()
            }),
            expected,
            "{ip}"
        );
    }
}
