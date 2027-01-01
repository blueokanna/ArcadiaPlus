use courierust::courierust_tls::x509::{
    hostname_matches, parse_certificate, parse_pem_certificates, validate_chain, RootStore,
};

// The fixture contains only synthetic public certificates. Each set of six
// uses the same public key and subject as the trusted anchor. Only the
// permitted namespace is usable at the selected verification time.
#[test]
fn both_anchor_and_cross_certificate_constraints_are_enforced() {
    let certs = parse_pem_certificates(include_str!("cross_signed.pem")).unwrap();
    assert_eq!(certs.len(), 18);
    let now = parse_certificate(&certs[0]).unwrap().not_before + 172_800;
    for (index, case) in [
        "not ca",
        "usage",
        "path length",
        "excluded",
        "permitted",
        "expired",
    ]
    .into_iter()
    .enumerate()
    {
        for local in [true, false] {
            let mut chain = certs[..3].to_vec();
            let mut trust = RootStore::new();
            if local {
                trust.add_der(certs[6 + index].clone());
            } else {
                trust.add_der(certs[3].clone());
                chain[2] = certs[12 + index].clone();
            }
            assert_eq!(
                validate_chain(&trust, &chain, now).is_ok(),
                case == "permitted",
                "{case}, local={local}"
            );
        }
    }
}

#[test]
fn cross_signed_ca_needs_an_existing_matching_anchor() {
    let certs = parse_pem_certificates(include_str!("cross_signed.pem")).unwrap();
    let chain = &certs[..3];
    let leaf = parse_certificate(&chain[0]).unwrap();
    let now = leaf.not_before + 3600;
    let trust = |index: usize| {
        let mut store = RootStore::new();
        store.add_der(certs[index].clone());
        store
    };
    assert!(hostname_matches(
        "edge.example",
        &leaf.dns_names,
        &leaf.ip_names
    ));
    assert!(!hostname_matches(
        "other.example",
        &leaf.dns_names,
        &leaf.ip_names
    ));
    assert!(validate_chain(&RootStore::new(), chain, now).is_err());
    assert!(validate_chain(&trust(4), chain, now).is_err());
    assert!(validate_chain(&trust(5), chain, now).is_ok());
    let anchor = trust(3);
    assert!(validate_chain(&anchor, &chain[..2], now).is_ok());
    assert!(validate_chain(&anchor, chain, now).is_ok());
    assert!(validate_chain(&anchor, chain, leaf.not_after + 1).is_err());
    assert!(validate_chain(&anchor, &chain[2..], now).is_err());
    for position in 0..2 {
        let mut changed = chain.to_vec();
        *changed[position].last_mut().unwrap() ^= 1;
        assert!(validate_chain(&anchor, &changed, now).is_err());
    }
}
