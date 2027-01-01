// ArcadiaPlus change to Courierust 1.1.4. Included in courierust_tls::x509.
// A server may append a cross-signature of an already trusted CA. Its
// issuer need not be installed when the same CA has its own local anchor.
// Only run after the normal issuer search fails. All peer links, signatures,
// key usages and validity windows have already passed. Keep the original
// path for the name-constraint checks that follow the trust decision.
fn local_cross_sign_anchor(roots: &RootStore, path: &[Certificate], now: i64) -> bool {
    let [subordinates @ .., cross] = path else {
        return false;
    };
    let Some(child) = subordinates.last() else {
        return false;
    };
    if cross.subject_der == cross.issuer_der || cross.is_ca != Some(true) {
        return false;
    }
    let below = subordinates
        .iter()
        .skip(1)
        .filter(|cert| cert.subject_der != cert.issuer_der)
        .count();
    if cross.path_len.is_some_and(|limit| below > limit as usize) {
        return false;
    }
    roots.roots().iter().any(|entry| {
        let Ok(root) = der::parse_certificate(&entry.der) else {
            return false;
        };
        root.subject_der == cross.subject_der
            && root.issuer_der == root.subject_der
            && root.spki.oid == cross.spki.oid
            && root.spki.ec_curve == cross.spki.ec_curve
            && root.spki.key == cross.spki.key
            && root.is_ca == Some(true)
            && (!usage_present(&root.key_usage) || root.key_usage.key_cert_sign)
            && !root.unknown_critical
            && now >= root.not_before
            && now <= root.not_after
            && root.path_len.map_or(true, |limit| below <= limit as usize)
            && root.name_constraints.as_ref().map_or(true, |nc| {
                subordinates
                    .iter()
                    .all(|cert| nc.permits(&cert.dns_names, &cert.ip_names, cert.has_other_sans))
            })
            && verify_cert_signature(child, &root.spki)
    })
}
