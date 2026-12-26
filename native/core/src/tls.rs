//! TLS for an `https://` server (D-165): rustls with ring, as the server's host has it (TLS 1.3 and
//! 1.2, the name asked for by SNI, ALPN's `http/1.1`, sessions resumed), each server's certificate
//! checked by the phone's own verifier, as its browser checks it:
//!
//! - **Android**: its trust manager, through JNI (rustls-platform-verifier's Kotlin half, a dex of the
//!   APK's): the system's certificate authorities and those its owner installed, revocation as
//!   Android checks it. The shell gives it the app's context first (`android_context`, from
//!   `Rocx.files`).
//! - **iOS and the Mac**: Apple's Security framework (`SecTrust`): the system's roots and the trust
//!   settings, a simulator's `xcrun simctl keychain … add-root-cert` too.
//! - **Linux** (the tests): the system's roots (`/etc/ssl`).
//!
//! An app may trust certificate authorities of its own beside the phone's (`trust`: rocx build's
//! `--trust ca.pem`), as Android's network security config lets an app: a test server's, or a
//! company's own. A certificate neither trusts is refused, and the request fails, saying why in
//! plain words (`said`); nothing is sent to that server. There is no way to accept one anyway.

use std::sync::{Arc, Mutex};

use rustls::client::WebPkiServerVerifier;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::CryptoProvider;
use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{
    CertificateError, ClientConfig, DigitallySignedStruct, Error, RootCertStore, SignatureScheme,
};

/// The app's own certificate authorities (`trust`), and the configuration every connection uses,
/// made at the first (made again once `trust` adds one).
static OWN: Mutex<Vec<CertificateDer<'static>>> = Mutex::new(Vec::new());
static CONFIG: Mutex<Option<Arc<ClientConfig>>> = Mutex::new(None);

/// Trusts the certificate authorities in `pem` (one or more `CERTIFICATE` blocks) beside the phone's,
/// for every connection from now on. The shell calls it before the app starts, with what the app
/// was built with (Android's `assets/rocx/trust.pem`, iOS's bundle's `trust.pem`). How many it read;
/// none is an error.
pub fn trust(pem: &[u8]) -> Result<usize, String> {
    let certificates: Vec<CertificateDer<'static>> = CertificateDer::pem_slice_iter(pem)
        .collect::<Result<_, _>>()
        .map_err(|why| format!("not a PEM certificate: {why}"))?;
    if certificates.is_empty() {
        return Err(
            "no certificate in it (a PEM file's `-----BEGIN CERTIFICATE-----` block)".into()
        );
    }
    // Each must be a certificate rustls can trust as a root.
    let mut roots = RootCertStore::empty();
    for each in &certificates {
        roots
            .add(each.clone())
            .map_err(|why| format!("a certificate that can't be a root: {why}"))?;
    }
    let count = certificates.len();
    OWN.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).extend(certificates);
    *CONFIG.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = None;
    Ok(count)
}

/// The configuration every TLS connection uses.
pub fn config() -> Arc<ClientConfig> {
    let mut config = CONFIG.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if let Some(config) = config.as_ref() {
        return config.clone();
    }
    let own = OWN.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone();
    let made = Arc::new(make(own));
    *config = Some(made.clone());
    made
}

fn provider() -> Arc<CryptoProvider> {
    Arc::new(rustls::crypto::ring::default_provider())
}

fn make(own: Vec<CertificateDer<'static>>) -> ClientConfig {
    let provider = provider();
    let own = (!own.is_empty()).then(|| {
        let mut roots = RootCertStore::empty();
        roots.add_parsable_certificates(own);
        WebPkiServerVerifier::builder_with_provider(Arc::new(roots), provider.clone())
            .build()
            .map_err(|why| Error::General(format!("the app's own certificate authorities: {why}")))
    });
    let verifier = Verifier {
        platform: rustls_platform_verifier::Verifier::new(provider.clone()),
        own,
        provider: provider.clone(),
    };
    let mut config = ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .expect("rustls's default protocol versions")
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(verifier))
        .with_no_client_auth();
    config.alpn_protocols = vec![b"http/1.1".to_vec()];
    config
}

/// The phone's verifier, and the app's own certificate authorities beside it: a certificate either
/// trusts is trusted.
#[derive(Debug)]
struct Verifier {
    platform: Result<rustls_platform_verifier::Verifier, Error>,
    own: Option<Result<Arc<WebPkiServerVerifier>, Error>>,
    provider: Arc<CryptoProvider>,
}

