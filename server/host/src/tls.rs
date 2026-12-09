//! TLS for what the host connects to (a `Tcp` connection, Postgres, an HTTP server): rustls, with
//! ring, checking certificates against the web's certificate authorities (webpki-roots). And for
//! what connects to it: the server's own certificate (`--tls-cert`, `--tls-key`), `server_config`.

use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, PrivateKeyDer};
use std::path::Path;
use std::sync::{Arc, OnceLock};

fn config() -> rustls::ClientConfig {
    let roots = rustls::RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    rustls::ClientConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .with_safe_default_protocol_versions()
        .expect("rustls's default protocol versions")
        .with_root_certificates(roots)
        .with_no_client_auth()
}

/// The client configuration every TLS connection uses.
pub fn client_config() -> Arc<rustls::ClientConfig> {
    static CONFIG: OnceLock<Arc<rustls::ClientConfig>> = OnceLock::new();
    CONFIG.get_or_init(|| Arc::new(config())).clone()
}

/// The same, saying it speaks HTTP/1.1 (ALPN): `Http`'s requests (`client`).
pub fn http_config() -> Arc<rustls::ClientConfig> {
    static CONFIG: OnceLock<Arc<rustls::ClientConfig>> = OnceLock::new();
    CONFIG
        .get_or_init(|| {
            let mut config = config();
            config.alpn_protocols = vec![b"http/1.1".to_vec()];
            Arc::new(config)
        })
        .clone()
}

/// The server's TLS (`--tls-cert`, `--tls-key`): the certificate's chain and its key, PEM files as
/// mkcert, certbot or openssl write them, read once as the server starts. It speaks HTTP/1.1 (ALPN),
/// as the server does.
pub fn server_config(cert: &Path, key: &Path) -> Result<Arc<rustls::ServerConfig>, String> {
    let chain = CertificateDer::pem_file_iter(cert)
        .and_then(|certs| certs.collect::<Result<Vec<_>, _>>())
        .map_err(|why| format!("--tls-cert {}: {why}", cert.display()))?;
    if chain.is_empty() {
        return Err(format!("--tls-cert {}: no certificate in it", cert.display()));
    }
    let private = PrivateKeyDer::from_pem_file(key)
        .map_err(|why| format!("--tls-key {}: {why}", key.display()))?;
    let mut config = rustls::ServerConfig::builder_with_provider(Arc::new(
        rustls::crypto::ring::default_provider(),
    ))
    .with_safe_default_protocol_versions()
    .expect("rustls's default protocol versions")
    .with_no_client_auth()
    .with_single_cert(chain, private)
    .map_err(|why| format!("--tls-cert and --tls-key don't go together: {why}"))?;
    config.alpn_protocols = vec![b"http/1.1".to_vec()];
    Ok(Arc::new(config))
}