impl Verifier {
    fn platform(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        name: &ServerName<'_>,
        ocsp: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, Error> {
        #[cfg(target_os = "android")]
        if !android::ready() {
            // Without the app's context the verifier's JNI calls would fail (and its library panic).
            return Err(Error::General("the phone's certificate check isn't set up (the shell gave rocx-native no context: `Rocx.files`)".into()));
        }
        match &self.platform {
            Ok(platform) => platform.verify_server_cert(end_entity, intermediates, name, ocsp, now),
            Err(why) => Err(why.clone()),
        }
    }
}

impl ServerCertVerifier for Verifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        name: &ServerName<'_>,
        ocsp: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, Error> {
        let Some(own) = &self.own else {
            return self.platform(end_entity, intermediates, name, ocsp, now);
        };
        // The app's own first: no call into the platform for a certificate the app names itself.
        let own = own
            .as_ref()
            .map_err(Clone::clone)
            .and_then(|own| own.verify_server_cert(end_entity, intermediates, name, ocsp, now));
        let Err(own) = own else { return own };
        match self.platform(end_entity, intermediates, name, ocsp, now) {
            Ok(verified) => Ok(verified),
            // Neither knows who signed it: the phone's reason, which may say more (Apple's words).
            Err(platform)
                if self.platform.is_ok()
                    && matches!(
                        own,
                        Error::InvalidCertificate(CertificateError::UnknownIssuer)
                    ) =>
            {
                Err(platform)
            }
            // One the app's own authority signed, wrong otherwise (another name, expired), or a phone
            // with no verifier of its own (a Linux without roots): the app's reason.
            Err(_) => Err(own),
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        signed: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        rustls::crypto::verify_tls12_signature(
            message,
            cert,
            signed,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        signed: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        rustls::crypto::verify_tls13_signature(
            message,
            cert,
            signed,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.provider.signature_verification_algorithms.supported_schemes()
    }
}

/// Why a TLS connection to `host` failed, in plain words: a refused certificate's reason first.
pub fn said(error: &Error, host: &str) -> String {
    match error {
        Error::InvalidCertificate(why) => {
            format!("{host}'s certificate was refused: {}", refused(why))
        }
        Error::AlertReceived(alert) => format!("{host} ended the TLS handshake ({alert:?})"),
        Error::NoApplicationProtocol => format!("{host} doesn't speak HTTP/1.1 over TLS"),
        other => format!("TLS with {host}: {other}"),
    }
}

/// An I/O error from TLS's handshake, said as `said` says a TLS one (rustls's errors come wrapped),
/// and, for a refused certificate, the log's line, which tells the app's developer what to do.
pub fn said_io(error: &std::io::Error, host: &str) -> (String, Option<String>) {
    match error.get_ref().and_then(|inner| inner.downcast_ref::<Error>()) {
        Some(tls) => {
            let said = said(tls, host);
            let logged = match tls {
                Error::InvalidCertificate(why) if unknown(why) => Some(format!(
                    "{said}: to trust a private authority, install it on the phone, or build the app with `--trust ca.pem`"
                )),
                Error::InvalidCertificate(_) => Some(said.clone()),
                _ => None,
            };
            (said, logged)
        }
        None if error.kind() == std::io::ErrorKind::UnexpectedEof => (
            format!(
                "TLS with {host}: the server closed the connection in the handshake (does it speak HTTPS on that port?)"
            ),
            None,
        ),
        None => (format!("TLS with {host}: {error}"), None),
    }
}

/// A certificate no authority the phone trusts signed: rustls's `UnknownIssuer` (Android's says so
/// too), or Apple's `errSecNotTrusted` (-67843), which rustls-platform-verifier passes on in Apple's
/// words.
fn unknown(why: &CertificateError) -> bool {
    match why {
        CertificateError::UnknownIssuer => true,
        CertificateError::Other(other) => other.to_string().ends_with(": -67843"),
        _ => false,
    }
}

fn refused(why: &CertificateError) -> String {
    match why {
        why if unknown(why) => "no certificate authority this phone trusts signed it (a self-signed certificate, or a private authority's)".into(),
        CertificateError::Expired | CertificateError::ExpiredContext { .. } => "it has expired".into(),
        CertificateError::NotValidYet | CertificateError::NotValidYetContext { .. } => "it isn't valid yet (is the phone's clock right?)".into(),
        CertificateError::NotValidForName => "it is for another name".into(),
        CertificateError::NotValidForNameContext { presented, .. } => {
            // rustls's names are `DnsName("acme.example")`: the name alone.
            let names: Vec<&str> = presented.iter().map(|each| each.split_once('"').and_then(|(_, rest)| rest.rsplit_once('"')).map_or(each.as_str(), |(name, _)| name)).collect();
            if names.is_empty() { "it names no server".into() } else { format!("it is for another name ({})", names.join(", ")) }
        }
        CertificateError::Revoked => "it has been revoked".into(),
        CertificateError::BadSignature => "its signature is wrong".into(),
        CertificateError::InvalidPurpose | CertificateError::InvalidPurposeContext { .. } => "it isn't for a server".into(),
        // The phone's reason, in its own words (Apple's, Android's).
        CertificateError::Other(other) => format!("the phone says: {other}"),
        other => Error::InvalidCertificate(other.clone()).to_string(),
    }
}

/// Android: the verifier's context (rustls-platform-verifier's JNI side), from the shell.
#[cfg(target_os = "android")]
pub mod android {
    use std::sync::atomic::{AtomicBool, Ordering};

    static READY: AtomicBool = AtomicBool::new(false);

    /// Gives the platform's verifier the app's context (its class loader finds the verifier's Kotlin
    /// half, a dex of the APK's), before the first request (`Rocx.files`). Whether it took.
    pub fn context(env: &mut jni::JNIEnv, context: jni::objects::JObject) -> bool {
        let took = rustls_platform_verifier::android::init_with_env(env, context).is_ok();
        if took {
            READY.store(true, Ordering::Relaxed);
        }
        took
    }

    pub(super) fn ready() -> bool {
        READY.load(Ordering::Relaxed)
    }
}
